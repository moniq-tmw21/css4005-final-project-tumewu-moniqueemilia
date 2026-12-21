# Disaster Recovery Verification

Date: 2026-12-21
Project: Parking permits

## Assigned objectives

- RPO: 15 minutes
- RTO: 4 hours
- PostgreSQL streaming replication across two availability zones

## Observed results

| Test | Observed result |
|---|---|
| Logical backup restore | Test record recovered in 2 seconds |
| Failover | Application read and write recovered in 38 seconds |
| Failover traffic | 24 HTTP 200, 11 HTTP 500, 7 HTTP 502 |
| Pre-failover record | Recovered |
| Post-failover record | Successfully created and retained |
| Failback | Application recovered in 52 seconds |
| Base backup verification | Successful on both VMs |
| Final primary | 10.96.20.10 |
| Final replica | 10.96.21.10 |
| Final replication lag | 0 bytes |
| Final application readiness | True |

Both nodes were rebuilt safely using verified base backups.
The old data directories were preserved.
The original primary was fenced before promoting the standby.
Application writes were quiesced during failback.

The measured recovery durations meet the assigned RTO.
No loss of the synthetic test records was detected.
This does not establish zero data loss for arbitrary concurrent writes.
Failover and failback were not completely downtime-free.

Reproducible drill scripts:
- ops/drill-db-failover.sh
- ops/drill-db-failback.sh
