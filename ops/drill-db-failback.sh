#!/bin/bash
set -euo pipefail
umask 077

cd "$(dirname "$0")/.."

export AWS_PAGER="" AWS_DEFAULT_REGION=us-east-1

WORK="$HOME/parking-failover-drill"

test -s "$WORK/state.json"

PRIMARY=$(terraform -chdir=terraform output -raw postgres_primary_id)
REPLICA=$(terraform -chdir=terraform output -raw postgres_replica_id)
SERVER=$(terraform -chdir=terraform output -raw k3s_server_id)
URL=$(terraform -chdir=terraform output -raw app_https_url)

ID=$(jq -er '.id' "$WORK/state.json")
POST_ID=$(jq -er '.post_failover_id' "$WORK/state.json")
MARKER=$(jq -er '.marker' "$WORK/state.json")

[[ "$ID" =~ ^[0-9]+$ ]]
[[ "$POST_ID" =~ ^[0-9]+$ ]]
[[ "$MARKER" =~ ^FAILOVER-[0-9]+$ ]]

test "$(jq -er '.original_primary' "$WORK/state.json")" = "$PRIMARY"
test "$(jq -er '.original_replica' "$WORK/state.json")" = "$REPLICA"

source <(sed -n '/^remote() {$/,/^}$/p' ops/drill-db-failover.sh)

declare -F remote >/dev/null

reseed() {

  local INSTANCE="$1"
  local SOURCE_IP="$2"

  [[ "$SOURCE_IP" = "10.96.20.10" || "$SOURCE_IP" = "10.96.21.10" ]]

  remote "$INSTANCE" "$(
    printf 'SOURCE_IP=%q\n' "$SOURCE_IP"
    printf 'ID=%q\n' "$ID"
    printf 'POST_ID=%q\n' "$POST_ID"
    printf 'MARKER=%q\n' "$MARKER"

    cat <<'BASH'
set -euo pipefail
umask 077

source /etc/default/parking-db
export AWS_DEFAULT_REGION="$REGION"

mountpoint -q /srv/postgres

DATA=/srv/postgres/data

test "$(realpath "$DATA")" = "$DATA"
test -f "$DATA/PG_VERSION"

if systemctl is-active --quiet postgresql@16-main; then
  echo "STOP: target database still active"
  exit 1
fi

case "$(systemctl is-enabled postgresql@16-main 2>/dev/null || true)" in
  masked*) ;;
  *) echo "STOP: target database is not fenced"; exit 1 ;;
esac

STAMP=$(date -u +%Y%m%dT%H%M%SZ)

NEW="/srv/postgres/rejoin-$STAMP"
SAVED="/srv/postgres/data-preserved-$STAMP"

test ! -e "$NEW"
test ! -e "$SAVED"

AVAILABLE=$(df -Pk /srv/postgres | awk 'NR==2 {print $4}')
SIZE=$(du -sk "$DATA" | awk '{print $1}')

test "$AVAILABLE" -gt "$((SIZE * 2 + 1048576))"

install -d -m 0700 -o postgres -g postgres "$NEW"

echo "=== CREATE NEW STANDBY FROM $SOURCE_IP ==="

PW=$(aws ssm get-parameter \
  --name "/$PROJECT/db/replication" \
  --with-decryption \
  --query Parameter.Value \
  --output text)

[[ "$PW" =~ ^[A-Za-z0-9]{15,}$ ]]

install -m 0600 -o postgres -g postgres \
  /dev/null /var/lib/postgresql/.pgpass

printf '%s:5432:replication:replication:%s\n' \
  "$SOURCE_IP" "$PW" \
  > /var/lib/postgresql/.pgpass

unset PW

runuser -u postgres -- env \
  PGPASSFILE=/var/lib/postgresql/.pgpass \
  PGSSLMODE=require \
  pg_basebackup \
  -h "$SOURCE_IP" \
  -U replication \
  -D "$NEW" \
  -R \
  -X stream \
  --no-password

test -f "$NEW/standby.signal"
test -s "$NEW/PG_VERSION"

runuser -u postgres -- \
  /usr/lib/postgresql/16/bin/pg_verifybackup "$NEW"

echo "PASS: new base backup verified"

mv "$DATA" "$SAVED"
mv "$NEW" "$DATA"

test -f "$DATA/standby.signal"

systemctl unmask postgresql@16-main.service
systemctl start postgresql@16-main.service

RECOVERY=$(runuser -u postgres -- psql -Atqc \
  'SELECT pg_is_in_recovery()' || true)

if [ "$RECOVERY" != t ]; then
  systemctl stop postgresql@16-main.service || true
  systemctl mask postgresql@16-main.service
  echo "STOP: recreated node did not start in standby mode"
  exit 1
fi

READY=0

for i in $(seq 1 60); do

  SENDER=$(runuser -u postgres -- psql -Atqc \
    "SELECT sender_host FROM pg_stat_wal_receiver WHERE status='streaming';")

  COUNT=$(runuser -u postgres -- psql -d campus -Atqc \
    "SELECT count(*) FROM public.items
     WHERE (id=$ID AND title='$MARKER')
        OR (id=$POST_ID AND title='$MARKER-POST');")

  if [ "$SENDER" = "$SOURCE_IP" ] && [ "$COUNT" = 2 ]; then
    READY=1
    break
  fi

  sleep 2
done

test "$READY" = 1

echo "PASS: standby streaming from $SOURCE_IP"
echo "PASS: both test records exist"
echo "Original database files preserved at: $SAVED"

BASH
  )"
}

echo "=== VERIFY CURRENT ACTIVE DATABASE ==="

curl -ksSf "$URL/api/items/$ID" |
  jq -e --arg title "$MARKER" '.title == $title'

curl -ksSf "$URL/api/items/$POST_ID" |
  jq -e --arg title "$MARKER-POST" '.title == $title'

remote "$REPLICA" "$(cat <<'BASH'
set -euo pipefail

test "$(runuser -u postgres -- psql -Atqc \
  'SELECT pg_is_in_recovery()')" = f

systemctl start parking-logical-backup.service

echo "PASS: promoted primary backed up"
BASH
)"

echo "=== REBUILD ORIGINAL PRIMARY AS STANDBY ==="

reseed "$PRIMARY" "10.96.21.10"

echo "=== QUIESCE APPLICATION WRITES ==="

START=$(date +%s)

remote "$SERVER" "$(cat <<'BASH'
set -euo pipefail

K=(k3s kubectl -n parking-permits)

"${K[@]}" scale deployment parking-permits --replicas=0

for i in $(seq 1 60); do

  COUNT=$("${K[@]}" get pods -l app=parking-permits \
    -o json | jq '.items | length')

  if [ "$COUNT" = 0 ]; then
    echo "PASS: application pods stopped"
    exit 0
  fi

  sleep 2
done

exit 1
BASH
)"

echo "=== WAIT FOR FULL REPLICATION ==="

remote "$REPLICA" "$(cat <<'BASH'
set -euo pipefail

PG=(runuser -u postgres -- psql -X -v ON_ERROR_STOP=1)

test "$("${PG[@]}" -Atqc 'SELECT pg_is_in_recovery()')" = f

test "$("${PG[@]}" -Atqc \
  "SELECT count(*) FROM pg_stat_activity WHERE usename='app_rw'")" = 0

"${PG[@]}" -c 'CHECKPOINT;'

SYNC=0

for i in $(seq 1 60); do

  PEERS=$("${PG[@]}" -Atqc \
    "SELECT count(*) FROM pg_stat_replication
     WHERE client_addr='10.96.20.10'
       AND state='streaming'
       AND replay_lsn >= pg_current_wal_flush_lsn();")

  if [ "$PEERS" = 1 ]; then
    SYNC=1
    break
  fi

  sleep 2
done

test "$SYNC" = 1

echo "PASS: original primary caught up"

systemctl stop parking-logical-backup.timer parking-base-backup.timer

systemctl stop postgresql@16-main.service
systemctl mask postgresql@16-main.service

if pg_isready -q -h 127.0.0.1 -p 5432; then
  echo "STOP: temporary primary still responds"
  exit 1
fi

echo "PASS: temporary primary fenced"
BASH
)"

echo "=== PROMOTE ORIGINAL PRIMARY ==="

remote "$PRIMARY" "$(cat <<'BASH'
set -euo pipefail

PG=(runuser -u postgres -- psql -X -v ON_ERROR_STOP=1)

test "$("${PG[@]}" -Atqc 'SELECT pg_is_in_recovery()')" = t

test "$("${PG[@]}" -Atqc 'SELECT pg_promote(true,60)')" = t

test "$("${PG[@]}" -Atqc 'SELECT pg_is_in_recovery()')" = f

systemctl start parking-logical-backup.timer parking-base-backup.timer

echo "PASS: original primary restored"
BASH
)"

echo "=== REDIRECT APPLICATION TO ORIGINAL PRIMARY ==="

remote "$SERVER" "$(cat <<'BASH'
set -euo pipefail

K=(k3s kubectl -n parking-permits)

DB_URL='postgresql+psycopg://app_rw:${DB_PASSWORD}@10.96.20.10:5432/campus?sslmode=require'

"${K[@]}" patch configmap parking-config \
  --type merge \
  -p "$(jq -n --arg url "$DB_URL" '{data:{DB_URL:$url}}')"

"${K[@]}" scale deployment parking-permits --replicas=2

"${K[@]}" rollout status deployment/parking-permits --timeout=300s

"${K[@]}" get pods -o wide
BASH
)"

RECOVERED=0

for i in $(seq 1 90); do

  if curl -ksSf --max-time 4 "$URL/api/items/$POST_ID" |
    jq -e --arg title "$MARKER-POST" \
      '.title == $title' >/dev/null; then

    RECOVERED=1
    break
  fi

  sleep 2
done

test "$RECOVERED" = 1

END=$(date +%s)

echo "Failback application recovery: $((END-START)) seconds"

echo "=== REBUILD ORIGINAL REPLICA ==="

reseed "$REPLICA" "10.96.20.10"

remote "$REPLICA" "$(cat <<'BASH'
set -euo pipefail

systemctl start parking-logical-backup.timer parking-base-backup.timer

runuser -u postgres -- psql \
  -c 'SELECT pg_is_in_recovery();' \
  -c 'SELECT status,sender_host FROM pg_stat_wal_receiver;'

BASH
)"

remote "$PRIMARY" "$(cat <<'BASH'
set -euo pipefail

runuser -u postgres -- psql \
  -c 'SELECT pg_is_in_recovery();' \
  -c 'SELECT client_addr,state,sync_state,
           pg_wal_lsn_diff(pg_current_wal_lsn(),replay_lsn) AS lag_bytes
      FROM pg_stat_replication;'

BASH
)"

echo "=== VERIFY BOTH TEST RECORDS ==="

curl -ksSf "$URL/api/items/$ID" |
  jq -e --arg title "$MARKER" '.title == $title'

curl -ksSf "$URL/api/items/$POST_ID" |
  jq -e --arg title "$MARKER-POST" '.title == $title'

curl -ksSf "$URL/readyz" |
  jq -e '.ready == true'

jq \
  --argjson duration "$((END-START))" \
  '. + {failback_complete:true,failback_seconds:$duration}' \
  "$WORK/state.json" > "$WORK/state.new.json"

mv "$WORK/state.new.json" "$WORK/state.json"

echo "PASS: original primary-replica topology restored"

