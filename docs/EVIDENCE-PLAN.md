# Implementation and evidence checklist

## Phase 1 — local and infrastructure foundation

- [x] Read official assignment; verify source repository's parent and default branch.
- [x] Preserve original FastAPI template; adapt parking permit theme and password policy.
- [x] Draft network, S3, SSM, ECR and K8s resource definitions.
- [x] Offline check variant, CIDRs, password behavior, YAML and Python syntax.
- [ ] Run real pytest and Ruff checks; run local Docker/Compose PostgreSQL smoke test.
- [ ] Confirm AWS Learner Lab status, account, region and LabInstanceProfile.
- [ ] Review cost estimates, lab credits and approved test window.
- [ ] Terraform fmt, init, validate and cloud plan. No apply until reviewed.

## Phase 2 — complete missing Terraform resources

- [ ] Launch templates for server/agents and PostgreSQL primary/replica; encrypted OS and DB data disks.
- [ ] Private bootstrapping via SSM, no committed secrets; repeated builds and health verification.
- [ ] PostgreSQL migration, replication, database-side password enforcement and app roles.
- [ ] WAL and logical backups to S3 plus DB data volume snapshots; seven-day retention. Prove restore.
- [ ] Agent ASG min 2 across AZs, steady target-tracking node policy.
- [ ] ECR build/push, runtime registry credentials and SSM-to-K8s secret materialization.
- [ ] ALB in two public subnets over TLS, /readyz health checks, HTTP redirect.
- [ ] Full GitHub Actions lint/test/build/gitleaks/image+IaC scans, SHA push, deploy and rollback.

## Phase 3 — evidence only from actual execution

- [ ] Record nodes with topology labels, pods, HPA and rollout history.
- [ ] Verify connectivity: private DB port reachable from app tier, denied from public tier.
- [ ] Show PostgreSQL replicas and role denial checks (non-admin DDL and app_ro writes denied).
- [ ] Prove weak password rejection in PostgreSQL and in app API.
- [ ] Show authenticated signed S3 access works and fails after URL expiry.
- [ ] Record backup checksums, timestamps, restored row IDs and measured RPO/RTO.
- [ ] Generate steady load, capture request rate, 5xx, latency, replica changes and node changes.
- [ ] Record continuous requests while rolling update/rollback, killing a pod, replacing an agent, and testing zone failure.
- [ ] Record successful DB failover and re-point the app; measure real downtime/data loss.
- [ ] CloudWatch LB RED, application/node/pod/DB metrics, 4+ alarms including CPU >70 and HTTP 5xx >5/min, and log tracing.
- [ ] Show alert firing/resolving and project spend counter or budget threshold.
- [ ] Complete report, demo and defense prep; teardown only with approval after evidence.

## Evidence handling

Keep logs/screenshots in a private evidence folder. Redact AWS account IDs where not necessary, all tokens, passwords, temporary session keys, presigned URL signatures and any real permit records. Label every artifact with project prefix and actual timestamp. Preserve raw test output. Record failures too. Do not claim a passed test based solely on code.
