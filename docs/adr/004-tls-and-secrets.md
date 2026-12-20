# ADR 004 — Lab identity and TLS

Status: proposed. Prefer ACM with a verified domain. If none is available, import a self-signed cert and document browser trust warning. Enforce HTTPS and redirect HTTP. Use existing LabRole/LabInstanceProfile, SSM SecureString fallback and runtime-mounted secrets; no access keys or passwords in the repo. The broad lab role is an exception; write a least-privilege target policy and state the actual limitation rather than overclaiming security.
