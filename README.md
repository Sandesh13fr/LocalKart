# LocalKart — Observability Hackathon 2026

**Starter Template:** Pruned, multi-arch (`linux/amd64` + `linux/arm64`), pre-instrumented e-commerce microservices stack with **Argo CD GitOps** and the **Grafana LGTM** stack (**L**oki, **G**rafana, **T**empo, **P**rometheus + **OTel Collector**).

---

## 1. Architecture Overview

LocalKart runs **9 microservices + Redis** in the `localkart` namespace:

| Service | Language | Port | Role |
| :--- | :--- | :---: | :--- |
| `frontend` | Go | `8080` | Web UI & HTTP gateway (port-forward `http://localhost:8080`, or NodePort `:30080`) |
| `checkoutservice` | Go | `5050` | Order orchestration (`cart` → `productcatalog` → `currency` → `payment` → `shipping`) |
| `cartservice` + `redis-cart` | C# (.NET 10) / Redis | `7070` / `6379` | Shopping cart API backed by in-cluster Redis |
| `productcatalogservice` | Go | `3550` | Product catalog & search |
| `currencyservice` | Node.js | `7000` | Multi-currency conversion |
| `paymentservice` | Node.js | `50051` | Mock card validation & charging |
| `shippingservice` | Go | `50051` | Shipping quote & tracking ID generation |
| `adservice` | Java | `9555` | Contextual ads |
| `loadgenerator` | Python (Locust) | — | Synthetic traffic (`browse` → `add to cart` → `checkout`) |

Telemetry flows to `otel-collector.observability.svc.cluster.local:4317` (OTLP gRPC) and pod JSON logs (`trace_id` / `span_id`), wired into **Prometheus**, **Loki**, **Tempo**, and **Grafana** in the `observability` namespace (24h retention, cluster-default `2Gi` PVC for Grafana).

---

## 2. Prerequisites

- **Local Kubernetes (Participants):** `kubectl`, `git`, and a local Kubernetes runtime (**Docker Desktop Kubernetes**, **OrbStack**, **kind**, **Minikube**, or **K3s**; ~6–8 GB free RAM). No cloud account required.

---

## 3. 5-Minute Local Quickstart

```bash
git clone https://github.com/Sandesh13fr/LocalKart.git
cd LocalKart

# 1. Create Grafana admin secret imperatively BEFORE applying observability/ (macOS / Linux / WSL2 / Git Bash)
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

**Windows PowerShell** alternative for Step 1 (no `openssl` or `bash` needed):
```powershell
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
$pw = [Convert]::ToBase64String((1..18 | ForEach-Object { Get-Random -Maximum 256 }))
kubectl create secret generic grafana-admin-credentials -n observability --from-literal=admin-user=admin --from-literal=admin-password="$pw"
```

Local port-forwards:
- **LocalKart Storefront:** `kubectl port-forward -n localkart svc/frontend 8080:80` → `http://localhost:8080`
- **Grafana:** `kubectl port-forward -n observability svc/grafana 3000:3000` → `http://localhost:3000`

See [`observability/README.md`](observability/README.md) for storage bounds, LGTM correlation queries, and PromQL `source="tempo"` filtering notes.

---

## 4. Quick Troubleshooting

- **Retrieve Grafana password (`admin`):**
  - **Bash:**
    ```bash
    kubectl -n observability get secret grafana-admin-credentials -o jsonpath='{.data.admin-password}' | base64 -d; echo
    ```
  - **PowerShell:**
    ```powershell
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n observability get secret grafana-admin-credentials -o jsonpath='{.data.admin-password}')))
    ```
- **Verify Grafana PVC bound:** `kubectl get pvc -n observability` (`grafana-storage` should show `Bound` using your cluster's default StorageClass).
- **Check Tempo / Promtail:**
  - `kubectl get pods -n observability` and `kubectl logs -n observability deploy/tempo --tail=30`
  - `kubectl logs -n observability ds/promtail --tail=30` (verify logs push to `loki`)
- **Check synthetic traffic:** `kubectl logs -n localkart -l app=loadgenerator --tail=20`

---

## 5. Optional: Organizer / Reference K3s + Argo CD Setup

*Not needed by hackathon participants.* For reference K3s clusters with GitOps, run the idempotent [`scripts/bootstrap-k3s-ec2.sh`](scripts/bootstrap-k3s-ec2.sh) script (installs K3s + Argo CD and applies [`argocd/application.yaml`](argocd/application.yaml) + [`argocd/observability-application.yaml`](argocd/observability-application.yaml)), and access Grafana/Argo CD privately over SSH tunnels (keep Grafana NodePort `30300` private):

- **CI/CD:** Pushes to `main` trigger [`.github/workflows/build-and-sync.yaml`](.github/workflows/build-and-sync.yaml) to publish multi-arch images to GHCR and auto-sync tags.
- **Grafana (`http://localhost:3000`):** `ssh -i <key.pem> -L 3000:localhost:3000 ubuntu@<HOST_IP> "kubectl port-forward -n observability svc/grafana 3000:3000"`
- **Argo CD (`https://localhost:8443`):** `ssh -i <key.pem> -L 8443:localhost:8443 ubuntu@<HOST_IP> "kubectl port-forward -n argocd svc/argocd-server 8443:443"`
- **Argo CD password / sync:** `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo` and `kubectl get applications.argoproj.io -n argocd`
