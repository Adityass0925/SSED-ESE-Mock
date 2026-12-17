output "app_url" {
  description = "TaskFlow entry point served by the Terraform-managed Nginx container"
  value       = "http://localhost:${var.host_port}"
}

output "health_endpoint" {
  description = "Backend health check proxied through Nginx"
  value       = "http://localhost:${var.host_port}/health"
}

output "network_name" {
  description = "User-defined bridge network created by Terraform"
  value       = docker_network.app_net.name
}

output "container_ids" {
  description = "IDs of the provisioned containers"
  value = {
    postgres = docker_container.postgres.id
    redis    = docker_container.redis.id
    backend  = docker_container.backend.id
    frontend = docker_container.frontend.id
  }
}
