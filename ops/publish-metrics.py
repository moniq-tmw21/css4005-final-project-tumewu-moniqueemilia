#!/usr/bin/env python3

import json
import re
import subprocess
import sys
import time
from pathlib import Path

PROJECT = "ci-tumewu-moniqueemil-2791"
NAMESPACE = "CSS4005/ParkingPermits"
REGION = "us-east-1"
STATE = Path("/var/lib/parking-metrics/app-counters.json")
K = ["k3s", "kubectl"]
APP = ["-n", "parking-permits"]

metrics = []


def run(args):
    executables = {
        "k3s": "/usr/local/bin/k3s",
        "aws": "/usr/local/bin/aws",
        "runuser": "/usr/sbin/runuser",
        "df": "/usr/bin/df",
    }
    if not args or args[0] not in executables:
        raise ValueError("Executable is not allowlisted")

    # Arguments are constructed internally; no shell or user commands.
    return subprocess.check_output(  # noqa: S603
        [executables[args[0]], *args[1:]],
        text=True,
        timeout=25,
        shell=False,
    ).strip()


def emit(name, value, unit="Count"):
    metrics.append(
        {
            "MetricName": name,
            "Value": float(value),
            "Unit": unit,
            "Dimensions": [{"Name": "Project", "Value": PROJECT}],
        }
    )


def sql(query):
    return run(
        [
            "runuser",
            "-u",
            "postgres",
            "--",
            "psql",
            "-XAt",
            "-v",
            "ON_ERROR_STOP=1",
            "-d",
            "campus",
            "-c",
            query,
        ]
    )


def aggregate(text):
    result = dict(requests=0.0, errors=0.0, duration=0.0, count=0.0)

    for line in text.splitlines():
        if line.startswith("#") or not line.strip():
            continue

        key, value = line.rsplit(maxsplit=1)

        if 'route="/metrics"' in key:
            continue

        if key.startswith("http_requests_total{"):
            result["requests"] += float(value)
            if re.search(r'status="5[0-9]{2}"', key):
                result["errors"] += float(value)

        elif key.startswith("http_request_duration_seconds_sum{"):
            result["duration"] += float(value)

        elif key.startswith("http_request_duration_seconds_count{"):
            result["count"] += float(value)

    return result


def cluster_metrics():
    nodes = run(K + ["top", "nodes", "--no-headers"])
    valid = []

    for line in nodes.splitlines():
        fields = line.split()
        if len(fields) >= 5 and fields[2].endswith("%"):
            if fields[4].endswith("%"):
                valid.append((float(fields[2][:-1]), float(fields[4][:-1])))

    if not valid:
        raise RuntimeError("No active node metrics")

    emit("MeasuredNodes", len(valid))
    emit("NodeCPUAvgPercent", sum(x[0] for x in valid) / len(valid), "Percent")
    emit("NodeMemoryAvgPercent", sum(x[1] for x in valid) / len(valid), "Percent")

    pods = json.loads(run(K + APP + ["get", "pods", "-l", "app=parking-permits", "-o", "json"]))["items"]

    emit(
        "PodRestarts",
        sum(
            container["restartCount"]
            for pod in pods
            for container in pod.get("status", {}).get("containerStatuses", [])
        ),
    )

    hpa = json.loads(run(K + APP + ["get", "hpa", "parking-permits", "-o", "json"]))
    emit("HPAReplicas", hpa["status"].get("currentReplicas", 0))

    current = {}

    for pod in pods:
        if pod["metadata"].get("deletionTimestamp"):
            continue

        if pod["status"].get("phase") != "Running":
            continue

        name = pod["metadata"]["name"]
        uid = pod["metadata"]["uid"]

        endpoint = f"/api/v1/namespaces/parking-permits/pods/{name}:8000/proxy/metrics"

        current[uid] = aggregate(run(K + ["get", "--raw", endpoint]))

    if not current:
        raise RuntimeError("No running application pods")

    now = time.time()

    if STATE.exists():
        previous = json.loads(STATE.read_text())
        elapsed = now - previous["time"]

        if 30 <= elapsed <= 600:
            delta = dict(requests=0.0, errors=0.0, duration=0.0, count=0.0)

            for uid, counters in current.items():
                old = previous["pods"].get(uid)

                if not old or any(counters[k] < old[k] for k in delta):
                    continue

                for key in delta:
                    delta[key] += counters[key] - old[key]

            emit("AppRequestsPerSecond", delta["requests"] / elapsed, "Count/Second")

            if delta["requests"]:
                emit("App5xxPercent", 100 * delta["errors"] / delta["requests"], "Percent")

            if delta["count"]:
                emit("AppAvgDurationMs", 1000 * delta["duration"] / delta["count"], "Milliseconds")

    return {"time": now, "pods": current}


def database_metrics():
    replica = sql("SELECT pg_is_in_recovery()") == "t"
    role = "Replica" if replica else "Primary"

    connections = sql(
        "SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid()"
    )
    emit(f"DB{role}Connections", connections)

    disk = run(["df", "-P", "/srv/postgres"]).splitlines()[-1].split()[4]
    emit(f"DB{role}DiskPercent", disk.rstrip("%"), "Percent")

    if not replica:
        peers = sql("SELECT count(*) FROM pg_stat_replication WHERE state='streaming'")
        emit("DBStreamingReplicas", peers)

        lag = sql(
            "SELECT max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) "
            "FROM pg_stat_replication WHERE state='streaming'"
        )
        if lag:
            emit("DBReplicationLagBytes", lag, "Bytes")


def main():
    role = sys.argv[1]

    if role == "cluster":
        state = cluster_metrics()
    elif role == "database":
        database_metrics()
        state = None
    else:
        raise ValueError("Unknown monitoring role")

    run(
        [
            "aws",
            "cloudwatch",
            "put-metric-data",
            "--region",
            REGION,
            "--namespace",
            NAMESPACE,
            "--metric-data",
            json.dumps(metrics),
        ]
    )

    if state is not None:
        STATE.parent.mkdir(parents=True, exist_ok=True)
        STATE.write_text(json.dumps(state))

    print("PASS: published", len(metrics), "metrics")
    print(json.dumps(metrics, indent=2))


if __name__ == "__main__":
    main()
