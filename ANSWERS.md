# AI316B – SSED ESE Mock: Written Answers

Each answer refers to the files in this repository. Command output saved as evidence is in [`docs/evidence/`](docs/evidence/).

---

## Lab 1 – Docker Compose & Nginx

### Q1. Why is a user-defined bridge network preferred over the default bridge network for multi-service applications?

1. **Built-in DNS service discovery.** On a user-defined bridge (`app-net` in `docker-compose.yml`), Docker's embedded DNS (`127.0.0.11`) resolves container and service names. The frontend reaches the API as `backend:3000` and the API reaches `postgres:5432` and `redis:6379`. The default `bridge` network has no name resolution, so containers would need hard-coded IPs (which change on every restart) or the deprecated `--link`.
2. **Isolation.** Only containers explicitly attached to `app-net` can talk to each other. Every container started without a network lands on the default bridge, so they can all reach each other. Separate user-defined networks segment tiers (here, the monitoring stack has its own `monitoring` network and joins `app-net` only to scrape the API).
3. **Attach and detach at runtime.** A running container can be connected to or disconnected from a user-defined network (`docker network connect`) without being recreated.
4. **Per-network configuration.** Subnet, gateway, MTU, IPv6 and similar options are set per network instead of globally on `docker0`.
5. **Least exposure.** Combined with not publishing ports, the backend, Postgres and Redis are reachable only inside `app-net`. Only Nginx publishes port 80 to the host. (Verified: TC1.3/TC1.7. `curl 127.0.0.1:3000` from the host fails.)

### Q2. Explain how Nginx acts as a reverse proxy in your setup and state the purpose of forwarding original client headers.

The `frontend` container runs Nginx (`frontend/nginx.conf`), the only service published to the host (`80:80`). It is the single entry point:

* `location /` serves the built React SPA from `/usr/share/nginx/html` (with `try_files … /index.html` for client-side routing).
* `location /api/` and `location /health` are proxied with `proxy_pass` to the `taskflow_backend` upstream. That upstream is `backend:3000` in Compose and `ssed-backend-svc:3000` in Kubernetes; the name is injected through `BACKEND_HOST` by the nginx image's envsubst template step. The browser only ever talks to Nginx on port 80, so there are no CORS problems and the API port is never exposed. Upstream keep-alive connections are reused (`proxy_http_version 1.1`, `Connection ""`).
* The config was validated with `nginx -t` and applied with `nginx -s reload`. On reload the master process starts new workers with the new config while old workers finish their in-flight requests, so no connections are dropped.

**Why forward the original client headers?** Behind a proxy, the backend sees the TCP connection coming from Nginx, not from the user. The four headers preserve the original request metadata:

| Header | Purpose |
|---|---|
| `Host $host` | The original host name the client requested (virtual hosting, absolute URL and redirect generation) |
| `X-Real-IP $remote_addr` | The real client IP, for logging, rate limiting, geo/IP allow-lists and auditing |
| `X-Forwarded-For $proxy_add_x_forwarded_for` | The full chain of client and proxy IPs when there are several proxy hops |
| `X-Forwarded-Proto $scheme` | Whether the client used HTTP or HTTPS, so the app builds correct URLs, sets `Secure` cookies and enforces HTTPS redirects |

Without them, every request would look like it came from the Nginx container's IP over plain HTTP.

---

## Lab 2 – Registry & VM deployment

### Q. Outline the end-to-end steps required to move a locally built container image to a running state on a remote VM.

1. **Build** a versioned image: `docker compose build`, which produces `localhost:5000/ssed-frontend:1.0.0` and `localhost:5000/ssed-backend:1.0.0`. Use immutable SemVer tags, never `:latest`.
2. **Run a registry** (`docker run -d -p 5000:5000 --name local-registry registry:2`), or log in to Docker Hub or another cloud registry (`docker login`).
3. **Tag and push:** `docker push localhost:5000/ssed-frontend:1.0.0`. The layers and manifest are uploaded. Check with `curl localhost:5000/v2/_catalog` and `/v2/<repo>/tags/list`.
4. **Provision the VM** (`vm/Vagrantfile`: Ubuntu 22.04 on VirtualBox, host-only IP `192.168.56.10`) and **install Docker** (`vm/provision.sh`).
5. **Harden the network:** `ufw default deny incoming`, `ufw allow OpenSSH`, `ufw allow 80/tcp`, `ufw enable`. Publish only port 80. Docker-published ports bypass ufw, so the backend, Postgres and Redis are simply never published.
6. **Trust the registry:** the VM's `localhost` is the VM itself, so the VM pulls from the host's IP (`192.168.56.1:5000`). Because that registry is plain HTTP, it is added to `/etc/docker/daemon.json` under `insecure-registries` (or you use TLS or a cloud registry), and Docker is restarted.
7. **Provide runtime config and secrets** on the VM (a `.env` with `DATABASE_URL`, `REDIS_URL` and `JWT_SECRET`, generated on the VM with `openssl rand` and set to mode `600`). Secrets are never baked into images.
8. **Pull and run detached:** `docker compose pull && docker compose up -d` using `vm/docker-compose.vm.yml` (Postgres, Redis, backend and frontend; only `80:80` published).
9. **Verify:** `docker ps` on the VM shows `…/ssed-frontend:1.0.0 Up`. From the host, `http://192.168.56.10` returns the UI, and ports 3000/3001/5432/6379 are closed.
10. **Release a new version:** build and push a new tag, change `APP_VERSION`, run `docker compose pull && up -d`. To roll back, switch to the previous tag.

---

## Lab 3 – Terraform

### Q1. How does Terraform support declarative provisioning? What are the roles of providers and the state file?

**Declarative:** the `.tf` files (`terraform/main.tf`) describe the *desired end state*: one bridge network, four containers, labels and published port 8090. You don't write the steps to get there. Terraform builds a dependency graph from references (for example, `docker_container.backend` refers to `docker_network.app_net.id` and `random_password.db.result`). It then compares the desired state with the real state and works out the create, update and delete actions itself, in parallel where it can. Running it again with no changes does nothing (idempotency: `plan -detailed-exitcode` returns `0`). The configuration is version-controlled, reviewable and repeatable.

**Providers** are plugins that translate resources into API calls for a specific platform. Here, `kreuzwerker/docker` talks to the Docker Engine API (`npipe:////./pipe/docker_engine` on Windows, `unix:///var/run/docker.sock` on Linux), and `hashicorp/random` generates the DB password and JWT secret. `terraform init` downloads them, and `.terraform.lock.hcl` pins their versions and checksums.

**The state file** (`terraform.tfstate`) maps each resource address (`docker_container.frontend`) to the real object ID, together with its last-known attributes and dependencies. Terraform uses it to:

* compute diffs and detect drift,
* know what it manages (and therefore what to destroy),
* order operations correctly, and
* store outputs.

It can contain secrets (the generated passwords), so it is git-ignored (`*.tfstate`). In a team it would live in a locked remote backend (S3 with DynamoDB, Terraform Cloud and so on).

### Q2. What happens during `init`, `plan`, `apply` and `destroy`?

| Stage | What happens |
|---|---|
| `terraform init` | Initialises the working directory. It configures the backend (where state lives), downloads providers (and modules) into `.terraform/`, and writes or validates `.terraform.lock.hcl`. Safe to re-run. |
| `terraform plan` | Refreshes state against the real infrastructure, compares it with the configuration, and prints an execution plan (`+` create, `~` update, `-/+` replace, `-` destroy) without changing anything. `-out=tfplan` saves the exact plan, and `-detailed-exitcode` returns 0 for no changes, 2 for changes, 1 for an error. |
| `terraform apply` | Runs the plan: calls provider APIs in dependency order, records each result in state, and prints outputs (`app_url = "http://localhost:8090"`). Changing the `environment` label forced container replacement, since Docker labels are immutable: `Apply complete! Resources: 5 added, 0 changed, 5 destroyed.` |
| `terraform destroy` | Plans and runs deletion of every resource in state, in reverse dependency order. Afterwards state is empty. Our log: `Destroy complete! Resources: 11 destroyed.` (`terraform/destroy.log`). |

---

## Lab 4 – Kubernetes

### Q. Purpose of `apiVersion`, `kind`, `metadata`, `spec`, `replicas`, `selector`, `template`, Service `type`, `port`, `targetPort`

| Field | Purpose (with this project's values) |
|---|---|
| `apiVersion` | The API group and version that defines the object's schema. Deployments use `apps/v1`; Services, Secrets and ConfigMaps use core `v1`. |
| `kind` | The type of object to create: `Deployment`, `Service`, `Secret`, `ConfigMap`. |
| `metadata` | The object's identity: `name` (`ssed-frontend`), `namespace` (default), `labels` (`app: ssed-frontend`, `tier: web`) and annotations. Labels are what selectors match on. |
| `spec` | The desired state of the object. The controller keeps reconciling the actual `status` towards it. |
| `replicas` | How many identical Pods the Deployment's ReplicaSet keeps running: `3` for the stateless frontend. When one Pod was deleted, a new one with a new UID was created within seconds (self-healing, TC4.6). |
| `selector` | `matchLabels` (`app: ssed-frontend, tier: web`) tells the Deployment which Pods it owns. It must match `template.metadata.labels`. In a Service, `selector` picks the Pods that become its Endpoints. |
| `template` | The Pod blueprint used to create every replica: labels, containers, `image: localhost:5000/ssed-frontend:1.0.0`, `imagePullPolicy: IfNotPresent`, `containerPort: 80`, env, probes and resources. Changing it triggers a rolling update. |
| Service `type` | How the Service is exposed. `ClusterIP` (`ssed-backend-svc`, `postgres`, `redis`) gives a virtual IP reachable only inside the cluster. `NodePort` (`ssed-frontend-svc`, `nodePort: 30080`) also opens a port on every node for external access. `LoadBalancer` asks a cloud provider for an external load balancer. |
| `port` | The port the Service itself listens on, at its ClusterIP or DNS name (`ssed-frontend-svc:80`, `ssed-backend-svc:3000`). |
| `targetPort` | The container port traffic is forwarded to on the selected Pods. Here it is the named port `http`, which resolves to `containerPort` 80 for the frontend and 3000 for the backend. |

---

## Lab 5 – Helm

### Q. How does Helm manage releases across install, upgrade, rollback and uninstall? What happens to revision numbers on rollback?

A **chart** (`helm/ssed-makeup`) is a set of Go templates plus `values.yaml`. Helm renders the templates with the values (`image.tag`, `replicaCount`, `service.port`) and applies the resulting manifests as a named **release**. Each release revision is stored as a Secret in the release namespace (`sh.helm.release.v1.<name>.v<N>`), containing the rendered manifest, values, chart and status. That stored history is what makes upgrades and rollbacks possible.

* **install** (`helm install ssed-release ./helm/ssed-makeup --set image.tag=1.0.0`): renders and creates all resources. The release is `deployed` at **Revision 1**.
* **upgrade** (`--set image.tag=2.0.0`): renders the new manifests, computes a three-way diff (old manifest, live state, new manifest) and patches only what changed. The frontend Deployment rolls out the 2.0.0 Pods (the green v2.0.0 badge in the UI). Revision 1 becomes `superseded`, and **Revision 2** is `deployed`. With `--atomic`, a failed upgrade rolls back automatically.
* **rollback** (`helm rollback ssed-release 1`): takes the manifest and values stored in Revision 1 and re-applies them as a new deployment. The live image returns to `ssed-frontend:1.0.0`.
* **uninstall** (`helm uninstall ssed-release`): deletes every resource the release created (Deployments, Services, Secrets, ConfigMaps) and the release history. After it, `kubectl get deploy,svc -n ssed-helm` showed nothing left behind.

**Revision numbering on rollback:** revision numbers only ever increase. A rollback never rewinds or overwrites Revision 1. It creates a new **Revision 3** with the description `Rollback to 1`, a copy of Revision 1's configuration. Revisions 1 and 2 stay in the history as `superseded`, which keeps an audit trail and allows rolling "forward" again (`helm rollback ssed-release 2`). See `docs/evidence/lab5-helm-lifecycle.log`:

```
REVISION  STATUS      DESCRIPTION
1         superseded  Install complete
2         superseded  Upgrade complete
3         deployed    Rollback to 1
```

---

## Lab 6 – Prometheus & Grafana

### Q1. Differentiate between Prometheus and Grafana.

| | **Prometheus** | **Grafana** |
|---|---|---|
| Primary responsibility | **Collecting, storing and evaluating metrics.** It pull-scrapes `/metrics` endpoints on a schedule (`backend:3000`, `node-exporter:9100`, `cadvisor:8080`, itself), stores the samples in its time-series database, answers PromQL queries, and **evaluates alerting rules** (`alerts.yml`), sending firing alerts on to Alertmanager. | **Visualising and exploring data.** It queries data sources (Prometheus here, provisioned with uid `prometheus`) and shows the results as dashboards, panels and variables. It can also send alert notifications, but it stores no metrics itself. |
| Data | Owns the data (TSDB with retention) | Holds no metric data; it queries the data source on every refresh |
| Interface | Basic expression browser, `/targets`, `/alerts`, HTTP API | Dashboards for people: graphs, stats, thresholds, sharing, users and roles |
| Port here | `localhost:9090` | `localhost:3000` (admin/admin) |

In short, Prometheus is the **back end** that measures and stores data and evaluates rules. Grafana is the **front end** that shows it.

### Q2. How do metrics, alerts and dashboards work together to detect, notify and diagnose slow responses and intermittent failures?

1. **Metrics (signal).** The API instruments every request: `http_requests_total{method,route,status}` (a counter) and `http_request_duration_seconds_bucket/_sum/_count` (a histogram). Node-exporter and cAdvisor add host and container CPU and memory. Prometheus scrapes these every 10s, building a continuous history of throughput, latency distribution and error ratio.
2. **Alerts (detection and notification).** Rules turn the metrics into symptoms with a `for:` duration, so short blips don't page anyone:
   * `TaskFlowHighLatency`: p95 from `histogram_quantile(0.95, …) > 0.5s` for 1m
   * `TaskFlowSlowAverageResponse`: average latency over 250ms
   * `TaskFlowBackendDown`: `up{job="taskflow-backend"} == 0` for 30s
   * `TaskFlowHighErrorRate`: 5xx ratio above 5% for 1m

   Alerts go *inactive → pending → firing*, and a firing alert is routed (through Alertmanager) to email, Slack or PagerDuty, so someone is told without watching a screen.
3. **Dashboards (diagnosis).** The on-call engineer opens **TaskFlow Service Overview** (7 panels: up status, throughput by route, p50/p95/p99 latency, 4xx/5xx error %, host CPU %, host memory %, container CPU), lines the panels up on the same time axis, and narrows down the cause. A latency spike together with high CPU and steady errors points to saturation. Errors and `up=0` point to a crash or outage. A single slow route points to a code path or query problem.

**Incident simulation actually performed** (`docs/evidence/lab6-*.json`):

* **Slow responses:** `node monitoring/loadgen.mjs http://127.0.0.1 100 40 login` sent 40 concurrent bcrypt logins. p95 rose to about **2.4s**, `TaskFlowHighLatency` moved to **firing** and `TaskFlowSlowAverageResponse` to pending, then firing. The latency panel showed the spike.
* **Outage:** `docker compose stop backend`. Nginx returned **502**, the `up` stat turned red, and `TaskFlowBackendDown` **fired** within about 40s. After `docker compose start backend` the alert resolved.
