locals {
  common_labels = {
    "project"     = "taskflow"
    "managed-by"  = "terraform"
    "environment" = var.environment
    "course"      = "AI316B"
  }
}

# ---------------------------------------------------------------------------
# Secrets are generated, never hardcoded (they live only in the state file,
# which is git-ignored).
# ---------------------------------------------------------------------------
resource "random_password" "db" {
  length  = 24
  special = false
}

resource "random_password" "jwt" {
  length  = 48
  special = false
}

# ---------------------------------------------------------------------------
# Networking: isolated user-defined bridge network
# ---------------------------------------------------------------------------
resource "docker_network" "app_net" {
  name   = "${var.project}-net"
  driver = "bridge"

  dynamic "labels" {
    for_each = local.common_labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

# ---------------------------------------------------------------------------
# Images (kept locally on destroy so other labs can reuse them)
# ---------------------------------------------------------------------------
resource "docker_image" "postgres" {
  name         = "postgres:16-alpine"
  keep_locally = true
}

resource "docker_image" "redis" {
  name         = "redis:7-alpine"
  keep_locally = true
}

resource "docker_image" "backend" {
  name         = "${var.registry}/ssed-backend:${var.app_version}"
  keep_locally = true
}

resource "docker_image" "frontend" {
  name         = "${var.registry}/ssed-frontend:${var.app_version}"
  keep_locally = true
}

# ---------------------------------------------------------------------------
# Compute: containers
# ---------------------------------------------------------------------------
resource "docker_container" "postgres" {
  name    = "${var.project}-postgres"
  image   = docker_image.postgres.image_id
  restart = "unless-stopped"

  env = [
    "POSTGRES_DB=taskflow",
    "POSTGRES_USER=taskflow_user",
    "POSTGRES_PASSWORD=${random_password.db.result}",
  ]

  upload {
    file    = "/docker-entrypoint-initdb.d/init.sql"
    content = file("${path.module}/../backend/db/init.sql")
  }

  networks_advanced {
    name    = docker_network.app_net.id
    aliases = ["postgres"]
  }

  dynamic "labels" {
    for_each = merge(local.common_labels, { "tier" = "database" })
    content {
      label = labels.key
      value = labels.value
    }
  }
}

resource "docker_container" "redis" {
  name    = "${var.project}-redis"
  image   = docker_image.redis.image_id
  restart = "unless-stopped"

  networks_advanced {
    name    = docker_network.app_net.id
    aliases = ["redis"]
  }

  dynamic "labels" {
    for_each = merge(local.common_labels, { "tier" = "cache" })
    content {
      label = labels.key
      value = labels.value
    }
  }
}

resource "docker_container" "backend" {
  name    = "${var.project}-backend"
  image   = docker_image.backend.image_id
  restart = "unless-stopped"

  env = [
    "PORT=3000",
    "DATABASE_URL=postgresql://taskflow_user:${random_password.db.result}@postgres:5432/taskflow",
    "REDIS_URL=redis://redis:6379",
    "JWT_SECRET=${random_password.jwt.result}",
  ]

  # No ports block: the API is reachable only on the private network
  networks_advanced {
    name    = docker_network.app_net.id
    aliases = ["backend"]
  }

  dynamic "labels" {
    for_each = merge(local.common_labels, { "tier" = "api" })
    content {
      label = labels.key
      value = labels.value
    }
  }

  depends_on = [docker_container.postgres, docker_container.redis]
}

resource "docker_container" "frontend" {
  name    = "${var.project}-frontend"
  image   = docker_image.frontend.image_id
  restart = "unless-stopped"

  env = [
    "BACKEND_HOST=backend",
    "BACKEND_PORT=3000",
  ]

  ports {
    internal = 80
    external = var.host_port
  }

  networks_advanced {
    name = docker_network.app_net.id
  }

  dynamic "labels" {
    for_each = merge(local.common_labels, { "tier" = "web" })
    content {
      label = labels.key
      value = labels.value
    }
  }

  depends_on = [docker_container.backend]
}
