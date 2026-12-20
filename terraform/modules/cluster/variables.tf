variable "resource_prefix" {
  type = string
}
variable "region" {
  type = string
}
variable "ami_id" {
  type = string
}
variable "instance_profile" {
  type = string
}
variable "subnet_ids" {
  type = list(string)
}
variable "security_group" {
  type = string
}
variable "server_ip" {
  type = string
}
variable "target_group_arn" {
  type = string
}
variable "token_parameter" {
  type = string
}
variable "ecr_repository" {
  type = string
}
variable "node_cpu_target" {
  type = number
}
variable "common_bootstrap" {
  type = string
}
