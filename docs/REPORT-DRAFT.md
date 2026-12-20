# CSS4005 Final Project — Parking permits (DRAFT)

**Monique Emilia Tumewu · S26078852 · ENG-1**

This is a working outline, not REPORT.pdf or submission-ready evidence. Transfer the verified content into the official report template after implementation. No cloud deployment or failure drill has been done.

## Personal variant table

| Field | Assigned value | Planned / current code | Evidence status |
|---|---|---|---|
| Theme | Parking permits | `APP_NAME`, template CRUD permit sample | Config and offline check |
| Resource prefix | ci-tumewu-moniqueemil-2791 | Terraform tags and resource names; K8s label | Code only |
| VPC CIDR | 10.96.0.0/16 | Network module | CIDR and planned subnet static check |
| Traffic pattern | steady | Modest target tracking, steady-load test | Not yet built/tested |
| RPO | 15 min | Replication, WAL archive and scheduled backup | Not measured |
| RTO | 4 h | Restore and failover runbooks | Not measured |
| Monthly budget cap | $25 | Lab spend counter / budget and short test window | Not verified |
| DB engine | PostgreSQL | Cloud VM primary + replica; local Compose PG | Cloud VM not built |
| ClickHouse | no | No analytics profile enabled | Starter config |
| Cluster | k3s-on-autoscaled-vms | ASG min 2 target design | Not yet built |
| HPA CPU target | 60% | HPA manifest | YAML static check only |
| Password min length | 15 | App checker and SSM generation | Offline checker pass; DB pending |
| Symbol required | no | App checker and SSM generation | Offline checker pass; DB pending |
| CPU alarm | above 70% | CloudWatch planned | Not yet built |
| 5xx alarm | above 5/min | CloudWatch planned | Not yet built |
| Backup retention | 7 days | S3 lifecycle; EBS snapshot schedule planned | Code only, no actual backups |

## Report sections to complete

1. Architecture and track choice with actual topology, instance types and CIDR map.
2. Networking and security evidence with public-tier/app-tier database port tests.
3. VM hardening, launch templates and SSM access.
4. PostgreSQL replication, roles/denials, database-side password policy and 15-minute RPO.
5. Storage, encrypted volumes, snapshot schedule and presigned URL expiry.
6. k3s/ECR/ALB/HPA, traffic-pattern load test and rolling deploy/rollback.
7. CI/CD checks, security findings table, IAM target policy.
8. Monitoring/logging/dashboard, four alerts and evidence of one alert firing/resolving.
9. Measured node/zone/DB failover and restore results, RTO/RPO.
10. Well-Architected review, four ADRs, pricing calculator, lab actual spend, teardown proof.

## Sources

- Official CSS4005 final-project assignment PDF and official starter template (linked in README).
- Include additional sources and documentation used for the live implementation. Do not invent observed outputs.
