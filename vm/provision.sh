#!/usr/bin/env bash
# Runs as root inside the VM (vagrant provision)
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# 1. Docker Engine + Compose v2 + ufw
if ! command -v docker >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq docker.io docker-compose-v2 ufw >/dev/null
fi
usermod -aG docker vagrant

# 2. Allow pulling from the host registry over plain HTTP
mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<JSON
{ "insecure-registries": ["${REGISTRY}"] }
JSON
systemctl restart docker

# 3. Firewall: only SSH + HTTP inbound
ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw allow 80/tcp
ufw --force enable
ufw status verbose

# 4. App secrets live only on the VM (generated once)
cd /home/vagrant/taskflow
if [ ! -f .env ]; then
  DB_PASS=$(openssl rand -hex 16)
  cat > .env <<ENV
REGISTRY=${REGISTRY}
APP_VERSION=${APP_VERSION}
POSTGRES_DB=taskflow
POSTGRES_USER=taskflow_user
POSTGRES_PASSWORD=${DB_PASS}
DATABASE_URL=postgresql://taskflow_user:${DB_PASS}@postgres:5432/taskflow
REDIS_URL=redis://redis:6379
JWT_SECRET=$(openssl rand -hex 32)
PORT=3000
ENV
  chmod 600 .env
fi
chown -R vagrant:vagrant /home/vagrant/taskflow

# 5. Pull published images from the registry and run detached
docker compose pull
docker compose up -d
docker ps --format 'table {{.Image}}\t{{.Status}}\t{{.Ports}}'
