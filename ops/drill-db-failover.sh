#!/bin/bash
set -euo pipefail
umask 077

cd "$(dirname "$0")/.."
export AWS_PAGER="" AWS_DEFAULT_REGION=us-east-1

test "$(aws sts get-caller-identity \
  --query Account --output text)" = "970157137141"

PRIMARY=$(terraform -chdir=terraform output -raw postgres_primary_id)
REPLICA=$(terraform -chdir=terraform output -raw postgres_replica_id)
SERVER=$(terraform -chdir=terraform output -raw k3s_server_id)
URL=$(terraform -chdir=terraform output -raw app_https_url)
BUCKET=$(terraform -chdir=terraform output -raw backups_bucket)

test "$(terraform -chdir=terraform output -raw postgres_primary_ip)" = "10.96.20.10"
test "$(terraform -chdir=terraform output -raw postgres_replica_ip)" = "10.96.21.10"

WORK="$HOME/parking-failover-drill"

if [ -e "$WORK" ]; then
  echo "STOP: previous drill evidence exists. Do not rerun blindly."
  exit 1
fi

mkdir -m 700 "$WORK"

remote() {
  local instance="$1"
  local script="$2"
  local cmd status result

  cmd=$(aws ssm send-command \
    --instance-ids "$instance" \
    --document-name AWS-RunShellScript \
    --parameters "$(jq -n \
      --arg cmd "/bin/bash -s <<'PARKING_REMOTE'
$script
PARKING_REMOTE" \
      '{commands:[$cmd],executionTimeout:["600"]}')" \
    --query 'Command.CommandId' \
    --output text)

  echo "SSM $instance: $cmd"

  for i in $(seq 1 140); do

    status=$(aws ssm get-command-invocation \
      --command-id "$cmd" \
      --instance-id "$instance" \
      --query Status --output text 2>/dev/null || true)

    case "$status" in
      Success|Failed|TimedOut|Cancelled)
        break
        ;;
    esac

    sleep 5
  done

  result=$(aws ssm get-command-invocation \
    --command-id "$cmd" \
    --instance-id "$instance" \
    --query '{Status:Status,Output:StandardOutputContent,Errors:StandardErrorContent}' \
    --output json)

  echo "$result"

  jq -e '.Status == "Success"' <<< "$result" >/dev/null
}

echo "=== VERIFY APPLICATION ==="

curl -ksSf "$URL/readyz" | jq -e '.ready == true'

remote "$SERVER" "$(cat <<'BASH'
set -euo pipefail

CURRENT=$(k3s kubectl -n parking-permits get configmap parking-config \
  -o jsonpath='{.data.DB_URL}')

EXPECTED='postgresql+psycopg://app_rw:${DB_PASSWORD}@10.96.20.10:5432/campus?sslmode=require'

test "$CURRENT" = "$EXPECTED"

echo "PASS: application currently points to original primary"
BASH
)"

echo "=== CREATE TEST RECORD ==="

MARKER="FAILOVER-$(date -u +%Y%m%d%H%M%S)"

ID=$(curl -ksSf \
  -X POST "$URL/api/items" \
  -H "Content-Type: application/json" \
  -d "$(jq -n --arg title "$MARKER" \
    '{title:$title,description:"Synthetic failover recovery test"}')" |
  jq -er '.id')

[[ "$ID" =~ ^[0-9]+$ ]]

jq -n \
  --arg marker "$MARKER" \
  --arg id "$ID" \
  --arg primary "$PRIMARY" \
  --arg replica "$REPLICA" \
  '{marker:$marker,id:$id,original_primary:$primary,original_replica:$replica}' \
  > "$WORK/state.json"

echo "Test record ID: $ID"
echo "Marker: $MARKER"

echo "=== CREATE FRESH BACKUPS ==="

remote "$PRIMARY" "$(cat <<'BASH'
set -euo pipefail

test "$(runuser -u postgres -- psql -Atqc \
  'SELECT pg_is_in_recovery()')" = f

systemctl start parking-logical-backup.service
systemctl start parking-base-backup.service

echo "PASS: logical and base backup completed"
BASH
)"

aws s3 ls "s3://$BUCKET/logical/" --recursive | tail -4
aws s3 ls "s3://$BUCKET/base/" --recursive | tail -4

echo "=== VERIFY TEST RECORD REPLICATED ==="

remote "$REPLICA" "
set -euo pipefail

test \"\$(runuser -u postgres -- psql -Atqc \
  'SELECT pg_is_in_recovery()')\" = t

for i in \$(seq 1 30); do

  FOUND=\$(runuser -u postgres -- psql -d campus -Atqc \
    \"SELECT count(*) FROM public.items WHERE id=$ID AND title='$MARKER';\")

  if [ \"\$FOUND\" = 1 ]; then
    echo 'PASS: failover marker present on standby'
    exit 0
  fi

  sleep 2
done

exit 1
"

echo "=== START AVAILABILITY MONITOR ==="

(
  while [ ! -f "$WORK/stop" ]; do

    CODE=$(curl -ksS --max-time 4 \
      -o /dev/null -w '%{http_code}' \
      "$URL/api/items/$ID" 2>/dev/null || true)

    printf '%s %s\n' "$(date -u +%FT%TZ)" "${CODE:-000}"

    sleep 1
  done
) > "$WORK/traffic.log" &

MONITOR=$!

cleanup() {
  touch "$WORK/stop"
  wait "$MONITOR" || true

  echo "=== TRAFFIC SUMMARY ==="
  awk '{print $2}' "$WORK/traffic.log" | sort | uniq -c

  echo "Evidence directory: $WORK"
}

trap cleanup EXIT

sleep 5

START=$(date +%s)

echo "=== STOP AND FENCE ORIGINAL PRIMARY ==="

remote "$PRIMARY" "$(cat <<'BASH'
set -euo pipefail

test "$(runuser -u postgres -- psql -Atqc \
  'SELECT pg_is_in_recovery()')" = f

systemctl stop parking-logical-backup.timer parking-base-backup.timer

systemctl stop postgresql@16-main.service

systemctl mask postgresql@16-main.service

if systemctl is-active --quiet postgresql@16-main.service; then
  echo "STOP: original primary is still active"
  exit 1
fi

if pg_isready -q -h 127.0.0.1 -p 5432; then
  echo "STOP: original primary still responds"
  exit 1
fi

case "$(systemctl is-enabled postgresql@16-main.service 2>/dev/null || true)" in
  masked*) ;;
  *) echo "STOP: original primary is not fenced"; exit 1 ;;
esac

echo "PASS: original primary stopped and persistently fenced"
BASH
)"

echo "=== PROMOTE REPLICA ==="

remote "$REPLICA" "$(cat <<'BASH'
set -euo pipefail

PG=(runuser -u postgres -- psql -X -v ON_ERROR_STOP=1)

test "$("${PG[@]}" -Atqc 'SELECT pg_is_in_recovery()')" = t

test "$("${PG[@]}" -Atqc 'SELECT pg_promote(true,60)')" = t

test "$("${PG[@]}" -Atqc 'SELECT pg_is_in_recovery()')" = f

echo "PASS: replica promoted to primary"
BASH
)"

echo "=== REDIRECT APPLICATION ==="

remote "$SERVER" "$(cat <<'BASH'
set -euo pipefail

K=(k3s kubectl -n parking-permits)

DB_URL='postgresql+psycopg://app_rw:${DB_PASSWORD}@10.96.21.10:5432/campus?sslmode=require'

"${K[@]}" patch configmap parking-config \
  --type merge \
  -p "$(jq -n --arg url "$DB_URL" '{data:{DB_URL:$url}}')"

"${K[@]}" rollout restart deployment/parking-permits

"${K[@]}" rollout status deployment/parking-permits --timeout=300s

"${K[@]}" get pods -o wide
BASH
)"

echo "=== VERIFY APPLICATION RECOVERY ==="

RECOVERED=0

for i in $(seq 1 90); do

  if curl -ksSf --max-time 4 "$URL/api/items/$ID" |
    jq -e --arg marker "$MARKER" \
      '.title == $marker' >/dev/null; then

    RECOVERED=1
    break
  fi

  sleep 2
done

test "$RECOVERED" = 1

echo "PASS: pre-failover record recovered"

echo "=== VERIFY WRITES ON NEW PRIMARY ==="

NEW_ID=$(curl -ksSf \
  -X POST "$URL/api/items" \
  -H "Content-Type: application/json" \
  -d "$(jq -n --arg title "$MARKER-POST" \
    '{title:$title,description:"Write after failover"}')" |
  jq -er '.id')

curl -ksSf "$URL/api/items/$NEW_ID" |
  jq -e --arg marker "$MARKER-POST" '.title == $marker'

END=$(date +%s)

DURATION=$((END-START))

jq \
  --arg post_id "$NEW_ID" \
  --argjson recovery_seconds "$DURATION" \
  '. + {post_failover_id:$post_id,recovery_seconds:$recovery_seconds}' \
  "$WORK/state.json" > "$WORK/state.new.json"

mv "$WORK/state.new.json" "$WORK/state.json"

echo "=== FAILOVER RESULTS ==="

echo "Recovery duration: $DURATION seconds"
echo "RTO target: 14400 seconds"
echo "Pre-failover record: recovered"
echo "Post-failover write: successful"

test "$DURATION" -lt 14400

echo "PASS: measured application recovery meets RTO target"

echo "IMPORTANT: original primary must remain fenced until failback."

