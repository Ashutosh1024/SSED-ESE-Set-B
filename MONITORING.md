# Monitoring, Dashboarding & Alerting Guide — Online Food Ordering System (Q2)

## Overview

Lightweight Kubernetes monitoring stack deployed in the `monitoring` namespace using cached ARM64 images (`prom/prometheus:v3.5.0` and `grafana/grafana:12.1.0`), scraping the Spring Boot backend in the `food-ordering` namespace.

## Live Access URLs

- **Application Frontend**: http://localhost:8080 (`kubectl port-forward -n food-ordering svc/frontend 8080:80 --address 127.0.0.1`)
- **Prometheus**: http://localhost:9090 (`kubectl port-forward -n monitoring svc/prometheus 9090:9090 --address 127.0.0.1`)
- **Grafana**: http://localhost:3001 (`kubectl port-forward -n monitoring svc/grafana 3001:3000 --address 127.0.0.1`)
- **Direct Dashboard URL**: http://localhost:3001/d/food-ordering-perf/food-ordering-application-performance
- **Grafana Demo Credentials**: `admin` / `food-demo-admin` (stored in `monitoring/grafana-secret.yaml`, demo-only)

## Prometheus Deployment

### Manifests

- `monitoring/namespace.yaml`: `monitoring` Namespace
- `monitoring/prometheus-configmap.yaml`: Scrape configuration matching `prometheus/prometheus.yml` (`job_name: food-ordering-spring`, `scrape_interval: 15s`, `metrics_path: /actuator/prometheus`, target `backend.food-ordering.svc.cluster.local:8080`)
- `monitoring/prometheus-deployment.yaml`: `prom/prometheus:v3.5.0`, `2h` / `256MB` retention, `50m`/`128Mi` requests, `250m`/`256Mi` limits
- `monitoring/prometheus-service.yaml`: `ClusterIP` Service `prometheus:9090`

### Deploy & Port-Forward

```bash
minikube image load prom/prometheus:v3.5.0
kubectl apply -f monitoring/namespace.yaml \
              -f monitoring/prometheus-configmap.yaml \
              -f monitoring/prometheus-deployment.yaml \
              -f monitoring/prometheus-service.yaml
kubectl rollout status deployment/prometheus -n monitoring --timeout=120s
kubectl port-forward -n monitoring svc/prometheus 9090:9090 --address 127.0.0.1
```

## Grafana Deployment

### Manifests & Provisioning

- `monitoring/grafana-secret.yaml`: Demo-only admin credentials
- `monitoring/grafana-datasource.yaml`: Prometheus datasource (`uid: prometheus-food-ordering`, URL `http://prometheus.monitoring.svc.cluster.local:9090`)
- `monitoring/grafana-dashboard-provider.yaml`: File dashboard provider (`folder: Food Ordering`)
- `monitoring/grafana-dashboard.json`: Exported JSON for **Food Ordering Application Performance** (`uid: food-ordering-perf`)
- `monitoring/grafana-alert-rules.yaml`: Provisioned alert rule **Food Ordering High P95 Latency** (`uid: food-ordering-high-p95-latency`)
- `monitoring/grafana-deployment.yaml` & `monitoring/grafana-service.yaml`: `grafana/grafana:12.1.0`, `ClusterIP` `3000`

### Deploy & Port-Forward

```bash
minikube image load grafana/grafana:12.1.0
kubectl create configmap grafana-dashboards \
  --from-file=grafana-dashboard.json=monitoring/grafana-dashboard.json \
  -n monitoring --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f monitoring/grafana-secret.yaml \
              -f monitoring/grafana-datasource.yaml \
              -f monitoring/grafana-dashboard-provider.yaml \
              -f monitoring/grafana-alert-rules.yaml \
              -f monitoring/grafana-deployment.yaml \
              -f monitoring/grafana-service.yaml
kubectl rollout status deployment/grafana -n monitoring --timeout=180s
kubectl port-forward -n monitoring svc/grafana 3001:3000 --address 127.0.0.1
```

## Mandatory PromQL Queries

1. **HTTP Request Rate**
   ```promql
   sum(rate(http_server_requests_seconds_count[5m]))
   ```
   *Interpretation*: Total HTTP requests per second processed across all backend endpoints over a 5-minute rate window.

2. **95th Percentile HTTP Response Latency**
   ```promql
   histogram_quantile(
     0.95,
     sum by (le) (
       rate(http_server_requests_seconds_bucket[5m])
     )
   )
   ```
   *Interpretation*: Estimated response latency in seconds below which 95% of observed HTTP requests complete over the past 5 minutes.

3. **HTTP 5xx Response Rate**
   ```promql
   sum(rate(http_server_requests_seconds_count{status=~"5.."}[5m]))
   ```
   *Interpretation*: Server-side `5xx` error responses per second. When zero `5xx` responses have occurred, Prometheus has no matching time series and returns an empty vector (`[]`) rather than `0`; this indicates no error series exist yet, NOT a scrape failure. The Grafana panel uses `or vector(0)` so healthy zero-error periods render cleanly at `0`.

## Dashboard Configuration

Dashboard title: **Food Ordering Application Performance** (`uid: food-ordering-perf`, refresh: `10s`, range: `now-15m` to `now`).

1. **HTTP Request Rate** (Time series, unit: `reqps`): `sum(rate(http_server_requests_seconds_count{job="food-ordering-spring"}[5m]))`
2. **P95 HTTP Response Latency** (Time series, unit: `s`, 1s threshold line): `histogram_quantile(0.95, sum by (le) (rate(http_server_requests_seconds_bucket{job="food-ordering-spring"}[5m])))`
3. **HTTP 5xx Response Rate** (Time series, unit: `reqps`): `sum(rate(http_server_requests_seconds_count{job="food-ordering-spring",status=~"5.."}[5m])) or vector(0)`
4. **Backend Scrape Availability** (Stat panel, `1 = UP`, `0 = DOWN`): `up{job="food-ordering-spring"}`

## Alert Configuration & Controlled Testing

- **Rule Name**: `Food Ordering High P95 Latency` (`uid: food-ordering-high-p95-latency`)
- **Evaluation Interval**: `30s` (`Food Ordering Latency Alerts` group)
- **Pending Period**: `2m` (`2` consecutive minutes)
- **Condition**: Threshold `> 1` second (`s`)
- **Minimum Traffic Protection**:
  ```promql
  (
    histogram_quantile(
      0.95,
      sum by (le) (
        rate(http_server_requests_seconds_bucket{
          job="food-ordering-spring",
          uri=~"/api/menu|/api/orders"
        }[5m])
      )
    )
  )
  and on()
  (
    sum(rate(http_server_requests_seconds_count{
      job="food-ordering-spring",
      uri=~"/api/menu|/api/orders"
    }[5m])) > 0.05
  )
  ```
  Combined with `noDataState: OK` and `execErrState: Error`: periods with zero or minimal customer traffic (`<= 0.05 req/s`) evaluate as `Normal (NoData)` instead of generating false alerts, while genuine Prometheus query errors remain surfaced.

### Controlled Alert Test Method

To demonstrate the full `Normal -> Pending -> Firing` lifecycle without altering the production rule's `1s` threshold or injecting artificial faults into the application:
1. A temporary test alert rule (`Food Ordering High P95 Latency (Controlled Test)`) was created via the Grafana Alerting API with the same `30s` evaluation interval, `2m` pending period, and `> 1s` threshold, using simulated metric `(vector(1.5)) and on() (vector(1) > 0.05)`.
2. State transitions (`Pending` -> `Firing`) and evaluation timestamps were verified and recorded in `evidence/09-alert-rule-demonstration.txt`.
3. The temporary test rule was deleted afterward, leaving the provisioned `Food Ordering High P95 Latency` rule intact and `Normal`.

## Traffic Generation

```bash
# Run a bounded 120s run (~2 req/s mixed GET /api/menu and POST /api/orders)
DURATION_SECONDS=120 INTERVAL_SECONDS=0.5 ./scripts/generate-traffic.sh

# Optional background run with PID file
PID_FILE=/tmp/food-traffic.pid DURATION_SECONDS=0 INTERVAL_SECONDS=0.5 ./scripts/generate-traffic.sh &
# Stop:
kill "$(cat /tmp/food-traffic.pid)"
```

## Known Limitations

- `kube-state-metrics` is not installed in the cluster to preserve host RAM/disk (`8 GB` RAM / `4.1 GiB` free disk), so Panel 4 (**Backend Scrape Availability**) uses Prometheus `up{job="food-ordering-spring"}` to measure scrape availability rather than Kubernetes Pod readiness.
- Grafana uses `emptyDir` storage (`256Mi`) paired with Kubernetes ConfigMap provisioning for datasources, dashboards, and alert rules so configuration persists across Pod restarts without consuming extra PVC disk space.

## Verification Commands

```bash
kubectl get pods,svc -n monitoring
curl -sS http://localhost:9090/-/ready
curl -sS http://localhost:9090/api/v1/targets
curl -sS -G http://localhost:9090/api/v1/query --data-urlencode 'query=sum(rate(http_server_requests_seconds_count[5m]))'
curl -sS http://localhost:3001/api/health
curl -sS -u admin:food-demo-admin http://localhost:3001/api/datasources/uid/prometheus-food-ordering/health
curl -sS -u admin:food-demo-admin http://localhost:3001/api/prometheus/grafana/api/v1/rules
```
