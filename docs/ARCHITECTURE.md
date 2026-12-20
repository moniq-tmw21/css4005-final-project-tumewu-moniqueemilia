# Proposed target architecture — not live evidence

AWS track: us-east-1, two available zones selected by Terraform (AZ names depend on account).

```mermaid
flowchart TD
    Users[Users]
    subgraph VPC["VPC 10.96.0.0/16"]
        subgraph A["Availability Zone 1"]
            PubA["Public · 10.96.0.0/24"]
            NAT["Single NAT Gateway"]
            AppA["App · 10.96.10.0/24"]
            Server["k3s server"]
            AgentA["k3s agent"]
            DBA["DB · 10.96.20.0/24"]
            PG1["PostgreSQL primary + encrypted EBS"]
            PubA --- NAT
            AppA --- Server
            AppA --- AgentA
            DBA --- PG1
        end
        subgraph B["Availability Zone 2"]
            PubB["Public · 10.96.1.0/24"]
            AppB["App · 10.96.11.0/24"]
            AgentB["k3s agent"]
            DBB["DB · 10.96.21.0/24"]
            PG2["PostgreSQL replica + encrypted EBS"]
            AppB --- AgentB
            DBB --- PG2
        end
        ALB["Public ALB: 80 redirect to 443"]
        ALB --- PubA
        ALB --- PubB
        ALB -->|NodePort 30080 + readiness| AgentA
        ALB --> AgentB
        Server -->|k3s control plane| AgentA
        Server --> AgentB
        AgentA -->|TCP 5432| PG1
        AgentB -->|TCP 5432| PG1
        PG1 -->|Streaming WAL replication| PG2
        AppA -. egress .-> NAT
        AppB -. egress .-> NAT
        DBA -. egress .-> NAT
        DBB -. egress .-> NAT
    end
    Users -->|HTTPS| ALB
    Agents["Agents / app"]
    AgentA --- Agents
    AgentB --- Agents
    ECR["ECR SHA-tagged images"]
    SSM["SSM Parameter Store SecureString"]
    S3["S3 private attachments and backups"]
    CW["CloudWatch: metrics, alarms, logs"]
    Agents --> ECR
    Agents --> SSM
    Agents --> S3
    PG1 --> S3
    Agents --> CW
    PG1 --> CW
    PG2 --> CW
```

Only network, S3, SSM and ECR foundational Terraform is present; the rest is the planned target. The ALB is not yet provisioned. A preferred single NAT improves cost but leaves private off-VPC egress dependent on one AZ. A single control-plane server can also prevent new scheduling during loss of its zone; zone drill outcomes must be measured, and the control-plane failure limitation disclosed or remedied. RPO target: 15 minutes, with streaming replication and a tested WAL/archive/backup strategy. RTO target: 4 hours, measured using restore and failover drills.

## Proposed security group matrix

| Group | Ingress | Source | Justification |
|---|---|---|---|
| ALB | TCP 80/443 | internet | redirect and HTTPS |
| App | TCP 30080 | ALB SG | NodePort + health checks |
| App | TCP 6443, 10250, 30080 | app SG | k3s API, kubelet, internal Service traffic |
| App | UDP 8472 | app SG | Flannel VXLAN |
| DB | TCP 5432 | app SG | app DB connections |
| DB | TCP 5432 | DB SG | replica streaming |
| Private SG egress | all | external via NAT | packages, AWS APIs, peer connectivity |
| ALB SG egress | TCP 30080 | app SG | app requests |
| DB NACL | 5432 from app/DB subnets; deny other 5432 | explicit CIDRs | second layer; SG prevents unsolicited inbound |
| DB NACL | web egress and return ephemeral TCP | NAT path | authenticated AWS API and security updates |

No inbound SSH. Use SSM Session Manager. Review rules against actual service ports during deployment; run reachability tests from app and public subnets.

## Assumptions / open design decisions

- LabRole and LabInstanceProfile are available, but not verified for this account.
- Cloud NAT choice may need revision after cost calculator; any alternative requires a documented ADR.
- K3s agent credentials, ECR token refresh, IMDS access restrictions, node zone labels and DB bootstrap are to be implemented with launch templates.
- DB password policy must be enforced at the database itself, not only in FastAPI. Test a PostgreSQL extension or restricted password-change procedure.
- Budget alarm or Learner Lab spend-counter screenshot pending.
