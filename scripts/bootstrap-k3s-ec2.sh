#!/usr/bin/env bash
set -euo pipefail

# Idempotent bootstrap script for LocalKart on Ubuntu 24.04 AWS EC2
# (m7i-flex.large / t3.large / t4g.large).
# Installs K3s, configures kubeconfig, installs Argo CD, provisions the
# Grafana admin secret imperatively, and applies LocalKart GitOps Applications.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
KUBECONFIG_TARGET="${HOME}/.kube/config"

echo "==> [1/7] Ensuring K3s is installed..."
if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | sh -
else
  echo "K3s is already installed."
fi

if command -v systemctl >/dev/null 2>&1 && ! systemctl is-active --quiet k3s; then
  sudo systemctl start k3s
fi

echo "==> [2/7] Configuring kubeconfig at ${KUBECONFIG_TARGET}..."
mkdir -p "${HOME}/.kube"
sudo cp /etc/rancher/k3s/k3s.yaml "${KUBECONFIG_TARGET}"
sudo chown "$(id -u):$(id -g)" "${KUBECONFIG_TARGET}"
chmod 600 "${KUBECONFIG_TARGET}"
export KUBECONFIG="${KUBECONFIG_TARGET}"

echo "==> [3/7] Waiting for K3s node to be Ready..."
kubectl wait --for=condition=Ready node --all --timeout=180s

echo "==> [4/7] Installing Argo CD in 'argocd' namespace..."
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side --force-conflicts -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

echo "==> [5/7] Waiting for argocd-server deployment to become ready..."
kubectl rollout status deployment/argocd-server -n argocd --timeout=300s

echo "==> [6/7] Ensuring 'observability' namespace and Grafana admin secret exist..."
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl get secret grafana-admin-credentials -n observability >/dev/null 2>&1; then
  kubectl create secret generic grafana-admin-credentials -n observability \
    --from-literal=admin-user=admin \
    --from-literal=admin-password="$(openssl rand -base64 18)"
fi

echo "==> [7/7] Applying Argo CD Applications (localkart & observability)..."
kubectl apply -f "${REPO_ROOT}/argocd/application.yaml"
kubectl apply -f "${REPO_ROOT}/argocd/observability-application.yaml"

echo "Waiting for Argo CD applications to report Synced status (timeout 180s)..."
DEADLINE=$((SECONDS + 180))
while [ "${SECONDS}" -lt "${DEADLINE}" ]; do
  LK_SYNC="$(kubectl get application localkart -n argocd -o jsonpath='{.status.sync.status}' 2>/dev/null || true)"
  OBS_SYNC="$(kubectl get application observability -n argocd -o jsonpath='{.status.sync.status}' 2>/dev/null || true)"
  if [ "${LK_SYNC}" = "Synced" ] && [ "${OBS_SYNC}" = "Synced" ]; then
    break
  fi
  sleep 5
done

echo "Argo CD Application status:"
kubectl get applications.argoproj.io -n argocd \
  -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status || true

# Detect EC2 public IP via IMDSv2, falling back to placeholder.
EC2_PUBLIC_IP=""
IMDS_TOKEN="$(curl -s -m 2 -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 60" || true)"
if [ -n "${IMDS_TOKEN}" ]; then
  EC2_PUBLIC_IP="$(curl -s -m 2 -H "X-aws-ec2-metadata-token: ${IMDS_TOKEN}" "http://169.254.169.254/latest/meta-data/public-ipv4" || true)"
fi
if [ -z "${EC2_PUBLIC_IP}" ]; then
  EC2_PUBLIC_IP="<EC2_PUBLIC_IP>"
fi

echo ""
echo "========================================================================"
echo "LocalKart K3s + Argo CD Bootstrap Complete"
echo "========================================================================"
echo "Retrieve admin passwords on demand:"
echo "  Grafana (user: admin):"
echo "    kubectl -n observability get secret grafana-admin-credentials -o jsonpath='{.data.admin-password}' | base64 -d; echo"
echo "  Argo CD (user: admin):"
echo "    kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo"
echo ""
echo "Access Instructions:"
echo "  1. LocalKart Storefront (Traefik Ingress) : http://${EC2_PUBLIC_IP}/"
echo "  2. LocalKart Storefront (NodePort 30080)  : http://${EC2_PUBLIC_IP}:30080"
echo "  3. Grafana (keep NodePort 30300 private in AWS Security Groups):"
echo "       ssh -i <key.pem> -L 3000:localhost:3000 ubuntu@${EC2_PUBLIC_IP}"
echo "       kubectl port-forward -n observability svc/grafana 3000:3000"
echo "       http://localhost:3000"
echo "  4. Argo CD UI (private SSH tunnel + port-forward):"
echo "       ssh -i <key.pem> -L 8443:localhost:8443 ubuntu@${EC2_PUBLIC_IP}"
echo "       kubectl port-forward -n argocd svc/argocd-server 8443:443"
echo "       https://localhost:8443"
echo "========================================================================"
