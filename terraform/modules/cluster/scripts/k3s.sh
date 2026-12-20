mkdir -p /etc/rancher/k3s
chmod 0700 /etc/rancher/k3s
# Read the shared token from SSM without putting its contents in user data.
retry aws ssm get-parameter --name "$TOKEN_PARAMETER" --with-decryption   --query Parameter.Value --output text > /etc/rancher/k3s/join-token
chmod 0400 /etc/rancher/k3s/join-token
test -s /etc/rancher/k3s/join-token
# K3s labels are set at first registration. Instance ID makes node names unique after replacement.
cat > /etc/rancher/k3s/config.yaml <<YAML
token-file: /etc/rancher/k3s/join-token
node-name: "$INSTANCE_ID"
node-label:
  - "topology.kubernetes.io/zone=$AZ"
  - "Project=$PROJECT"
YAML
if [ "$NODE_ROLE" = server ]; then
  cat >> /etc/rancher/k3s/config.yaml <<YAML
tls-san:
  - "$SERVER_IP"
write-kubeconfig-mode: "0600"
disable:
  - traefik
  - servicelb
secrets-encryption: true
YAML
else
  printf 'server: "https://%s:6443"\n' "$SERVER_IP" >> /etc/rancher/k3s/config.yaml
  # Wait at most 15 minutes for the control plane; don't expose the token.
  for tries in $(seq 1 180); do
    curl --insecure --fail --silent "https://$SERVER_IP:6443/cacerts" >/dev/null && break
    sleep 5
  done
  curl --insecure --fail --silent "https://$SERVER_IP:6443/cacerts" >/dev/null
fi
retry curl -fsSL https://get.k3s.io -o /root/install-k3s.sh
if [ "$NODE_ROLE" = server ]; then
  INSTALL_K3S_VERSION="$K3S_VERSION" INSTALL_K3S_EXEC="server" sh /root/install-k3s.sh
else
  INSTALL_K3S_VERSION="$K3S_VERSION" INSTALL_K3S_EXEC="agent" sh /root/install-k3s.sh
fi
rm -f /root/install-k3s.sh
if [ "$NODE_ROLE" = server ]; then
  # A recurring ECR pull-secret refresh avoids tokens expiring after twelve hours.
  cat > /etc/default/parking-registry <<ENV
REGION='$REGION'
ECR_REPOSITORY='$ECR_REPOSITORY'
ENV
  chmod 0600 /etc/default/parking-registry
  cat > /usr/local/sbin/parking-ecr-refresh <<'SH'
#!/bin/bash
set -euo pipefail
umask 077
source /etc/default/parking-registry
export AWS_DEFAULT_REGION="$REGION"
registry=$(cut -d/ -f1 <<<"$ECR_REPOSITORY")
/usr/local/bin/k3s kubectl create namespace parking-permits --dry-run=client -o yaml | /usr/local/bin/k3s kubectl apply -f -
# Generate docker auth config in a private temporary file, never on command line.
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
aws ecr get-login-password --region "$REGION" | python3 -c '
import base64,json,sys
registry=sys.argv[1]
token=sys.stdin.read().strip()
assert token
print(json.dumps({"auths":{registry:{"auth":base64.b64encode(("AWS:"+token).encode()).decode()}}}))' "$registry" > "$tmp"
/usr/local/bin/k3s kubectl -n parking-permits create secret generic ecr-pull \
  --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson="$tmp" \
  --dry-run=client -o yaml | /usr/local/bin/k3s kubectl apply -f -
SH
  chmod 0700 /usr/local/sbin/parking-ecr-refresh
  cat > /etc/systemd/system/parking-ecr-refresh.service <<'UNIT'
[Unit]
Description=Refresh private ECR image pull secret
After=k3s.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/parking-ecr-refresh
UNIT
  cat > /etc/systemd/system/parking-ecr-refresh.timer <<'UNIT'
[Unit]
Description=Refresh ECR image pull secret every four hours
[Timer]
OnBootSec=2min
OnUnitActiveSec=4h
Persistent=true
[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now parking-ecr-refresh.timer
fi
touch /var/lib/parking-k3s-ready
