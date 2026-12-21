retry apt-get install -y postgresql-16 postgresql-server-dev-16 build-essential openssl

# Allow the PostgreSQL archiver to execute the root-owned AWS CLI.
AWS_BIN=$(command -v aws)
case "$(readlink -f "$AWS_BIN")" in
  /usr/local/aws-cli/v2/*/dist/aws)
    chgrp -R postgres /usr/local/aws-cli
    chmod -R g+rX,g-w,o-w /usr/local/aws-cli
    ;;
esac
runuser -u postgres -- "$AWS_BIN" --version >/dev/null
PGVER=16
systemctl stop postgresql.service
# Wait for the separate explicitly identified EBS volume, not an arbitrary disk.
volume_no_dash=$(tr -d '-' <<<"$DATA_VOLUME")
devlink="/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_$volume_no_dash"
for tries in $(seq 1 180); do
  if [ -b "$devlink" ]; then break; fi
  sleep 5
done
test -b "$devlink"
device=$(readlink -f "$devlink")
if ! blkid "$device" >/dev/null; then
  mkfs.ext4 -L parking-pgdata "$device"
fi
mkdir -p /srv/postgres
uuid=$(blkid -s UUID -o value "$device")
grep -q "$uuid" /etc/fstab || printf 'UUID=%s /srv/postgres ext4 defaults,nofail 0 2\n' "$uuid" >> /etc/fstab
mountpoint -q /srv/postgres || mount /srv/postgres
mountpoint -q /srv/postgres
chown postgres:postgres /srv/postgres
chmod 0700 /srv/postgres
# DB-level password hook compiled for PostgreSQL 16. Reject pre-hashed input
# so clients cannot bypass plaintext policy checks. Use only a local peer
# connection for setting passwords and never log password-setting SQL.
cat >/tmp/parking_passwordcheck.c <<'C'
#include "postgres.h"
#include "commands/user.h"
#include "fmgr.h"
#include "libpq/crypt.h"
#include <ctype.h>
#include <strings.h>
PG_MODULE_MAGIC;
static check_password_hook_type previous = NULL;
static void enforce(const char *username, const char *password, PasswordType type,
                    Datum until, bool until_is_null) {
    bool upper=false, lower=false, digit=false, symbol=false;
    const unsigned char *p;
    if (previous) previous(username,password,type,until,until_is_null);
    if (type != PASSWORD_TYPE_PLAINTEXT)
        ereport(ERROR,(errcode(ERRCODE_INVALID_PARAMETER_VALUE),errmsg("pre-hashed password input is not permitted")));
    if (strlen(password) < PARKING_MIN)
        ereport(ERROR,(errcode(ERRCODE_INVALID_PARAMETER_VALUE),errmsg("password is too short")));
    if (strcasecmp(username,password)==0)
        ereport(ERROR,(errcode(ERRCODE_INVALID_PARAMETER_VALUE),errmsg("password must differ from role name")));
    for (p=(const unsigned char *)password; *p; ++p) {
        upper |= isupper(*p)!=0; lower |= islower(*p)!=0;
        digit |= isdigit(*p)!=0; symbol |= ispunct(*p)!=0;
    }
    if (!upper || !lower || !digit || (PARKING_SYMBOL && !symbol))
        ereport(ERROR,(errcode(ERRCODE_INVALID_PARAMETER_VALUE),errmsg("password fails assigned complexity policy")));
}
void _PG_init(void);
void _PG_init(void) {
    previous=check_password_hook;
    check_password_hook=enforce;
}
C
gcc -fPIC -shared -I"$(pg_config --includedir-server)" \
  -DPARKING_MIN="$MIN_PASSWORD_LENGTH" -DPARKING_SYMBOL="$REQUIRE_SYMBOL" \
  -o "$(pg_config --pkglibdir)/parking_passwordcheck.so" /tmp/parking_passwordcheck.c
chmod 0755 "$(pg_config --pkglibdir)/parking_passwordcheck.so"
rm /tmp/parking_passwordcheck.c
# Generate an instance-specific private TLS key. Clients require encryption;
# CA verification is a documented lab limitation.
install -d -o postgres -g postgres -m 0700 /etc/postgresql/parking-tls
openssl req -new -x509 -nodes -newkey rsa:2048 -days 30 \
  -subj "/CN=$DB_IP" -keyout /etc/postgresql/parking-tls/server.key \
  -out /etc/postgresql/parking-tls/server.crt >/dev/null 2>&1
chown postgres:postgres /etc/postgresql/parking-tls/server.*
chmod 0600 /etc/postgresql/parking-tls/server.key
chmod 0644 /etc/postgresql/parking-tls/server.crt

# Start from the distribution's cluster configuration, but use the persistent disk.
# Only the newly installed, empty default OS-disk cluster is removed.
if pg_lsclusters --no-header | grep -q '^16  *main '; then
  old_data=$(pg_lsclusters --no-header | awk '$1==16 && $2=="main" {print $6}')
  test "$old_data" = /var/lib/postgresql/16/main
  pg_dropcluster --stop 16 main
fi
# Refuse to alter existing durable database directories on instance replacement.
# Recovery/re-attachment requires the documented operator runbook.
if [ -s /srv/postgres/data/PG_VERSION ]; then
  echo "Existing database volume detected; use controlled recovery runbook." >&2
  exit 1
fi
pg_createcluster --datadir=/srv/postgres/data 16 main
conf=/etc/postgresql/16/main
cat >> "$conf/postgresql.conf" <<CFG
listen_addresses = '127.0.0.1,$DB_IP'
port = 5432
ssl = on
ssl_cert_file = '/etc/postgresql/parking-tls/server.crt'
ssl_key_file = '/etc/postgresql/parking-tls/server.key'
password_encryption = 'scram-sha-256'
shared_preload_libraries = 'parking_passwordcheck'
log_statement = 'none'
log_min_error_statement = 'panic'
wal_level = replica
max_wal_senders = 5
max_replication_slots = 4
wal_keep_size = '256MB'
archive_mode = on
archive_timeout = 300
archive_command = '/usr/local/sbin/parking-archive-wal %p %f'
hot_standby = on
CFG
cat > "$conf/pg_hba.conf" <<HBA
local all postgres peer
local replication postgres peer
hostssl campus app_rw $APP_CIDR_1 scram-sha-256
hostssl campus app_rw $APP_CIDR_2 scram-sha-256
hostssl campus app_ro $APP_CIDR_1 scram-sha-256
hostssl campus app_ro $APP_CIDR_2 scram-sha-256
hostssl replication replication $REPLICA_IP/32 scram-sha-256
hostssl replication replication $PRIMARY_IP/32 scram-sha-256
HBA
# Store only nonsecret metadata for recurring services.
cat >/etc/default/parking-db <<ENV
PROJECT='$PROJECT'
REGION='$REGION'
BACKUP_BUCKET='$BACKUP_BUCKET'
DATA_VOLUME='$DATA_VOLUME'
RETENTION_DAYS='$RETENTION_DAYS'
DB_ROLE='$DB_ROLE'
ENV
chmod 0644 /etc/default/parking-db
cat >/usr/local/sbin/parking-archive-wal <<'SH'
#!/bin/bash
set -euo pipefail
source /etc/default/parking-db
export AWS_DEFAULT_REGION="$REGION"
export PATH=/usr/local/bin:/usr/bin:/bin
# WAL segment name includes timeline. S3 checksums and versioning provide storage evidence.
aws s3 cp "$1" "s3://$BACKUP_BUCKET/wal/$2" --only-show-errors --no-progress
SH
chmod 0755 /usr/local/sbin/parking-archive-wal
if [ "$DB_ROLE" = primary ]; then
  systemctl start postgresql@16-main
  if ! runuser -u postgres -- psql -qtAc "SELECT 1 FROM pg_database WHERE datname='campus'" | grep -qx 1; then
    runuser -u postgres -- createdb campus
    # Transfer SSM secret values via stdin only. Keep generated SQL in /run,
    # with strict ownership and permissions. The module generates alphanumeric values.
    secret_dir=$(mktemp -d /run/parking-db.XXXXXX)
    chmod 0700 "$secret_dir"
    trap 'rm -rf "$secret_dir"' EXIT
    for role in admin app_rw app_ro replication; do
      retry aws ssm get-parameter --with-decryption --name "/$PROJECT/db/$role" \
        --query Parameter.Value --output text > "$secret_dir/$role"
    done
    python3 - "$secret_dir" <<'PY'
import pathlib,re,sys
p=pathlib.Path(sys.argv[1])
passwords={r:(p/r).read_text().strip() for r in ("admin","app_rw","app_ro","replication")}
assert all(re.fullmatch(r"[A-Za-z0-9]{15,}",v) for v in passwords.values())
with (p/"roles.sql").open("w") as f:
    for r,v in passwords.items():
        f.write("\\set "+({"admin":"admin_pw","app_rw":"rw_pw","app_ro":"ro_pw","replication":"replication_pw"}[r])+" '"+v+"'\n")
    f.write("CREATE ROLE replication LOGIN REPLICATION NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'replication_pw';\n")
PY
    printf '%s' "$ROLE_SQL_B64" | base64 -d >> "$secret_dir/roles.sql"
    # Role SQL is not logged and never placed in the repository with real values.
    runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 -d campus < "$secret_dir/roles.sql"
    rm -rf "$secret_dir"
    trap - EXIT
  fi
else
  # The freshly initialized replica cluster is never started as an independent primary.
  # Preserve existing valid standby data on reboots/replacements.
  if [ ! -f /srv/postgres/data/standby.signal ]; then
    # Protect existing promoted databases: only replace a freshly created empty cluster.
    if [ -f /srv/postgres/.parking-replica-initialized ]; then
      echo "This volume was initialized and may have been promoted; refusing reinitialization" >&2
      exit 1
    fi
    pg_ctlcluster 16 main stop || true
    install -m 0600 -o postgres -g postgres /dev/null /var/lib/postgresql/.pgpass
    replication_pw=$(retry aws ssm get-parameter --with-decryption --name "/$PROJECT/db/replication" \
      --query Parameter.Value --output text)
    printf '%s:5432:replication:replication:%s\n' "$PRIMARY_IP" "$replication_pw" >/var/lib/postgresql/.pgpass
    unset replication_pw
    # Use the persistent mount only; previous initial empty cluster is safe to clear.
    test "$(realpath /srv/postgres/data)" = /srv/postgres/data
    mountpoint -q /srv/postgres
    find /srv/postgres/data -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
    for tries in $(seq 1 120); do
      if runuser -u postgres -- env PGPASSFILE=/var/lib/postgresql/.pgpass PGSSLMODE=require \
        pg_basebackup -h "$PRIMARY_IP" -U replication -D /srv/postgres/data -R -X stream --no-password; then
        touch /srv/postgres/.parking-replica-initialized
        break
      fi
      find /srv/postgres/data -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
      sleep 10
    done
    test -f /srv/postgres/data/standby.signal
  fi
  systemctl start postgresql@16-main
fi

cat >/usr/local/sbin/parking-logical-backup <<'SH'
#!/bin/bash
set -euo pipefail
umask 077
source /etc/default/parking-db
export AWS_DEFAULT_REGION="$REGION"
# Both nodes have timers; recovery/standby skips backup until promotion.
[ "$(runuser -u postgres -- psql -qtAc 'SELECT pg_is_in_recovery()')" = f ] || exit 0
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
stamp=$(date -u +%Y%m%dT%H%M%SZ)
runuser -u postgres -- pg_dump -Fc campus > "$d/campus.dump"
pg_restore -l "$d/campus.dump" >/dev/null
(cd "$d" && sha256sum campus.dump > campus.dump.sha256)
aws s3 cp "$d/" "s3://$BACKUP_BUCKET/logical/$stamp/" --recursive --only-show-errors
echo "logical backup uploaded at $stamp"
SH
chmod 0700 /usr/local/sbin/parking-logical-backup
cat >/usr/local/sbin/parking-base-backup <<'SH'
#!/bin/bash
set -euo pipefail
umask 077
source /etc/default/parking-db
export AWS_DEFAULT_REGION="$REGION"
[ "$(runuser -u postgres -- psql -qtAc 'SELECT pg_is_in_recovery()')" = f ] || exit 0
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
chown postgres:postgres "$d"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
runuser -u postgres -- pg_basebackup -Ft -z -X stream -D "$d"
(cd "$d" && sha256sum ./*.tar.gz > SHA256SUMS)
aws s3 cp "$d/" "s3://$BACKUP_BUCKET/base/$stamp/" --recursive --only-show-errors
echo "base backup uploaded at $stamp"
SH
chmod 0700 /usr/local/sbin/parking-base-backup
cat >/usr/local/sbin/parking-snapshot <<'SH'
#!/bin/bash
set -euo pipefail
source /etc/default/parking-db
export AWS_DEFAULT_REGION="$REGION"
snap=$(aws ec2 create-snapshot --volume-id "$DATA_VOLUME" --description "$PROJECT $DB_ROLE daily database snapshot" \
  --tag-specifications "ResourceType=snapshot,Tags=[{Key=Project,Value=$PROJECT},{Key=SnapshotType,Value=parking-db},{Key=Role,Value=$DB_ROLE}]" \
  --query SnapshotId --output text)
echo "Created snapshot $snap"
# Only expire tagged snapshots of THIS project's database role.
cutoff=$(date -u -d "$RETENTION_DAYS days ago" +%Y-%m-%dT%H:%M:%S)
aws ec2 describe-snapshots --owner-ids self --filters "Name=tag:Project,Values=$PROJECT" \
  "Name=tag:Role,Values=$DB_ROLE" "Name=tag:SnapshotType,Values=parking-db" \
  --query "Snapshots[?StartTime<\`$cutoff\`].SnapshotId" --output text | tr '\t' '\n' |
  while read -r old; do
    case "$old" in snap-*) aws ec2 delete-snapshot --snapshot-id "$old";; esac
  done
SH
chmod 0700 /usr/local/sbin/parking-snapshot
for name in logical-backup base-backup snapshot; do
  cat > "/etc/systemd/system/parking-$name.service" <<UNIT
[Unit]
Description=Parking permits $name
After=postgresql@16-main.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/parking-$name
UNIT
  period=24h
  [ "$name" = logical-backup ] && period=10min
  cat > "/etc/systemd/system/parking-$name.timer" <<UNIT
[Unit]
Description=Parking permits $name schedule
[Timer]
OnBootSec=5min
OnUnitActiveSec=$period
AccuracySec=30s
Persistent=true
[Install]
WantedBy=timers.target
UNIT
done
systemctl daemon-reload
systemctl enable --now parking-logical-backup.timer parking-base-backup.timer parking-snapshot.timer
touch /var/lib/parking-postgres-ready
