# Phase 2 implementation — prepared, not deployed

These additional modules complete the *initial code* for five EC2 VMs, a two-zone k3s agent ASG, dedicated EBS disks, PostgreSQL streaming replication, ECR runtime access, an HTTPS ALB and four basic CloudWatch alarms.

**Actual end-to-end runtime tests and Terraform validation of phase 2 remain pending.** Do not apply yet. Source reference: official PostgreSQL 16 passwordcheck documentation (https://www.postgresql.org/docs/16/passwordcheck.html), the PostgreSQL 16 hook API (https://github.com/postgres/postgres/blob/REL_16_STABLE/src/include/commands/user.h), Ubuntu AWS image documentation (https://documentation.ubuntu.com/aws/), and k3s CLI documentation (https://docs.k3s.io/cli/agent and https://docs.k3s.io/cli/server).

## Planned resources

- k3s: one t3.small server and ASG min 2, desired 2, max 4 t3.small agents across two zones; 60% CPU target for steady traffic; HPA CPU remains 60%.
- PostgreSQL 16: t3.small primary and replica, one in each zone, 12 GiB encrypted separate gp3 data volume and 12 GiB encrypted root per DB VM.
- Private instances, SSM only, IMDSv2, unattended security updates. AWS CLI retrieves credentials from SSM SecureString; no literal credential in user data.
- PostgreSQL password hook checks 15+ characters, uppercase/lowercase/digit, no symbol required; pre-hashed input is rejected. It is a custom module and must be compiled and tested on the actual VM. Existing app checker also blocks a short list of common passwords.
- Streaming replication (asynchronous), five-minute WAL archive timeout, ten-minute logical backup, daily base backup and snapshots, seven-day S3/volume snapshot retention. RPO is a target, not achieved evidence until a restore and lag measurement. S3 lifecycle expiry is asynchronous; WAL/base backup pairing across retention must be verified.
- ALB: two public subnets, HTTP redirect, HTTPS self-signed certificate issued for the actual ALB DNS name, NodePort 30080 and readiness health check.
- Four alarms: CPU >70%, target plus ALB 5xx >5/min, unhealthy targets and p95 response time. SNS topic prepared, but notification subscription and test are still required. Dashboard currently shows ALB and ASG metrics only.
- App deploy helper substitutes environment-specific values, uses HTTPS for public transport and requires encrypted PostgreSQL transport. Both lab certificates are untrusted; DB SSL mode requires encryption but does not authenticate its server cert. Move to a trusted CA and verify-full in a real platform.

## Next: review and plan, not apply

1. Preserve current phase 1 source, validate the overlay, review any errors.
2. Verify available Learner Lab credits and actual account spend; all services will be billable if deployed. NAT, ALB and at least five instances may exceed $25 if continuously operated. Use a time-limited trial rather than asserting a 24/7 budget fit. Record calculator estimate and actual spend.
3. Run Terraform plan and review all mandatory resources and zero intended destroys.
4. Only after the owner explicitly approves the spend/time window, apply. Observe all cloud-init logs and correct deployment defects.
5. Build and scan the image from the reviewed commit, push image SHA to ECR, deploy with `ops/deploy-app.sh <SHA>`. CloudShell may not provide sufficient disk or Docker; use GitHub Actions or a suitable authorized build environment.
6. Verify real /readyz, CRUD, S3 expiry, DB role denials, streaming lag, backup restoration and rollout.

## Known limitations before production / final grading

- Single k3s server and NAT are documented failure domains. A zone outage losing the server can disrupt rescheduling. Need actual zone drill and a documented recovery path. No automatic control-plane failover claimed.
- SSM LabRole is broader than desired. K3s pods use the instance role through IMDSv2 (hop limit 2); demonstrate gap and specify least-privilege policy. Secure short join token is retrieved from SSM, but initial server TLS trust is restricted to private network and not pinned to CA hash.
- ALB uses a self-signed certificate; no trusted public browser certificate. DB certificate requires secure lab channel but lacks trusted CA.
- Existing durable database disk is deliberately not auto-reinitialized after node replacement. A manual recovery/reattachment runbook must preserve the data volume and validate recovery; do not reformat a nonempty disk.
- Snapshots are attempted via narrowly tagged script rather than DLM (LabRole permissions need testing). Expiry script can delete only matching project/role/tag snapshots older than seven days. Snapshot and backup lifecycle still require approval for a live deployment.
- Central JSON logs, DB replication and disk metrics, app RED/pod/memory metrics, CI image scanning and rollout workflows, backup restore/failover, load test and cost proof still need implementation or real verification. No fake evidence.
