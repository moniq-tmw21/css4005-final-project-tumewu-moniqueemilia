# Parking permits — CSS4005 cloud infrastructure construction

A project-specific adaptation of the official [campus-app template](https://github.com/weeebdev-edu/css4005-final-project). The FastAPI CRUD stores parking permit records (title = permit identifier / vehicle registration; description = holder, parking zone and validity). This platform was deployed and tested in AWS Academy Learner Lab.

- Assigned student: Monique Emilia Tumewu, S26078852, ENG-1
- Cloud platform: AWS Academy Learner Lab, us-east-1.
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
| app/sql/postgres_roles.sql | Draft schema owned by admin, DML-only app_rw and read-only app_ro (deployed and tested) |
| terraform/terraform.tfvars | Exact non-secret personal variant values |
| terraform/modules/network/ | 2-AZ VPC, six subnets, security group chain, one NAT and DB-tier NACL |
| terraform/modules/storage/ | Private encrypted versioned S3 attachments and backup buckets |
| terraform/modules/secrets/ | Random credentials in SSM SecureString and k3s token |
| terraform/main.tf | Foundation modules and immutable-tag ECR repository |
| deploy/k8s/platform.yaml | Deployment, NodePort, probes, topology spread, HPA 60%, PDB |
| docs/ARCHITECTURE.md | Deployment architecture |
| docs/REPORT-DRAFT.md | Variant table, evidence status, not the final submission |
| docs/adr/ | Initial architectural decisions |
| docs/EVIDENCE-PLAN.md | Actual tests required before making report claims |

## Cloud deployment

The tested platform uses a two-AZ VPC, a public HTTPS ALB, private EC2
instances, k3s with an Auto Scaling Group, PostgreSQL primary and replica,
ECR, S3, SSM Parameter Store, CloudWatch metrics and centralized logs.

Review the Terraform configuration and actual Learner Lab budget
before provisioning. Never commit Terraform state, plans or credentials.
Learner Lab blocks the S3 Object Lock configuration API, so the bucket
creation step is handled separately while supported bucket configuration
remains managed by Terraform.

Do not apply a Terraform plan that unexpectedly replaces database
or control-plane instances.

## Verification

- Application CRUD, attachment integrity and signed URL expiration
- PostgreSQL password policy and restricted roles
- Streaming replication and scheduled backup restore
- HPA scale-out and scale-in
- Pod eviction, zone drain and rolling rollback
- Centralized logs and request tracing
- CloudWatch dashboard with 13 widgets
- CloudWatch alarm and SNS action simulation
- Failover in 38 seconds and failback in 52 seconds

See [disaster recovery evidence](docs/evidence/disaster-recovery.md).

The platform uses a self-signed HTTPS certificate for teaching purposes.
The CRUD API uses synthetic data only and is not a production
authentication system.
