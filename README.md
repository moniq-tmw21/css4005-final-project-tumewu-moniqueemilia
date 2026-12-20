# Parking permits — CSS4005 cloud infrastructure construction

A project-specific adaptation of the official [campus-app template](https://github.com/weeebdev-edu/css4005-final-project). The FastAPI CRUD stores parking permit records (title = permit identifier / vehicle registration; description = holder, parking zone and validity). This is an **initial development checkpoint**, not a deployed or graded solution.

- Assigned student: Monique Emilia Tumewu, S26078852, ENG-1
- Track selected for the draft: AWS Academy Learner Lab, us-east-1 (lab availability unconfirmed).
- Assigned database: self-hosted PostgreSQL on two VMs, not RDS or Kubernetes.
- Assignment: [PDF](https://weeebdev-edu.github.io/css4005/pdfs/final-project.pdf) · [rubric](https://weeebdev-edu.github.io/css4005/pdfs/final-project-rubric.pdf) · [report template](https://weeebdev-edu.github.io/css4005/pdfs/final-project-report-template.pdf) · [free-tier guide](https://weeebdev-edu.github.io/css4005/pdfs/free-tier-guide.pdf)

## Run locally

Requires Python 3.12 and Docker with Compose. Use a fresh local clone. All generated credentials remain in the ignored .env file.

```bash
python3 scripts/init-local.py
docker compose up --build -d
docker compose ps
curl -f http://127.0.0.1:8000/readyz
curl -sS http://127.0.0.1:8000/info
curl -sS -X POST http://127.0.0.1:8000/api/items \
  -H 'Content-Type: application/json' \
  -d '{"title":"PERMIT-001 / KZ-123ABC","description":"Student parking; Zone A; valid through semester"}'
curl -sS http://127.0.0.1:8000/api/items
```

Open http://127.0.0.1:8000/docs for interactive CRUD, attachment uploads and password policy checks. The app, Prometheus and Grafana bind to localhost in the local compose deployment. Use synthetic permit data only; the teaching template's CRUD API does not implement authentication.

Example checks (synthetic test passwords, never real credentials):

```bash
curl -sS -X POST http://127.0.0.1:8000/api/admin/check-password \
  -H 'Content-Type: application/json' -d '{"password":"Short1"}'
curl -sS -X POST http://127.0.0.1:8000/api/admin/check-password \
  -H 'Content-Type: application/json' -d '{"password":"PermitPass2026X"}'
```

The second example is 15 characters and contains no symbol. The app also checks upper/lower case, a digit and non-common passwords. This is a **test example only**.

```bash
python3 scripts/check-starter.py
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-dev.txt
pytest -q
ruff check .
ruff format --check .
docker compose down     # does not delete persistent local data
```

## Project layout

| Path | Purpose / status |
|---|---|
| app/ | Adapted official FastAPI template |
| app/sql/postgres_roles.sql | Draft schema owned by admin, DML-only app_rw and read-only app_ro (not yet applied) |
| terraform/terraform.tfvars | Exact non-secret personal variant values |
| terraform/modules/network/ | 2-AZ VPC, six subnets, security group chain, one NAT and DB-tier NACL |
| terraform/modules/storage/ | Private encrypted versioned S3 attachments and backup buckets |
| terraform/modules/secrets/ | Random credentials in SSM SecureString and k3s token |
| terraform/main.tf | Foundation modules and immutable-tag ECR repository |
| deploy/k8s/platform.yaml | Starter Deployment, NodePort, probes, topology spread, HPA 60%, PDB |
| docs/ARCHITECTURE.md | Planned deployment architecture |
| docs/REPORT-DRAFT.md | Variant table, evidence status, not the final submission |
| docs/adr/ | Initial architectural decisions |
| docs/EVIDENCE-PLAN.md | Actual tests required before making report claims |

## Cloud foundation: plan only

**Do not run terraform apply yet.** The current Terraform stage is only the network, storage, secrets and registry; compute/database/LB/monitoring modules are still missing.
A NAT Gateway, public IPv4, ALB, EC2, disks and related services cost money. Even one NAT Gateway can make a continuous 24/7 deployment incompatible with the $25 monthly cap; check the official calculator and lab spend first. Use short evidence-gathering windows and tear down only after evidence and owner approval.

In CloudShell under the correct Learner Lab account, confirm identity and roles without exposing secret credentials:

```bash
aws sts get-caller-identity
aws configure get region
aws iam get-role --role-name LabRole --query Role.RoleName
aws iam get-instance-profile --instance-profile-name LabInstanceProfile \
  --query InstanceProfile.InstanceProfileName
```

Validate Terraform without creating cloud resources:

```bash
cd terraform
terraform fmt -recursive
terraform init -backend=false
terraform validate
# Run plan only once AWS Learner Lab is active and confirmed:
terraform plan -out=foundation.tfplan
```

Treat state and saved plans as sensitive, because random passwords and SSM values can exist in those files. Local state is acceptable in the assignment if securely protected; never commit it. Before a live deployment, establish an access-restricted state location and backup.

## What's next

Provision and test self-hosted PostgreSQL primary/replica on dedicated encrypted EBS disks, DB password enforcement, 15-minute recovery protection, k3s server and two-AZ ASG, ALB TLS, CI/CD build/scan/push/deploy, monitoring/alerts/logs, backups and drills. These are not completed in this checkpoint. The report must use observed results, not proposed outcomes.

See docs/EVIDENCE-PLAN.md for the sequence and docs/ARCHITECTURE.md for the target design.
