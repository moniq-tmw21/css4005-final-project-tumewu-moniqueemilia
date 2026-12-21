#!/bin/bash
# Build/push must already be completed. This script sends only rendered config
# and non-secret parameter names through SSM. Secret contents stay on the node.
set -euo pipefail
umask 077
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TF="$ROOT/terraform"
TAG=$(git -C "$ROOT" rev-parse --short=12 HEAD)
if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <immutable-image-sha>; current local short SHA is $TAG" >&2
  exit 2
fi
TAG=$1
[[ "$TAG" =~ ^[a-f0-9]{7,40}$ ]] || { echo "Use an immutable git SHA image tag"; exit 2; }
export AWS_DEFAULT_REGION=us-east-1 AWS_REGION=us-east-1
PROJECT=ci-tumewu-moniqueemil-2791
out() { terraform -chdir="$TF" output -raw "$1"; }
if [ "${DEPLOY_DISCOVERY:-0}" = 1 ]; then
  ACCOUNT=$(aws sts get-caller-identity --query Account --output text)

  discover() {
    aws ec2 describe-instances       --filters       "Name=tag:Project,Values=$PROJECT"       "Name=tag:Name,Values=$PROJECT-$1"       "Name=instance-state-name,Values=running"       --query "Reservations[].Instances[].$2"       --output json |
      jq -er 'if length == 1 then .[0] else error("Expected exactly one instance") end'
  }

  ECR=$(aws ecr describe-repositories     --repository-names "$PROJECT-app"     --query 'repositories[0].repositoryUri' --output text)

  DB=$(discover postgres-primary PrivateIpAddress)
  SERVER=$(discover k3s-server InstanceId)
  BUCKET="$PROJECT-files-$ACCOUNT"

  aws s3api head-bucket --bucket "$BUCKET" >/dev/null
else
  ECR=$(out ecr_repository_url)
  DB=$(out postgres_primary_ip)
  BUCKET=$(out attachments_bucket)
  SERVER=$(out k3s_server_id)
fi

IMAGE="$ECR:$TAG"
aws ecr describe-images --repository-name "${ECR#*/}" --image-ids imageTag="$TAG" --query 'imageDetails[0].imageDigest' --output text
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
python3 - "$ROOT/deploy/k8s/platform.yaml" "$temp/platform.yaml" "$IMAGE" "$DB" "$BUCKET" "$TAG" <<'PY'
from pathlib import Path
import sys
source, target, image, db, bucket, tag=sys.argv[1:]
text=Path(source).read_text()
for key,value in {"ECR_IMAGE":image,"DB_HOST":db,"FILES_BUCKET":bucket,"AWS_REGION":"us-east-1"}.items():
    text=text.replace(key,value)
text=text.replace(':5432/campus"', ':5432/campus?sslmode=require"')
text=text.replace('APP_VERSION: "dev"',f'APP_VERSION: "{tag}"\n  GIT_SHA: "{tag}"')
Path(target).write_text(text)
PY
base64 -w0 "$temp/platform.yaml" > "$temp/platform.b64"
python3 - "$PROJECT" "$temp/platform.b64" > "$temp/command.json" <<'PY'
import json,sys,pathlib
project,b64path=sys.argv[1:]
b64=pathlib.Path(b64path).read_text()
script=f"""set -euo pipefail
umask 077
export AWS_DEFAULT_REGION=us-east-1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
k3s kubectl create namespace parking-permits --dry-run=client -o yaml | k3s kubectl apply -f -
systemctl start parking-ecr-refresh.service
aws ssm get-parameter --name '/{project}/db/app_rw' --with-decryption --query Parameter.Value --output text > "$tmp/DB_PASSWORD"
aws ssm get-parameter --name '/{project}/app/secret-key' --with-decryption --query Parameter.Value --output text > "$tmp/SECRET_KEY"
# printf via pipeline, not argv; trim SSM CLI trailing newline.
k3s kubectl -n parking-permits create secret generic parking-secrets --from-file=DB_PASSWORD="$tmp/DB_PASSWORD" --from-file=SECRET_KEY="$tmp/SECRET_KEY" --dry-run=client -o yaml | k3s kubectl apply -f -
printf '%s' '{b64}' | base64 -d > "$tmp/platform.yaml"
k3s kubectl apply -f "$tmp/platform.yaml"
k3s kubectl -n parking-permits rollout status deployment/parking-permits --timeout=10m
k3s kubectl -n parking-permits get pods -o wide
k3s kubectl -n parking-permits get hpa
"""
print(json.dumps({"commands":["/bin/bash -s <<'PARKING_DEPLOY_SCRIPT'\n"+script+"\nPARKING_DEPLOY_SCRIPT"],"executionTimeout":["900"]}))
PY
COMMAND=$(aws ssm send-command --instance-ids "$SERVER" --document-name AWS-RunShellScript \
  --parameters "file://$temp/command.json" --query Command.CommandId --output text)
echo "Deployment SSM command: $COMMAND"
for i in $(seq 1 180); do
  STATUS=$(aws ssm get-command-invocation --command-id "$COMMAND" --instance-id "$SERVER" --query Status --output text 2>/dev/null || true)
  case "$STATUS" in Success|Failed|TimedOut|Cancelled|Cancelling) break;; esac
  sleep 5
done
aws ssm get-command-invocation --command-id "$COMMAND" --instance-id "$SERVER" \
  --query '{Status:Status,Output:StandardOutputContent,Errors:StandardErrorContent}' --output json
test "$STATUS" = Success
