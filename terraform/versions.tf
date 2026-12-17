terraform {
  required_version = ">= 1.9.0"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "docker" {
  # Windows Docker Desktop: npipe:////./pipe/docker_engine
  # Linux / WSL2 / macOS:   unix:///var/run/docker.sock
  host = var.docker_host
}
