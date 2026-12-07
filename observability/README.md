# LocalKart Observability Stack

Local-Kubernetes and K3s-ready Kustomize stack providing open-source observability infrastructure in the `observability` namespace:

- **OpenTelemetry Collector (`otel-collector`)**: Receives OTLP gRPC (`:4317`) and HTTP (`:4318`), derives RED metrics (`spanmetrics` with exemplars) and topology edges (`servicegraph`), forwards traces to Tempo, and exposes OpenMetrics on `:8889`.
- **Prometheus (`prometheus`)**: Scrapes `otel-collector`, `prometheus`, `tempo`, `loki`, annotated `kubernetes-pods` (`prometheus.io/scrape: "true"`), and K3s node cAdvisor metrics (`/metrics/cadvisor`). Exemplar storage and remote-write receiver are enabled.
- **Loki (`loki`)**: Single-binary log store (`:3100`) using TSDB v13 schema and structured metadata.
- **Promtail (`promtail`)**: DaemonSet tailing `/var/log/pods` for `localkart` and `observability` namespaces, parsing CRI + JSON logs and extracting `severity` as a label while keeping `trace_id` / `span_id` out of index labels.
- **Tempo (`tempo`)**: Distributed tracing backend (`:4317` OTLP gRPC, `:3200` HTTP) with `metrics_generator` (`service-graphs`, `span-metrics`) remote-writing to Prometheus.
- **Grafana (`grafana`)**: Provisioned with pre-wired correlated **Prometheus** (`uid: prometheus`), **Loki** (`uid: loki`), and **Tempo** (`uid: tempo`) datasources, anonymous auth disabled, and persistent storage (cluster default StorageClass).

## 1. Create Grafana Admin Secret (Required First)

`grafana` reads `GF_SECURITY_ADMIN_USER` and `GF_SECURITY_ADMIN_PASSWORD` from the `grafana-admin-credentials` Secret in `observability`. Create it imperatively **before** applying `observability/` (never commit credentials to Git):

**Bash (macOS / Linux / WSL2 / Git Bash):**
```bash
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic grafana-admin-credentials -n observability \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$(openssl rand -base64 18)"
```

**Windows PowerShell:**
```powershell
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
$pw = [Convert]::ToBase64String((1..18 | ForEach-Object { Get-Random -Maximum 256 }))
kubectl create secret generic grafana-admin-credentials -n observability --from-literal=admin-user=admin --from-literal=admin-password="$pw"
```

## 2. Deploy

```bash
kubectl apply -k observability/
```

## 3. Storage & Retention Bounds

- **Grafana Persistence**: `PersistentVolumeClaim/grafana-storage` (`2Gi`, `ReadWriteOnce`) omits `storageClassName` so it automatically uses the cluster's default StorageClass (`hostpath` on Docker Desktop, `standard` on kind/Minikube, `local-path` on K3s/OrbStack) and mounts `/var/lib/grafana` using a `Recreate` deployment strategy so dashboards, user state, and plugin data persist across pod restarts.
- **24h Retention & Resource Bounds** (backed by `emptyDir` for low-overhead single-node operation):
  - **Prometheus**: `--storage.tsdb.retention.time=24h` and `--storage.tsdb.retention.size=4GB` TSDB cap (`512Mi` memory limit).
  - **Tempo**: `compactor.compaction.block_retention: 24h` (`768Mi` memory limit).
  - **Loki**: `limits_config.retention_period: 24h` with compactor retention enabled (`384Mi` memory limit).

## 4. Verify Pods

```bash
kubectl get pods -n observability
kubectl rollout status deployment/otel-collector deployment/prometheus deployment/loki deployment/tempo deployment/grafana -n observability
kubectl rollout status daemonset/promtail -n observability
```

## 5. Access Grafana & Retrieve Password

For a local cluster (**Docker Desktop**, **OrbStack**, **kind**, **Minikube**, or **K3s**), port-forward Grafana directly and open `http://localhost:3000`:

```bash
kubectl port-forward -n observability svc/grafana 3000:3000
```

Retrieve the generated `admin` password from the cluster:

- **Bash:**
  ```bash
  kubectl -n observability get secret grafana-admin-credentials -o jsonpath='{.data.admin-password}' | base64 -d; echo
  ```
- **PowerShell:**
  ```powershell
  [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n observability get secret grafana-admin-credentials -o jsonpath='{.data.admin-password}')))
  ```

*(Optional for remote K3s clusters)* Keep Grafana NodePort `30300` **private** and tunnel over SSH:

```bash
ssh -i <key.pem> -L 3000:localhost:3000 ubuntu@<HOST_IP> "kubectl port-forward -n observability svc/grafana 3000:3000"
```

## 6. OTLP Ingest Endpoints (Cluster-Internal)

- gRPC: `otel-collector.observability.svc.cluster.local:4317`
- HTTP: `http://otel-collector.observability.svc.cluster.local:4318`

## 7. Query Note: Avoid Service-Graph Double Counting

Both `otel-collector` (`servicegraph` connector scraped on `:8889`) and `tempo` (`metrics_generator` remote-writing with external label `source="tempo"`) emit `traces_service_graph_*` metrics to Prometheus. Always filter PromQL queries with `source="tempo"` when querying service-graph metrics so request counts and latencies are not double-counted:

```promql
sum by (client, server) (rate(traces_service_graph_request_total{source="tempo"}[5m]))
```

## 8. Verify Correlation in Grafana Explore

1. **Metrics → Traces (Prometheus Exemplars)**: Query a span-derived histogram (e.g. `traces_spanmetrics_latency_bucket`) with **Exemplars** enabled in Explore and click an exemplar diamond to jump directly to the trace in **Tempo**.
2. **Traces → Logs (Tempo → Loki)**: Open any trace in **Tempo** and click **Logs for this span** to run `{namespace="localkart"} |= "<traceId>"` against **Loki**.
3. **Logs → Traces (Loki Derived Fields)**: Query `{namespace="localkart"}` in **Loki** on JSON logs containing `"trace_id":"..."` or `trace_id=...` and click the **TraceID** link to open the trace in **Tempo**.
