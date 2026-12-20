#!/bin/bash
# Requires Docker in a suitably provisioned environment. No image is built
# or pushed until this script is explicitly run after approval and deployment.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
export AWS_DEFAULT_REGION=us-east-1 AWS_REGION=us-east-1
TAG=$(git -C "$ROOT" rev-parse HEAD)
test -z "$(git -C "$ROOT" status --porcelain --untracked-files=all)" || {
  echo "Commit reviewed changes first so the image tag identifies exact source." >&2
  exit 1
}
ECR=$(terraform -chdir="$ROOT/terraform" output -raw ecr_repository_url)
REPO="${ECR#*/}"
REGISTRY="${ECR%%/*}"
if aws ecr describe-images --repository-name "$REPO" --image-ids "imageTag=$TAG" >/dev/null 2>&1; then
  echo "Immutable image already exists: $ECR:$TAG"
  exit 0
fi
cd "$ROOT"
docker build -t "$ECR:$TAG" .
command -v trivy >/dev/null || { echo "Install Trivy before pushing"; exit 1; }
trivy image --exit-code 1 --severity CRITICAL "$ECR:$TAG"
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
trap 'docker logout "$REGISTRY" >/dev/null 2>&1 || true' EXIT
docker push "$ECR:$TAG"
echo "Pushed immutable image: $ECR:$TAG"
