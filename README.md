# LocalKart — Observability Hackathon 2026

**Starter Template:** Pruned, multi-arch (`linux/amd64` + `linux/arm64`), pre-instrumented e-commerce microservices stack with **Argo CD GitOps** and the **Grafana LGTM** stack (**L**oki, **G**rafana, **T**empo, **P**rometheus + **OTel Collector**).

---

## 1. Architecture Overview

LocalKart runs **9 microservices + Redis** in the `localkart` namespace:

| Service | Language | Port | Role |
| :--- | :--- | :---: | :--- |
| `frontend` | Go | `8080` | Web UI & HTTP gateway (Traefik Ingress `:80` & NodePort `:30080`) |
| `checkoutservice` | Go | `5050` | Order orchestration (`cart` → `productcatalog` → `currency` → `payment` → `shipping`) |
| `cartservice` + `redis-cart` | C# (.NET 10) / Redis | `7070` / `6379` | Shopping cart API backed by in-cluster Redis |
| `productcatalogservice` | Go | `3550` | Product catalog & search |
| `currencyservice` | Node.js | `7000` | Multi-currency conversion |
| `paymentservice` | Node.js | `50051` | Mock card validation & charging |
| `shippingservice` | Go | `50051` | Shipping quote & tracking ID generation |
| `adservice` | Java | `9555` | Contextual ads |
| `loadgenerator` | Python (Locust) | — | Synthetic traffic (`browse` → `add to cart` → `checkout`) |

Telemetry flows to `otel-collector.observability.svc.cluster.local:4317` (OTLP gRPC) and pod JSON logs (`trace_id` / `span_id`), wired into **Prometheus**, **Loki**, **Tempo**, and **Grafana** in the `observability` namespace (24h retention, `local-path` `2Gi` PVC for Grafana).

---

## 2. Prerequisites

- **Local:** `kubectl`, `git`, `openssl`, and a local Kubernetes runtime (**OrbStack**, **K3s**, **Docker Desktop**, or **kind**; ~6–8 GB free RAM).
- **AWS EC2 (Recommended):** Ubuntu 24.04 LTS (`m7i-flex.large`, `t3.large`, or `t4g.large`), **40 GiB `gp3`** root volume, Security Group inbound `22` (your IP), `80`, `30080` (keep Grafana NodePort `30300` private).

---

## 3. 5-Minute Local Quickstart

```bash
git clone https://github.com/Sandesh13fr/LocalKart.git
cd LocalKart

# 1. Create Grafana admin secret imperatively BEFORE applying observability/
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic grafana-admin-credentials -n observability \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$(openssl rand -base64 18)"

# 2. Deploy the Grafana LGTM + OTel Collector stack
kubectl apply -k observability/

# 3. Deploy LocalKart microservices
kubectl create namespace localkart --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n localkart -k kustomize/

# 4. Verify pods
kubectl get pods -n observability
kubectl get pods -n localkart -w
```

Local port-forwards:
- **LocalKart Storefront:** `kubectl port-forward -n localkart svc/frontend 8080:80` → `http://localhost:8080`
- **Grafana:** `kubectl port-forward -n observability svc/grafana 3000:3000` → `http://localhost:3000`

---

## 4. AWS EC2 K3s + Argo CD GitOps Setup

SSH into your Ubuntu 24.04 EC2 instance and run the idempotent bootstrap script:

```bash
git clone https://github.com/Sandesh13fr/LocalKart.git
cd LocalKart
chmod +x scripts/bootstrap-k3s-ec2.sh
./scripts/bootstrap-k3s-ec2.sh
```

`scripts/bootstrap-k3s-ec2.sh` installs **K3s**, configures `~/.kube/config`, installs **Argo CD**, imperatively creates `grafana-admin-credentials` in `observability` (if missing), and applies both [`argocd/application.yaml`](argocd/application.yaml) (`localkart`) and [`argocd/observability-application.yaml`](argocd/observability-application.yaml) (`observability`), then prints Argo CD sync status.

- **LocalKart Storefront:** `http://<EC2_IP>/` (Traefik Ingress) or `http://<EC2_IP>:30080`
- **CI/CD:** Pushes to `main` trigger [`.github/workflows/build-and-sync.yaml`](.github/workflows/build-and-sync.yaml) to publish multi-arch images to GHCR and auto-sync via Argo CD.

---

## 5. Private SSH Tunnel Access (Grafana & Argo CD)

Keep Grafana NodePort `30300` **private** in your AWS Security Group. Access Grafana and Argo CD over SSH tunnels from your laptop:

- **Grafana UI (`http://localhost:3000`):**
  ```bash
  ssh -i <key.pem> -L 3000:localhost:3000 ubuntu@<EC2_IP> "kubectl port-forward -n observability svc/grafana 3000:3000"
  ```
- **Argo CD UI (`https://localhost:8443`):**
  ```bash
  ssh -i <key.pem> -L 8443:localhost:8443 ubuntu@<EC2_IP> "kubectl port-forward -n argocd svc/argocd-server 8443:443"
  ```

See [`observability/README.md`](observability/README.md) for storage bounds, LGTM correlation queries, and PromQL `source="tempo"` filtering notes.

---

## 6. Quick Troubleshooting

- **Retrieve Grafana password (`admin`):**
  ```bash
  kubectl -n observability get secret grafana-admin-credentials -o jsonpath='{.data.admin-password}' | base64 -d; echo
  ```
- **Retrieve Argo CD password (`admin`):**
  ```bash
  kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
  ```
- **Check Argo CD sync & health:** `kubectl get applications.argoproj.io -n argocd`
- **Check Tempo / Promtail:**
  - `kubectl get pods -n observability` and `kubectl logs -n observability deploy/tempo --tail=30`
  - `kubectl logs -n observability ds/promtail --tail=30` (verify logs push to `loki`)
- **Check synthetic traffic:** `kubectl logs -n localkart -l app=loadgenerator --tail=20`
