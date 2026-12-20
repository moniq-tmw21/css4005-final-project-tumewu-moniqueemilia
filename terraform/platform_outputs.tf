output "alb_dns_name" {
  value = module.loadbalancer.dns_name
}
output "app_https_url" {
  value = "https://${module.loadbalancer.dns_name}"
}
output "k3s_server_id" {
  value = module.cluster.server_id
}
output "k3s_agent_asg" {
  value = module.cluster.asg_name
}
output "postgres_primary_id" {
  value = module.database.primary_id
}
output "postgres_replica_id" {
  value = module.database.replica_id
}
output "postgres_primary_ip" {
  value = local.primary_ip
}
output "postgres_replica_ip" {
  value = local.replica_ip
}
output "monitoring_topic_arn" {
  value = module.monitoring.topic_arn
}
