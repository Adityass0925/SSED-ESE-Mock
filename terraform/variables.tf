variable "docker_host" {
  description = "Docker daemon endpoint used by the docker provider"
  type        = string
  default     = "npipe:////./pipe/docker_engine"
}

variable "project" {
  description = "Prefix for every provisioned resource"
  type        = string
  default     = "tf-taskflow"
}

variable "environment" {
  description = "Environment label applied to all resources"
  type        = string
  default     = "lab3-modified"
}

variable "app_version" {
  description = "TaskFlow image tag pushed to the local registry in Lab 2"
  type        = string
  default     = "1.0.0"
}

variable "registry" {
  description = "Registry that holds the TaskFlow images"
  type        = string
  default     = "localhost:5000"
}

variable "host_port" {
  description = "Host port published by the Nginx/frontend container (80 is used by Lab 1)"
  type        = number
  default     = 8090
}
