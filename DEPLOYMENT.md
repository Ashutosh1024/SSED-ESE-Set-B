# Deployment Guide — Online Food Ordering System (Q1)

## Architecture

- **Frontend (`frontend`)**: Angular 18 standalone UI built into static assets (`dist/food-ui/browser`) and served by Nginx 1.27 on port `80`. Reverse-proxies `/api/` and `/actuator/` to `http://backend:8080` over Kubernetes DNS inside the `food-ordering` namespace.
- **Backend (`backend`)**: Java 17 Spring Boot 3.3.5 REST API on port `8080` exposing `/api/menu`, `/api/orders`, `/api/health`, `/health`, `/actuator/health`, and `/actuator/prometheus` (with Micrometer HTTP request histogram buckets enabled).
- **Database (`mysql`)**: MySQL 8.0 (`ClusterIP` service `mysql:3306`) backed by a `1Gi` `ReadWriteOnce` PersistentVolumeClaim (`mysql-pvc`) on Minikube's `standard` StorageClass.

## Container Images

- **Frontend**: `tanishk008/food-ordering-frontend:1.0` (`linux/arm64`)
  - Registry: https://hub.docker.com/r/tanishk008/food-ordering-frontend
  - Digest: `sha256:936e62c1b9d2314106a06d3cb8c86b18b8c9cad45b199afe274cffc453b53d1d`
- **Backend**: `tanishk008/food-ordering-backend:1.0` (`linux/arm64`)
  - Registry: https://hub.docker.com/r/tanishk008/food-ordering-backend
  - Digest: `sha256:6315dfcc8091fa5f45ecb3b0b0a07824a8046a80acc2bb5387a284f66c742864`

### Docker Build & Push Commands

```bash
docker build -t tanishk008/food-ordering-backend:1.0 ./backend
docker build -t tanishk008/food-ordering-frontend:1.0 ./frontend
docker push tanishk008/food-ordering-backend:1.0
docker push tanishk008/food-ordering-frontend:1.0
```

## Kubernetes Deployment (Minikube)

### 1. Start Minikube

```bash
minikube start --driver=docker --cpus=2 --memory=2200
minikube status
kubectl get nodes
kubectl get storageclass
```

### 2. Apply Manifests in Order

```bash
kubectl apply -f k8s/00-namespace.yaml \
              -f k8s/01-configmap.yaml \
              -f k8s/02-secret.yaml \
              -f k8s/03-database-pvc.yaml \
              -f k8s/04-database.yaml
kubectl rollout status deployment/mysql -n food-ordering --timeout=240s

kubectl apply -f k8s/05-backend.yaml
kubectl rollout status deployment/backend -n food-ordering --timeout=180s

kubectl apply -f k8s/06-frontend.yaml -f k8s/07-ingress.yaml
kubectl rollout status deployment/frontend -n food-ordering --timeout=120s
```

### 3. Access the Application

```bash
kubectl port-forward -n food-ordering svc/frontend 8080:80
```

Open: http://localhost:8080

## Verification Commands

```bash
# Kubernetes resources
kubectl get all,pvc,configmap,secret,ingress -n food-ordering

# Frontend and API checks
curl -sS -i http://localhost:8080/
curl -sS http://localhost:8080/api/menu
curl -sS -X POST http://localhost:8080/api/orders \
  -H "Content-Type: application/json" \
  -d '{"items":[{"id":1,"name":"Margherita Pizza","price":249}]}'

# Backend health and Prometheus histogram metrics
kubectl get --raw /api/v1/namespaces/food-ordering/services/backend:8080/proxy/health
curl -sS http://localhost:8080/actuator/prometheus | grep -E '^http_server_requests_seconds_(count|sum|bucket)'

# MySQL connectivity check
kubectl exec -n food-ordering deploy/mysql -- sh -c \
  'mysql -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" -D"$MYSQL_DATABASE" -e "SELECT DATABASE(), CURRENT_USER(), VERSION();"'
```

Saved command verification outputs are stored in the `evidence/` directory.

## Known Limitations

- The supplied `MenuController` serves the sample menu and generates demo order IDs in memory (`CopyOnWriteArrayList`), while Spring Boot's `HikariPool` and `/actuator/health` verify live connectivity to MySQL (`mysql:3306/food`).
- `k8s/06-frontend.yaml` uses `NodePort` (`30080`) paired with `kubectl port-forward` for reliable macOS Docker-driver access; `k8s/07-ingress.yaml` is included as a standard optional `Ingress` resource without installing an Ingress controller.
- `k8s/02-secret.yaml` stores demonstration-only credentials matching `.env.example` and must be replaced with external secret management in production.
