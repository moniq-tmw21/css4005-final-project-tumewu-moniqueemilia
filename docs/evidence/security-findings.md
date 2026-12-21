# Security Findings

Project: ci-tumewu-moniqueemil-2791

| Scanner | Finding | Disposition | Justification |
|---|---|---|---|
| Gitleaks | README.md, line 34 | False positive | Synthetic password policy example, not an authentication credential. |
| Gitleaks | tests/test_app.py, line 73 | False positive | Synthetic password policy unit test, not an authentication credential. |

Only the two exact historical fingerprints are excluded.
All other Gitleaks rules remain enabled and blocking.
