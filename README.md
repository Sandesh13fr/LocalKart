# LocalKart (`local-cart`) — Observability Hackathon 2026

**Event:** Grafana & Friends Mumbai — Observability Hackathon 2026  
**Starter Template:** Pruned, multi-arch (`linux/amd64` + `linux/arm64`), pre-instrumented microservices e-commerce stack with **GitOps (Argo CD)** and the **Grafana LGTM** stack (**L**oki, **G**rafana, **T**empo, **P**rometheus + **OTel Collector**).

---

## 1. Architecture Overview

LocalKart runs **9 retained microservices + Redis** in the `localkart` namespace (GCP-only `emailservice`, `recommendationservice`, `shoppingassistantservice`, and `terraform/` have been removed):

| Service | Language | Port | Role |
| :--- | :--- | :---: | :--- |
| `frontend` | Go | `8080` | Web UI & HTTP gateway (exposed via Traefik Ingress `:80` & NodePort `:30080`) |
| `checkoutservice` | Go | `5050` | Order orchestration (`cart` → `productcatalog` → `currency` → `payment` → `shipping`) |
| `cartservice` + `redis-cart` | C# (.NET 10) / Redis | `7070` / `6379` | Shopping cart API backed by in-cluster Redis |
| `productcatalogservice` | Go | `3550` | Product catalog & search |
| `currencyservice` | Node.js | `7000` | Multi-currency conversion |
| `paymentservice` | Node.js | `50051` | Mock card validation & charging |
| `shippingservice` | Go | `50051` | Shipping quote & tracking ID generation |
| `adservice` | Java | `9555` | Contextual text ads |
| `loadgenerator` | Python (Locust) | — | Continuous synthetic user traffic (`browse` → `add to cart` → `checkout`) |

Telemetry flows automatically to `otel-collector.observability.svc.cluster.local:4317` (OTLP gRPC) and pod stdout JSON logs (`trace_id` / `span_id`), wired into **Prometheus**, **Loki**, **Tempo**, and **Grafana** in the `observability` namespace.

---

## 2. Prerequisites

- **Local:** `kubectl`, `git`, and a local Kubernetes runtime (**OrbStack** on macOS, **Docker Desktop Kubernetes**, **kind**, or **K3s** on Linux; ~6–8 GB free RAM).
- **Cloud (Recommended):** Ubuntu 24.04 LTS VM — **AWS EC2** (`ap-south-1`, `t3.large` x86_64 or `t4g.large` ARM64, 30–40 GB `gp3`, Security Group inbound `22`, `80`, `443`, `30000-32767`) or **Oracle Cloud Always Free** (24 GB ARM64 Ampere A1).

---

## 3. 5-Minute Local Quickstart

```bash
# 1. Clone your fork
git clone https://github.com/Sandesh13fr/LocalKart.git
cd LocalKart

# 2. Deploy the Grafana LGTM + OTel Collector stack
kubectl apply -k observability/

# 3. Deploy LocalKart microservices
kubectl create namespace localkart
kubectl apply -n localkart -k kustomize/

# 4. Wait for pods to become Ready
kubectl get pods -n observability
kubectl get pods -n localkart -w
```

Port-forward locally if not using NodePorts/Ingress:
- **LocalKart UI:** `kubectl port-forward -n localkart svc/frontend 8080:80` → `http://localhost:8080`
- **Grafana:** `kubectl port-forward -n observability svc/grafana 3000:3000` → `http://localhost:3000` (`admin` / `admin`)

---

## 4. Cloud GitOps Deployment (AWS EC2 / ARM64 VM + K3s + Argo CD)

SSH into your Ubuntu 24.04 VM and run the bootstrap script:

```bash
git clone https://github.com/Sandesh13fr/LocalKart.git
cd LocalKart
chmod +x scripts/bootstrap-k3s-ec2.sh
./scripts/bootstrap-k3s-ec2.sh
```

This installs **K3s** (with Traefik Ingress), deploys the `observability/` LGTM stack, installs **Argo CD**, applies [`argocd/application.yaml`](argocd/application.yaml), and prints the initial Argo CD admin password. Any push to `main` triggers [`.github/workflows/build-and-sync.yaml`](.github/workflows/build-and-sync.yaml) to build multi-arch (`linux/amd64`, `linux/arm64`) images to GHCR (`ghcr.io/sandesh13fr/localkart/*`) and auto-sync via Argo CD.

---

## 5. Accessing Frontend, Argo CD & Grafana

| Component | Cloud VM Access | Local Port-Forward | Credentials |
| :--- | :--- | :--- | :--- |
| **LocalKart Storefront** | `http://<VM_PUBLIC_IP>/` (Traefik) or `:30080` | `kubectl port-forward -n localkart svc/frontend 8080:80` | — |
| **Grafana (LGTM)** | `http://<VM_PUBLIC_IP>:30300` | `kubectl port-forward -n observability svc/grafana 3000:3000` | `admin` / `admin` |
| **Argo CD UI** | — | `kubectl port-forward -n argocd svc/argocd-server 8443:443` | `admin` / initial secret |

In Grafana **Explore**, Prometheus (exemplars), Loki (`trace_id` derived fields), and Tempo (`tracesToLogsV2`, `serviceMap`) are pre-wired for end-to-end correlation. See [`observability/README.md`](observability/README.md) for verification queries.

---

## 6. Quick Troubleshooting

- **Argo CD password:** `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo`
- **Verify `loadgenerator` traffic:** `kubectl logs -n localkart -l app=loadgenerator --tail=20` (confirm `0` failures).
- **No traces in Tempo yet?** Ensure `observability` pods (`otel-collector`, `tempo`) are `Running` before checking; services log a warning and continue serving if the collector starts after them.
- **Image pull errors from GHCR:** Ensure GHCR packages under `ghcr.io/sandesh13fr/localkart/*` are set to Public in GitHub Package settings, or configure an `imagePullSecret`.
