# LocalKart Observability Stack

K3s-ready Kustomize stack providing open-source observability infrastructure in the `observability` namespace:

- **OpenTelemetry Collector (`otel-collector`)**: Receives OTLP gRPC (`:4317`) and HTTP (`:4318`), derives RED metrics (`spanmetrics` with exemplars) and topology edges (`servicegraph`), forwards traces to Tempo, and exposes OpenMetrics on `:8889`.
- **Prometheus (`prometheus`)**: Scrapes `otel-collector`, `prometheus`, `tempo`, `loki`, annotated `kubernetes-pods` (`prometheus.io/scrape: "true"`), and K3s node cAdvisor metrics (`/metrics/cadvisor`). Exemplar storage and remote-write receiver are enabled.
- **Loki (`loki`)**: Single-binary log store (`:3100`) using TSDB v13 schema and structured metadata.
- **Promtail (`promtail`)**: DaemonSet tailing `/var/log/pods` for `localkart` and `observability` namespaces, parsing CRI + JSON logs and extracting `severity` as a label while keeping `trace_id` / `span_id` out of index labels.
- **Tempo (`tempo`)**: Distributed tracing backend (`:4317` OTLP gRPC, `:3200` HTTP) with `metrics_generator` (`service-graphs`, `span-metrics`) remote-writing to Prometheus.
- **Grafana (`grafana`)**: Provisioned with pre-wired correlated **Prometheus** (`uid: prometheus`), **Loki** (`uid: loki`), and **Tempo** (`uid: tempo`) datasources.

## Deploy

```bash
kubectl apply -k observability/
```

## Verify Pods

```bash
kubectl get pods -n observability
kubectl rollout status deployment/otel-collector deployment/prometheus deployment/loki deployment/tempo deployment/grafana -n observability
kubectl rollout status daemonset/promtail -n observability
```

## Access Grafana

- **NodePort (EC2 / K3s)**: `http://<EC2_PUBLIC_IP>:30300`
- **Port-forward (local)**:

```bash
kubectl port-forward -n observability svc/grafana 3000:3000
```

Open `http://localhost:3000` and sign in with `admin` / `admin`.

## OTLP Ingest Endpoints (Cluster-Internal)

- gRPC: `otel-collector.observability.svc.cluster.local:4317`
- HTTP: `http://otel-collector.observability.svc.cluster.local:4318`

## Verify Correlation in Grafana Explore

1. **Metrics → Traces (Prometheus Exemplars)**: Query a span-derived histogram (e.g. `traces_spanmetrics_latency_bucket`) with **Exemplars** enabled in Explore and click an exemplar diamond to jump directly to the trace in **Tempo**.
2. **Traces → Logs (Tempo → Loki)**: Open any trace in **Tempo** and click **Logs for this span** to run `{namespace="localkart"} |= "<traceId>"` against **Loki**.
3. **Logs → Traces (Loki Derived Fields)**: Query `{namespace="localkart"}` in **Loki** on JSON logs containing `"trace_id":"..."` or `trace_id=...` and click the **TraceID** link to open the trace in **Tempo**.
