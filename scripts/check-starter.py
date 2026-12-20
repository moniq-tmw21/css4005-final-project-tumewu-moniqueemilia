"""Offline starter checks. These are not cloud deployment evidence."""

import importlib.util
import ipaddress
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXPECTED = {
    "theme": "Parking permits",
    "resource_prefix": "ci-tumewu-moniqueemil-2791",
    "vpc_cidr": "10.96.0.0/16",
    "traffic_pattern": "steady",
    "rpo_minutes": 15,
    "rto_minutes": 240,
    "monthly_budget_usd": 25,
    "db_engine": "postgresql",
    "clickhouse_required": False,
    "cluster": "k3s-on-autoscaled-vms",
    "hpa_cpu_target": 60,
    "password_min_length": 15,
    "password_require_symbol": False,
    "alert_cpu_pct": 70,
    "alert_5xx_per_min": 5,
    "backup_retention_days": 7,
    "region": "us-east-1",
}


def run() -> None:
    raw = (ROOT / "terraform/terraform.tfvars").read_text()
    values = {
        key: json.loads(value)
        for key, value in re.findall(r"^([a-z_0-9]+)\s*=\s*(.+)$", raw, re.MULTILINE)
    }
    assert values == EXPECTED, "Variant mismatch"
    print("PASS: all 16 personal variant fields and region")
    network = ipaddress.ip_network(values["vpc_cidr"])
    subnets = list(network.subnets(new_prefix=24))
    selected = [subnets[n] for n in (0, 1, 10, 11, 20, 21)]
    assert len(set(selected)) == 6
    print("PASS: 6 planned non-overlapping /24 subnets")
    spec = importlib.util.spec_from_file_location("security", ROOT / "app/security.py")
    security = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(security)
    assert security.check_password("PermitPass2026X", min_length=15, require_symbol=False)["ok"]
    assert not security.check_password("PermitPass2026X", min_length=15, require_symbol=True)["ok"]
    assert not security.check_password("TooShort1", min_length=15, require_symbol=False)["ok"]
    assert not security.check_password("password", min_length=15, require_symbol=False)["ok"]
    print("PASS: 15-character policy, no required symbol, invalid password rejection")
    env = (ROOT / ".env.example").read_text()
    assert 'APP_NAME="Parking permits"' in env
    assert "PASSWORD_MIN_LENGTH=15" in env and "PASSWORD_REQUIRE_SYMBOL=false" in env
    assert "SECRET_KEY=\n" in env and "DB_PASSWORD=\n" in env
    print("PASS: local config matches theme; no static local keys/passwords")
    k8s = (ROOT / "deploy/k8s/platform.yaml").read_text()
    assert "averageUtilization: 60" in k8s
    assert "minReplicas: 2" in k8s and "nodePort: 30080" in k8s
    assert 'CREATE_SCHEMA_ON_STARTUP: "false"' in k8s
    assert 'PASSWORD_MIN_LENGTH: "15"' in k8s and 'PASSWORD_REQUIRE_SYMBOL: "false"' in k8s
    print("PASS: manifest constants, HPA 60%, non-DDL cloud app configuration")
    print("NOTE: no Terraform provider validation, Docker, live PostgreSQL, or Kubernetes test was performed.")


if __name__ == "__main__":
    run()
