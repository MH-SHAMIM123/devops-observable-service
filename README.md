# DevOps Observable Service

A hardened Node.js/TypeScript HTTP service with container health checks, Prometheus metrics, structured JSON logs, a provisioned Grafana observability stack, kind-tested Kubernetes manifests, Terraform for AWS, and CI/CD automation.

## Project Overview & Quick Verification Summary

| Component | What it provides | Verification and status |
| --- | --- | --- |
| Express application | `/`, `/health`, `/metrics`, request metrics and structured logs | `npm run lint`, 12 unit tests with coverage, and `npm run build` passed locally. Docker image health endpoint was smoke-tested. |
| Docker Compose app | Hardened application container on port 8080 | Compose configuration and app health were verified locally. |
| Observability stack | Prometheus, Grafana, Loki, Alloy, Node Exporter, and cAdvisor | Full 6-service stack was started locally with the app; all three Prometheus scrape targets reported `UP`, Loki readiness returned `200`, Grafana APIs returned `200`, and all three provisioned dashboards were present. |
| GitHub Actions CI | PR lint, tests/coverage, Dockerfile and shell lint, Trivy critical-CVE gate | Workflow YAML passed `actionlint`; the corresponding app lint, test, build, Hadolint, ShellCheck, and local Trivy checks passed. CI workflow is configured for pull requests and manual runs. |
| GHCR / ECR CD | Multi-architecture publishing and optional keyless ECR/SSM deployment | Workflow YAML and actionlint passed. The workflow defines GHCR multi-arch publication and optional ECR/SSM deployment; **a remote GitHub Actions run and registry manifest were not verified in this local checkout**. AWS deployment is disabled unless configured. |
| kind Kubernetes | Two replicas, readiness/liveness, HPA, rolling update and rollback | Ran on a local `kind-devops-task` cluster: two replicas Ready, `/` and `/health` tested via port-forward, update `1.0.0` → `1.1.0` and rollback to `1.0.0` completed. Metrics Server supplied HPA metrics. See [rollout evidence](docs/k8s-rollout-proof.md). |
| `system_health.sh` | Linux CPU, memory, disk, load and process health with log rotation | ShellCheck passed; exercised in an Alpine Linux container. Cron and systemd service/timer definitions are included. |
| Terraform AWS | ECR, EC2, scoped IAM, SSM, security group and CloudWatch Logs | `terraform fmt`, `terraform init -backend=false`, `terraform validate`, and rendered user-data ShellCheck passed. **No live `terraform apply` was run**: AWS account phone verification is pending. |

### Architecture Diagram

```mermaid
flowchart LR
    Dev["Developer"] --> Commit["Code Commit & Pull Request"]
    Commit --> CI["CI: lint, tests + coverage, hadolint, shellcheck, Trivy CRITICAL"]
    CI -->|PR checks pass| Main["Merge to main"]
    Main --> CD["CD: Multi-arch Build (amd64 & arm64)"]
    CD --> GHCR["GHCR (SHA & Semver)"]
    CD --> ECR["Amazon ECR (OIDC)"]
    ECR --> SSM["EC2 Deploy via AWS SSM"]
    SSM --> Smoke{"Smoke Test: /health"}
    Smoke -->|Pass| Live["EC2 Container Running"]
    Smoke -->|Fail| Rollback["Auto-Rollback Previous Tag"]

    Main --> Kind["kind / EKS Kubernetes"]
    Kind --> K8s["2 Replicas, Probes, HPA, SecurityContext"]
    K8s --> K8sSvc["ClusterIP Service & Ingress"]

    subgraph Observability
        App["App Metrics & JSON Logs"] -->|Scrape 5s| Prom["Prometheus"]
        App -->|JSON stdout| Alloy["Grafana Alloy"]
        NodeExp["Node Exporter"] -->|Host| Prom
        cAdvisor["cAdvisor 0.56.2"] -->|Containers| Prom
        Alloy -->|Low-cardinality labels| Loki["Loki (7d)"]
        Prom --> Grafana["Grafana Dashboards & Alerts"]
        Loki --> Grafana
    end
```

## Prerequisites & Step-by-Step Local Setup

Prerequisites: Docker with the Compose plugin, Node.js 22+ and npm for local development. Use a shell appropriate to your operating system; the commands below use Bash.

### Run the application only

```bash
docker compose up -d
docker compose ps
curl http://localhost:8080/health
curl http://localhost:8080/
```

The root endpoint returns the service name/status/version; `/health` returns the health state, uptime, version and environment. See the [app Compose file](docker-compose.yml).

### Start the complete observability stack

Grafana requires credentials from environment interpolation. Create an ignored local `.env` file and replace the example password with a strong, unique local value:

```bash
cp .env.example .env
# Edit .env: set GRAFANA_ADMIN_USER and a unique GRAFANA_ADMIN_PASSWORD.
```

Start the app and six monitoring components together:

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.monitoring.yml \
  up -d
docker compose -f docker-compose.yml -f docker-compose.monitoring.yml ps
```

Only Grafana publishes a monitoring host port. Open [http://localhost:3000](http://localhost:3000) and sign in with the local `.env` credentials. Provisioning is automatic; open:

- [Application dashboard](http://localhost:3000/d/application/application): request rate, error rate, p50/p95/p99 latency, app health, and Loki logs.
- [Host dashboard](http://localhost:3000/d/host/host): host CPU, memory, disk and network I/O.
- [Containers dashboard](http://localhost:3000/d/containers/containers): container CPU, working-set memory, and memory-limit utilization.

Prometheus and Loki are not published to host ports. Their data and Grafana state use named Docker volumes. Compose and dashboard details are in [docker-compose.monitoring.yml](docker-compose.monitoring.yml) and [`monitoring/grafana/`](monitoring/grafana/).

### Final Docker image size

For the locally built `devops-observable-service:ci` image:

| Measurement | Observed value | How measured |
| --- | ---: | --- |
| Compressed image content | **66,827,921 bytes (about 63.75 MiB)** | `docker image inspect devops-observable-service:ci --format '{{.Size}}'` |
| Unpacked/local virtual image size | **273 MB** | `docker images devops-observable-service:ci` |
| Gzip-compressed Docker save archive | **66,540,425 bytes (about 63.45 MiB)** | `docker save` archive compressed with gzip; archive size is a separate export-artifact measurement. |

Docker's compressed content, unpacked image-list size, and compressed save archive are different measurements. Registry transfer size can vary with platform, layer reuse, and registry compression.

## Running Tests, Health Script, Terraform & Kubernetes

### Tests and coverage

```bash
npm ci
npm run lint
npm run test:coverage
npm run build
```

### Linux health script

See [`scripts/system_health.sh`](scripts/system_health.sh). It accepts:

```bash
scripts/system_health.sh --help
scripts/system_health.sh --json
scripts/system_health.sh --cpu 80 --mem 85 --disk 80 --critical-offset 10 \
  --log-file ./health_log.txt --max-log-kb 1024 --json
```

`--cpu`, `--mem`, and `--disk` set warning thresholds (0–100); `--critical-offset` sets the additional critical threshold; `--log-file` sets the output file; `--max-log-kb` sets the rotation size; `--json` emits JSON. Exit statuses: `0` healthy, `1` warning, `2` critical. Logs rotate with three backups.

The included [cron example](scripts/deploy/system-health.cron) runs every five minutes. The [systemd oneshot service](scripts/deploy/system-health.service) is activated by the [systemd timer](scripts/deploy/system-health.timer), also every five minutes. Install instructions are in comments at the top of each file; for systemd, install the script to `/usr/local/bin/system_health.sh`, install the unit and timer under `/etc/systemd/system/`, run `sudo systemctl daemon-reload`, then `sudo systemctl enable --now system-health.timer`.

### Terraform on AWS

Terraform configuration is under [`terraform/`](terraform/). Formatting and static validation, which do not provision resources, can be run as follows:

```bash
terraform fmt -check -recursive terraform/
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform validate
shellcheck -s bash terraform/templates/user_data.sh.tftpl
```

For remote state, first create a unique S3 bucket using [`terraform/bootstrap/README.md`](terraform/bootstrap/README.md). Copy [`backend.hcl.example`](terraform/backend.hcl.example) to a local `backend.hcl`, substitute your bucket and region, then initialize the S3 backend with encryption and native lockfiles:

```bash
cp terraform/backend.hcl.example terraform/backend.hcl
# Edit terraform/backend.hcl with your unique bucket name and region.
terraform -chdir=terraform init -backend-config=backend.hcl
```

Example staging and production plans/applies:

```bash
terraform -chdir=terraform plan \
  -var-file=environments/staging.tfvars -out=staging.tfplan
terraform -chdir=terraform apply staging.tfplan

terraform -chdir=terraform plan \
  -var-file=environments/production.tfvars -out=production.tfplan
terraform -chdir=terraform apply production.tfplan
```

To destroy staging (use the corresponding production file only when intentionally retiring production):

```bash
terraform -chdir=terraform plan -destroy \
  -var-file=environments/staging.tfvars -out=staging-destroy.tfplan
terraform -chdir=terraform apply staging-destroy.tfplan
```

**AWS deployment status:** formatting, provider initialization without backend, validation, and rendered `user_data.sh.tftpl` ShellCheck passed. AWS account phone verification is pending, so live AWS planning/apply and provisioned-output values were not performed or fabricated.

### Kubernetes on kind

The manifests in [`k8s/`](k8s/) define namespace `devops-task`, a two-replica Deployment with `maxUnavailable: 0`, a ClusterIP Service, an Ingress manifest, and an autoscaling/v2 HPA (2–5 replicas, target CPU 70%). A local cluster deployment was tested with both images loaded into kind. The test also installed Metrics Server (including kind-compatible kubelet TLS settings) so `kubectl top` and HPA CPU targets were available.

Representative commands and actual terminal output from [`docs/k8s-rollout-proof.md`](docs/k8s-rollout-proof.md):

```text
> kubectl set image deployment/devops-observable-service app=devops-observable-service:1.1.0 -n devops-task
deployment.apps/devops-observable-service image updated

> kubectl rollout status deployment/devops-observable-service -n devops-task --timeout=180s
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
deployment "devops-observable-service" successfully rolled out

> kubectl get deployment devops-observable-service -n devops-task -o wide
NAME                        READY   UP-TO-DATE   AVAILABLE   AGE     CONTAINERS   IMAGES                            SELECTOR
devops-observable-service   2/2     2            2           3m49s   app          devops-observable-service:1.1.0   app=devops-observable-service

> kubectl port-forward -n devops-task service/devops-observable-service 18080:80
GET / -> {"message":"Hello from DevOps Task!","status":"running","version":"1.1.0"}
GET /health -> {"status":"healthy","uptime":27.512,"version":"1.1.0","env":"kubernetes"}

> kubectl rollout undo deployment/devops-observable-service -n devops-task
Warning: resource deployments/devops-observable-service was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation, which may cause unexpected behavior on future 'kubectl apply' operations. Consider using 'kubectl apply' with your previous configuration file instead.
deployment.apps/devops-observable-service rolled back

> kubectl rollout status deployment/devops-observable-service -n devops-task --timeout=180s
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "devops-observable-service" rollout to finish: 1 old replicas are pending termination...
deployment "devops-observable-service" successfully rolled out

> kubectl get deployment devops-observable-service -n devops-task -o wide
NAME                        READY   UP-TO-DATE   AVAILABLE   AGE     CONTAINERS   IMAGES                            SELECTOR
devops-observable-service   2/2     2            2           4m50s   app          devops-observable-service:1.0.0   app=devops-observable-service

> kubectl port-forward -n devops-task service/devops-observable-service 18080:80
GET / -> {"message":"Hello from DevOps Task!","status":"running","version":"1.0.0"}
GET /health -> {"status":"healthy","uptime":33.735,"version":"1.0.0","env":"kubernetes"}
```

The [Kubernetes secret manifest](k8s/secret.example.yaml) is a placeholder template only; no plaintext production secret is committed. In the live kind test, an ephemeral test Secret was created at runtime. For production use SOPS/Sealed Secrets or an external secret provider.

The local Metrics Server test exposed CPU metrics to the HPA; the final observed sample was `cpu: 10%/70%`, with minimum 2, maximum 5, and 2 replicas. No load test was run to claim a scale-out event.

#### Production EKS differences

The current manifests are a local kind assessment deployment, not a complete EKS platform. On EKS, use AWS Load Balancer Controller or a deliberately operated NGINX Ingress Controller for ingress; External Secrets Operator with AWS Secrets Manager (or the Secrets Manager CSI driver) for secrets; Cluster Autoscaler or Karpenter for node capacity; and IRSA (or EKS Pod Identity) for per-workload AWS permissions. Add managed node groups, network policies, production storage/backup and multi-AZ capacity appropriate to the service.

## Observability, Dashboards & Alerting

Grafana dashboards are provisioned from JSON without manual UI setup:

### Application

![Application dashboard: request rate, error rate, latency, health, and logs](docs/screenshots/dashboard-application.jpeg)

### Containers

![Container dashboard: CPU and memory usage and limits](docs/screenshots/dashboard-containers.jpeg)

### Host

![Host dashboard: CPU, memory, disk, and network metrics](docs/screenshots/dashboard-host.jpeg)

### Collection and access

- **Node Exporter** reads host `/`, `/proc`, `/sys`, and `/run/udev/data` through read-only mounts so it can observe host filesystems, CPU/memory, devices, and network interfaces. It has no host port publication.
- **cAdvisor** uses read-only mounts for `/`, `/var/run`, `/sys`, `/var/lib/docker`, and `/dev/disk`, plus `privileged: true` to read container/cgroup/device metrics. This privilege is broad and should be reduced or isolated in a production monitoring design.
- **Alloy** reads `/var/run/docker.sock` mounted read-only to discover containers and collect their Docker logs. Docker socket access is still highly privileged even when the bind is marked `:ro`; restrict who can access that socket and consider a secured logging agent/API boundary.
- cAdvisor is pinned to [`ghcr.io/google/cadvisor:0.56.2`](docker-compose.monitoring.yml), upgraded for Docker Engine 29 containerd snapshotter compatibility.
- Alloy parses JSON app fields (`level`, `service`, `env`, `route`, `path`, `statusCode`, `durationMs`, `requestId`). Only `container`, `service`, and `level` are promoted to Loki labels; request IDs and paths stay in the log body to avoid high-cardinality streams.
- Prometheus retains metrics for 15 days (maximum 1 GB); Loki retains logs for 168 hours (7 days). Grafana is the only monitoring component published on a host port (`3000:3000`).

### Prometheus alerts

Rules are in [`monitoring/prometheus/alert_rules.yml`](monitoring/prometheus/alert_rules.yml):

| Alert | Condition | `for` | Severity and rationale |
| --- | --- | ---: | --- |
| `AppInstanceDown` | `up{job="app"} == 0` | 1m | Critical. Filters a brief restart/startup scrape gap while reporting a sustained app metrics outage. |
| `HighHttpErrorRate` | `rate(http_errors_total[5m]) / rate(http_requests_total[5m]) > 5%` (with a guarded denominator and nonzero traffic check) | 2m | Warning. Avoids divide-by-zero and requires a sustained, meaningful error ratio rather than a few transient failures. |
| `HostDiskUsageHigh` | Host filesystem use > 80% | 5m | Warning. Leaves capacity headroom and ignores brief filesystem pressure. |
| `ContainerMemoryNearLimit` | Working set / configured container memory limit > 85% | 3m | Warning. Signals low headroom while filtering short allocation bursts; zero/unset limits are excluded. |

### Incident walkthrough: an error spike appears on the Application dashboard

1. Compare **Request rate (RPS)** with the **HTTP error rate** gauge. Confirm that the ratio is rising under real traffic rather than reflecting an idle/near-zero denominator.
2. Check the latency quantile panel for p95/p99 changes around the same time. A latency rise before errors can point to saturation or a slow dependency; errors without a latency change may suggest validation or application-level failures.
3. Use the adjacent Loki panel’s `level` filter to select `warn` or `error`. Search the JSON body without turning request-specific values into labels:

   ```logql
   {service="devops-observable-service", level=~"warn|error"} | json
   ```

   Narrow the results using extracted fields, for example:

   ```logql
   {service="devops-observable-service", level=~"warn|error"} | json | requestId="REQUEST_ID"
   {service="devops-observable-service", level=~"warn|error"} | json | path="/the/affected/path"
   ```

   Inspect `statusCode`, `route`, `durationMs`, and `requestId`; use the ID to trace matching request records in the same time window.
4. Open **Containers** and compare per-container CPU with working-set memory and memory-limit percentage. Look for throttling/saturation, a container nearing its limit, or restarts/OOM symptoms.
5. Open **Host** for CPU, memory, disk, and network I/O. Correlate resource pressure with the first error/latency increase before attributing the incident to code or a dependency.
6. After mitigation, verify that request rate/latency/error rate recover and that the related warning/error logs stop recurring.

## Design Decisions & Trade-offs

- **Alpine vs. Distroless:** Runtime uses the exact `node:22.24.0-alpine3.25` tag and removes the unused runtime `npm`/`npx` installation and package lockfile after production dependencies are installed. The image retains Node's built-in `fetch` for the Docker `HEALTHCHECK`. Alpine is compact and practical for this assessment; Distroless would reduce shell/package-manager surface further but makes debugging and operational inspection less convenient.
- **EC2 vs. ECS Fargate/EKS:** EC2 is the Terraform assessment target and keeps a small single-instance footprint with keyless SSM administration. ECS Fargate would reduce host operations for a production container service; EKS is appropriate when Kubernetes platform capabilities justify its operational and cost overhead. This single EC2 assessment deployment is not HA.
- **Image tags:** CD uses short-SHA and semver-plus-SHA tags, not only `latest`. ECR tags are immutable; unique commit tags support reproducibility and rollback.
- **Secrets:** Local Compose credentials belong in ignored `.env`; AWS uses GitHub OIDC short-lived role credentials and EC2 instance profiles, not static keys. Kubernetes has an example-only Secret template; production should use an external secret manager/operator.
- **Log cardinality:** Loki promotes only `container`, `service`, and `level`; `requestId`, `path`, and URLs stay in JSON for `| json` queries. Prometheus uses normalized `route` labels and labels unmatched 404 paths as `unmatched`, rather than the raw path.
- **App runtime:** Non-root user, read-only root filesystem in Compose/Kubernetes, dropped Linux capabilities, `/tmp` tmpfs/emptyDir, resource limits, and health probes reduce unnecessary runtime privileges.

## Deployment & Rollback Strategy

1. Pull requests run lint, tests/coverage, build, Hadolint, ShellCheck, and a Trivy scan that fails on any `CRITICAL` vulnerability.
2. A push to `main` builds multi-architecture images and publishes immutable/traceable tags to GHCR. When `AWS_DEPLOY_ENABLED=true` and OIDC variables/secrets are configured, it also publishes commit tags to ECR.
3. The optional AWS job sends an SSM command to the configured EC2 instance, records the currently running image, pulls and starts the new image with the CloudWatch `awslogs` driver, and retries `/health` up to ten times.
4. On failed health checks, the SSM script restores the previous image, checks it again, and returns a nonzero result so the deployment remains visibly failed even if rollback succeeds.
5. Kubernetes uses `maxUnavailable: 0` and `maxSurge: 1` for rolling updates; use `kubectl rollout undo deployment/devops-observable-service -n devops-task` to revert a bad revision.

Workflow configuration and required GitHub variables/secrets are documented in [docs/ci-cd-configuration.md](docs/ci-cd-configuration.md).

## Security Considerations

- Never commit `.env` credentials, AWS keys, or production secrets. Use GitHub OIDC, AWS IAM roles/instance profiles, and a managed Kubernetes secrets integration.
- The CI Trivy gate fails on `CRITICAL` vulnerabilities. A scan found critical OpenSSL CVEs in the previous Node Alpine base, so the image was moved to `node:22.24.0-alpine3.25`; the final local image scan reported zero critical findings. Unused npm tooling and lockfile were removed from runtime after scanning also identified a bundled npm dependency advisory.
- Terraform scopes EC2 ECR pulls and CloudWatch writes to the app repository/log group and attaches `AmazonSSMManagedInstanceCore`. GitHub's optional OIDC role is restricted to a configured repository/ref. No long-lived AWS access key is required.
- There is no SSH ingress rule (port 22); use AWS Systems Manager Session Manager. Restrict HTTP TCP/8080 ingress CIDRs in Terraform when the endpoint should not be public.
- Only Grafana publishes a monitoring host port (`3000`). Grafana credentials must be provided via environment interpolation; use strong local values and a managed secret solution outside local development.
- The application runs non-root with `readOnlyRootFilesystem`, `no-new-privileges`, and dropped capabilities. Kubernetes applies pod/container security contexts and mounts writable `/tmp` separately.
- Alloy's read-only Docker socket mount and cAdvisor's privileged mode are sensitive host-level access. Keep the stack on a trusted network and review these trade-offs before production deployment.

## Rough Monthly AWS Cost Estimate

Illustrative **us-east-1** estimates for 730 hours/month; prices vary by region, account age/Free Tier eligibility, traffic, log volume, and current AWS pricing. These are estimates, not a quote.

| Item | Small staging/dev | Small production |
| --- | ---: | ---: |
| Compute | 1 × `t3.micro`: about $7.50–$8.00 before eligible credits | 1 × `t3.small`: about $15–$16; use multiple AZs/instances for availability, which increases cost |
| EBS gp3 | 20 GB: about $1.60 | 30 GB: about $2.40 |
| ECR storage/scanning | Usually cents to a few dollars for a small retained image set | A few dollars depending on retained image count and scans |
| CloudWatch Logs | Low-volume, 14-day retention: roughly $0.50–$3 | 30-day retention: roughly $2–$10 depending on ingestion |
| S3 Terraform state | Usually pennies for state, requests, and versioning | Usually pennies; versioning can increase storage gradually |
| Load balancer | Not included in assessment | ALB base + LCUs: roughly $18–$30+ depending on hours/traffic |
| NAT / backups | Not included | NAT Gateway can add roughly $32+/month plus data processing per AZ; snapshots/data transfer add more |
| **Planning range** | **About $12–$18/month after applicable Free Tier/credits** | **About $45–$70/month** for a small single-AZ baseline with ALB; HA, NAT, backups, or higher traffic can exceed this |

The Terraform example itself creates one EC2 instance and no load balancer or NAT Gateway. Free Tier eligibility and pricing programs change; verify the AWS pricing calculator before provisioning. Avoid NAT gateways for low-cost experiments unless private subnet egress requires one.

## What I Would Improve With More Time

- Add Alertmanager delivery to Slack/Discord with routing, deduplication, and runbooks.
- Add OpenTelemetry instrumentation and Tempo tracing to connect request latency with downstream spans.
- Package Kubernetes resources as a Helm chart with staging/production values and upgrade tests.
- Run k6 load tests against a real multi-node cluster to demonstrate HPA scale-out and recovery under load.
- Sign and verify published images with Cosign, and attach provenance/SBOM attestations to each immutable image.

## AI Tools Usage Note

AI coding agents (including Copilot and, where used in the broader project workflow, Antigravity) helped scaffold files and iterate on configuration. Architecture and security trade-offs were directed and reviewed by the project author. Important validation included live local Compose/Grafana and kind checks, debugging cAdvisor `0.56.2` compatibility with Docker Engine 29's containerd snapshotter, running the Trivy `v0.36.0` gate and remediating base-image CVEs, and checking Kubernetes rollouts and HPA metrics. Terraform AWS resources were not applied because account phone verification is pending.
