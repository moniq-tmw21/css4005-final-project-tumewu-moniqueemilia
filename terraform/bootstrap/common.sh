set -Eeuo pipefail
umask 077
export DEBIAN_FRONTEND=noninteractive
export AWS_DEFAULT_REGION="$REGION"
export AWS_REGION="$REGION"
retry() {
  local n
  for n in 1 2 3 4 5; do
    if "$@"; then return 0; fi
    sleep $((n * 10))
  done
  return 1
}
retry apt-get update -q
retry apt-get install -y ca-certificates curl unzip jq unattended-upgrades
cat >/etc/apt/apt.conf.d/20auto-upgrades <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT
# Cloud AMIs normally already contain the SSM agent. Install only if absent.
if ! systemctl start snap.amazon-ssm-agent.amazon-ssm-agent.service 2>/dev/null &&
   ! systemctl start amazon-ssm-agent.service 2>/dev/null; then
  retry snap install amazon-ssm-agent --classic
  systemctl start snap.amazon-ssm-agent.amazon-ssm-agent.service
fi
if ! command -v aws >/dev/null; then
  work=$(mktemp -d)
  retry curl --fail --silent --show-error --location https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o "$work/aws.zip"
  unzip -q "$work/aws.zip" -d "$work"
  "$work/aws/install"
  rm -rf "$work"
fi
# No SSH ingress; prefer SSM.
systemctl disable --now ssh.service ssh.socket 2>/dev/null || true
# IMDSv2 is mandatory on the launch template.
metadata_token=$(retry curl --fail --silent --show-error -X PUT   -H 'X-aws-ec2-metadata-token-ttl-seconds: 21600'   http://169.254.169.254/latest/api/token)
metadata() {
  curl --fail --silent --show-error -H "X-aws-ec2-metadata-token: $metadata_token"     "http://169.254.169.254/latest/meta-data/$1"
}
INSTANCE_ID=$(metadata instance-id)
AZ=$(metadata placement/availability-zone)
export INSTANCE_ID AZ
