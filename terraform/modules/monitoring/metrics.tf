locals {
  custom_metric_definitions = [
    { title = "Application request rate", x = 0, y = 12, metrics = ["AppRequestsPerSecond"] },
    { title = "Application 5xx error percentage", x = 12, y = 12, metrics = ["App5xxPercent"] },
    { title = "Application mean latency (ms)", x = 0, y = 18, metrics = ["AppAvgDurationMs"] },
    { title = "Node CPU and memory (%)", x = 12, y = 18, metrics = ["NodeCPUAvgPercent", "NodeMemoryAvgPercent"] },
    { title = "HPA replicas and current pod restarts", x = 0, y = 24, metrics = ["HPAReplicas", "PodRestarts"] },
    { title = "Database connections", x = 12, y = 24, metrics = ["DBPrimaryConnections", "DBReplicaConnections"] },
    { title = "Database disk utilization (%)", x = 0, y = 30, metrics = ["DBPrimaryDiskPercent", "DBReplicaDiskPercent"] },
    { title = "PostgreSQL replication lag (bytes)", x = 12, y = 30, metrics = ["DBReplicationLagBytes"] },
    { title = "Measured Kubernetes nodes and streaming replicas", x = 0, y = 36, metrics = ["MeasuredNodes", "DBStreamingReplicas"] }
  ]

  custom_metric_widgets = [
    for widget in local.custom_metric_definitions : {
      type   = "metric"
      x      = widget.x
      y      = widget.y
      width  = 12
      height = 6
      properties = {
        title  = widget.title
        region = data.aws_region.current.name
        period = 120
        stat   = "Average"
        view   = "timeSeries"
        metrics = [
          for metric in widget.metrics :
          ["CSS4005/ParkingPermits", metric, "Project", var.resource_prefix]
        ]
      }
    }
  ]
}
