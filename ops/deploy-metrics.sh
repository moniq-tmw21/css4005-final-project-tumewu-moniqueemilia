#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

install_collector() {
  local ID="$1"
  local ROLE="$2"
  local PAYLOAD
  local REMOTE
  local CMD

  PAYLOAD=$(base64 -w0 ops/publish-metrics.py)

  REMOTE=$(cat <<SSM
/bin/bash -s <<'BASH'
set -euo pipefail

install -d -m 0750 /var/lib/parking-metrics

printf '%s' '$PAYLOAD' | base64 -d \
  > /usr/local/sbin/parking-publish-metrics.py

chmod 0750 /usr/local/sbin/parking-publish-metrics.py

cat > /etc/systemd/system/parking-metrics.service <<UNIT
[Unit]
Description=Parking Permits CloudWatch metrics
After=network-online.target
[Service]
Type=oneshot
Environment=AWS_DEFAULT_REGION=us-east-1
ExecStart=/usr/bin/python3 /usr/local/sbin/parking-publish-metrics.py $ROLE
TimeoutStartSec=150
UNIT

cat > /etc/systemd/system/parking-metrics.timer <<'UNIT'
[Unit]
Description=Publish metrics every two minutes
[Timer]
OnBootSec=30s
OnUnitActiveSec=120s
AccuracySec=5s
[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl start parking-metrics.service
systemctl enable --now parking-metrics.timer
systemctl is-active parking-metrics.timer

journalctl -u parking-metrics.service -n 10 --no-pager

BASH
SSM
)

  CMD=$(aws ssm send-command \
    --instance-ids "$ID" \
    --document-name AWS-RunShellScript \
    --parameters "$(jq -n --arg cmd "$REMOTE" \
      '{commands:[$cmd],executionTimeout:["300"]}')" \
    --query 'Command.CommandId' \
    --output text)

  echo "Monitoring: $ROLE, instance: $ID"

  for i in $(seq 1 65); do

    STATUS=$(aws ssm get-command-invocation \
      --command-id "$CMD" \
      --instance-id "$ID" \
      --query Status --output text 2>/dev/null || true)

    case "$STATUS" in
      Success|Failed|TimedOut|Cancelled)
        break
        ;;
    esac

    sleep 5
  done

  aws ssm get-command-invocation \
    --command-id "$CMD" \
    --instance-id "$ID" \
    --query '{Status:Status,Output:StandardOutputContent,Errors:StandardErrorContent}' \
    --output json

  test "$STATUS" = Success
}

install_collector \
  "$(terraform -chdir=terraform output -raw k3s_server_id)" \
  cluster

install_collector \
  "$(terraform -chdir=terraform output -raw postgres_primary_id)" \
  database

install_collector \
  "$(terraform -chdir=terraform output -raw postgres_replica_id)" \
  database

