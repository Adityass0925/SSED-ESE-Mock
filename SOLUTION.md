# Solution Guide – How to run every lab

Tested on Windows 11 + Docker Desktop (WSL2 engine), Git Bash, VirtualBox 7.2 + Vagrant 2.4, minikube 1.39 (docker driver), Terraform 1.9.8, Helm 3.16, jq 1.7.1.
Written answers: [ANSWERS.md](ANSWERS.md). Command logs and evidence: [docs/evidence/](docs/evidence/).

| Lab | Files | Result (verify.sh) |
|---|---|---|
| 1 | `backend/Dockerfile`, `frontend/Dockerfile`, `frontend/nginx.conf`, `docker-compose.yml` | 18/18 |
| 2 | `vm/Vagrantfile`, `vm/provision.sh`, `vm/docker-compose.vm.yml` | 12/12 |
| 3 | `terraform/*.tf`, `terraform/destroy.log` | 15/15 live, 12/15 after destroy (TC3.5 skipped by design) |
| 4 | `k8s/*.yaml` | 20/20 |
| 5 | `helm/ssed-makeup/` | 18/18 |
| 6 | `monitoring/` | 17/17 (also with `REQUIRE_FIRING_ALERT=true`) |

## 0. Prerequisites
```bash
cp .env.example .env          # then set a long random JWT_SECRET
export PATH="/d/tools:$PATH"  # jq, terraform, helm (Windows/Git Bash)
```

## Lab 1 – Compose + Nginx
```bash
docker compose up -d --build
curl http://localhost/health            # {"status":"ok","postgres":"ok","redis":"ok"}
docker compose exec frontend nginx -t && docker compose exec frontend nginx -s reload
./verify.sh -c verify.env --suite lab1 -v
```
Design notes:
* One user-defined bridge `app-net`. Only `frontend` publishes `80:80`. Backend, Postgres and Redis have **no** `ports:`.
* `frontend/nginx.conf` is an **nginx template**: `${BACKEND_HOST}:${BACKEND_PORT}` is filled in at container start, so the same image works in Compose (`backend`) and Kubernetes (`ssed-backend-svc`). nginx's own `$host` etc. are untouched.
* Health-checked `depends_on`: postgres/redis healthy → backend healthy → frontend.

## Lab 2 – Registry + VM
```bash
docker run -d -p 5000:5000 --restart unless-stopped --name local-registry registry:2
docker push localhost:5000/ssed-frontend:1.0.0 && docker push localhost:5000/ssed-backend:1.0.0
APP_VERSION=2.0.0 docker compose build && docker push localhost:5000/ssed-frontend:2.0.0   # for Lab 5
cd vm && vagrant up            # Ubuntu 22.04, IP 192.168.56.10, ufw: 22+80 only, pulls from 192.168.56.1:5000
curl http://192.168.56.10
```
`verify.env`: `VM_PUBLIC_IP="192.168.56.10"`, `VM_SSH_USER="vagrant"`, `VM_SSH_KEY="<repo>/vm/.vagrant/machines/default/virtualbox/private_key"`.

Gotchas:
* VirtualBox on a Hyper-V/WSL2 host runs in **NEM mode**. With 2 vCPUs the kernel hung at boot, so use `vb.cpus = 1`, `boot_timeout = 900`, and a serial port (`--uart1`).
* Vagrant crashed on stale `<inaccessible>` VMs in VirtualBox. Fix with `VBoxManage unregistervm <uuid>`.
* Inside the VM, `localhost:5000` is the VM itself. Pull from the **host IP** and list it in the VM's `insecure-registries`.

## Lab 3 – Terraform (kreuzwerker/docker)
```bash
terraform -chdir=terraform fmt -recursive
terraform -chdir=terraform init
terraform -chdir=terraform plan -out=tfplan && terraform -chdir=terraform apply tfplan
terraform -chdir=terraform output                       # app_url = http://localhost:8090
terraform -chdir=terraform state list
terraform -chdir=terraform plan -detailed-exitcode      # exit 0 = zero drift
# minor change: variables.tf environment "lab3" -> "lab3-modified", then plan + apply
terraform -chdir=./terraform destroy 2>&1 | tee ./terraform/destroy.log
# verify.env: TF_EXPECT_DESTROYED=true
```
* Windows provider host: `npipe:////./pipe/docker_engine`. On Linux: `unix:///var/run/docker.sock` (`-var docker_host=...`).
* Secrets come from `random_password`, so nothing is hardcoded and they live only in the git-ignored state.

## Lab 4 – Kubernetes (minikube)
```bash
minikube start -p ssed --driver=docker --memory=3072 --cpus=2
for i in localhost:5000/ssed-frontend:1.0.0 localhost:5000/ssed-frontend:2.0.0 \
         localhost:5000/ssed-backend:1.0.0 postgres:16-alpine redis:7-alpine; do minikube -p ssed image load $i; done
kubectl apply -f ./k8s && kubectl rollout status deploy/ssed-frontend
kubectl delete pod <one-frontend-pod>; kubectl get pods -w      # self-healing
kubectl port-forward svc/ssed-frontend-svc 8081:80             # http://localhost:8081
./verify.sh -c verify.env --suite lab4 --allow-destructive -v
```

## Lab 5 – Helm
```bash
helm lint --strict ./helm/ssed-makeup
helm install  ssed-release ./helm/ssed-makeup -n ssed-helm --create-namespace --set image.tag=1.0.0 --wait   # Rev 1
helm upgrade  ssed-release ./helm/ssed-makeup -n ssed-helm --set image.tag=2.0.0 --wait                      # Rev 2 (green v2 badge)
helm history  ssed-release -n ssed-helm
helm rollback ssed-release 1 -n ssed-helm --wait                                                             # Rev 3 "Rollback to 1"
helm uninstall ssed-release -n ssed-helm --wait
./verify.sh -c verify.env --suite lab5 --allow-destructive -v
```
The chart prefixes every resource with the release name, so several releases can live side by side. The Secret is generated once and reused on upgrade via `lookup`.

## Lab 6 – Prometheus + Grafana
```bash
docker compose -f monitoring/docker-compose.yml up -d     # joins app-net to scrape backend:3000/metrics
# Prometheus http://localhost:9090  |  Grafana http://localhost:3000 (admin/admin)  -> "TaskFlow Service Overview"
node monitoring/loadgen.mjs http://127.0.0.1 60 20 mixed  # throughput
node monitoring/loadgen.mjs http://127.0.0.1 100 40 login # latency spike -> TaskFlowHighLatency firing
docker compose stop backend                               # -> TaskFlowBackendDown firing, nginx 502
docker compose start backend
REQUIRE_FIRING_ALERT=true ./verify.sh -c verify.env --suite lab6 -v
```

## Full grading run
Result: **99/100** (`docs/evidence/verify-all.log`, `report.json`).

The one failure is **TC1.7**: the README puts **Grafana on host port 3000**, and TC1.7 asserts that `127.0.0.1:3000` is closed (to prove the backend isn't published). When Lab 6 is running, Grafana owns that port, so TC1.7 fails even though the backend publishes nothing (`docker port` is empty and TC1.3 passes). Either run `--suite lab1` before starting monitoring (18/18), or stop Grafana during the Lab 1 check.
```bash
./verify.sh -c verify.env --suite all --allow-destructive --strict --json report.json --junit junit.xml
```
