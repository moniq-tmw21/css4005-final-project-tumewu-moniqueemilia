#!/bin/bash
set -euo pipefail
umask 077

source /etc/default/parking-db

test "$PROJECT" = "ci-tumewu-moniqueemil-2791"

case "$DB_ROLE" in
  primary|replica) ;;
  *) echo "STOP: unexpected database role"; exit 1 ;;
esac

echo "=== DATABASE ROLE: $DB_ROLE ==="

test -f /var/log/postgresql/postgresql-16-main.log

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if ! command -v gpg >/dev/null; then
  apt-get update -q
  apt-get install -y gnupg
fi

case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64) ARCH=arm64 ;;
  *) exit 1 ;;
esac

BASE=https://amazoncloudwatch-agent.s3.amazonaws.com

curl -fsSL \
  "$BASE/ubuntu/$ARCH/latest/amazon-cloudwatch-agent.deb" \
  -o "$WORK/agent.deb"

curl -fsSL \
  "$BASE/ubuntu/$ARCH/latest/amazon-cloudwatch-agent.deb.sig" \
  -o "$WORK/agent.deb.sig"

curl -fsSL \
  "$BASE/assets/amazon-cloudwatch-agent.gpg" \
  -o "$WORK/agent.gpg"

mkdir -m 700 "$WORK/gnupg"

export GNUPGHOME="$WORK/gnupg"

gpg --batch --import "$WORK/agent.gpg"

FINGERPRINT=$(gpg --batch --with-colons --fingerprint |
  awk -F: '$1=="fpr" {print $10; exit}')

test "$FINGERPRINT" = "937616F3450B7D806CBD9725D58167303B789C72"

gpg --batch --verify "$WORK/agent.deb.sig" "$WORK/agent.deb"

echo "PASS: package signature verified"

dpkg -i "$WORK/agent.deb"

CONFIG=/opt/aws/amazon-cloudwatch-agent/etc/parking-db.json

cat > "$CONFIG" <<'JSON'
{
  "agent": {
    "region": "us-east-1"
  },
  "logs": {
    "force_flush_interval": 5,
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/postgresql/postgresql-16-main.log",
            "log_group_name": "/ci-tumewu-moniqueemil-2791/postgresql",
            "log_stream_name": "{instance_id}",
            "filters": [
              {
                "type": "include",
                "expression": "(?i)(LOG:|WARNING:|ERROR:|FATAL:|PANIC:)"
              },
              {
                "type": "exclude",
                "expression": "(?i)(password|secret|token|statement:|detail:|parameters:|postgres(ql)?://)"
              }
            ]
          }
        ]
      }
    }
  }
}
JSON

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config \
  -m ec2 \
  -s \
  -c "file:$CONFIG"

systemctl enable amazon-cloudwatch-agent
systemctl is-active amazon-cloudwatch-agent
systemctl is-active postgresql@16-main

echo "PASS: CloudWatch Agent configured"

