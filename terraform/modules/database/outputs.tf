output "primary_id" {
  value = aws_instance.db["primary"].id
}
output "replica_id" {
  value = aws_instance.db["replica"].id
}
