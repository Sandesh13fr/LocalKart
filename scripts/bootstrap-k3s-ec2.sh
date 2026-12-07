#!/usr/bin/env bash
set -euo pipefail

# Idempotent bootstrap script for LocalKart on Ubuntu 24.04 AWS EC2 (ap-south-1, t3.large/t4g.large).
# Installs K3s, configures kubeconfig, installs Argo CD, and applies LocalKart GitOps & observability manifests.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
KUBECONFIG_TARGET="${HOME}/.kube/config"

echo "==> [1/6] Ensuring K3s is installed..."
if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | sh -
else
  echo "K3s is already installed."
fi

if command -v systemctl >/dev/null 2>&1 && ! systemctl is-active --quiet k3s; then
  sudo systemctl start k3s
fi

echo "==> [2/6] Configuring kubeconfig at ${KUBECONFIG_TARGET}..."
mkdir -p "${HOME}/.kube"
sudo cp /etc/rancher/k3s/k3s.yaml "${KUBECONFIG_TARGET}"
sudo chown "$(id -u):$(id -g)" "${KUBECONFIG_TARGET}"
chmod 600 "${KUBECONFIG_TARGET}"
export KUBECONFIG="${KUBECONFIG_TARGET}"

echo "==> [3/6] Waiting for K3s node to be Ready..."
kubectl wait --for=condition=Ready node --all --timeout=180s

echo "==> [4/6] Installing Argo CD in 'argocd' namespace..."
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side --force-conflicts -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

echo "==> [5/6] Waiting for argocd-server deployment to become ready..."
kubectl rollout status deployment/argocd-server -n argocd --timeout=300s

echo "==> [6/6] Applying Argo CD Application and observability manifests (if present)..."
kubectl apply -f "${REPO_ROOT}/argocd/application.yaml"

if [ -d "${REPO_ROOT}/observability" ]; then
  if [ -f "${REPO_ROOT}/observability/kustomization.yaml" ]; then
    echo "Applying observability Kustomize bundle..."
    kubectl apply -k "${REPO_ROOT}/observability"
  else
    echo "Applying observability manifests..."
    kubectl apply -R -f "${REPO_ROOT}/observability"
  fi
else
  echo "No observability/ directory found; skipping."
fi

# Detect EC2 public IP via IMDSv2, falling back to local IP/placeholder.
EC2_PUBLIC_IP=""
IMDS_TOKEN="$(curl -s -m 2 -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 60" || true)"
if [ -n "${IMDS_TOKEN}" ]; then
  EC2_PUBLIC_IP="$(curl -s -m 2 -H "X-aws-ec2-metadata-token: ${IMDS_TOKEN}" "http://169.254.169.254/latest/meta-data/public-ipv4" || true)"
fi
if [ -z "${EC2_PUBLIC_IP}" ]; then
  EC2_PUBLIC_IP="<EC2_PUBLIC_IP>"
fi

ARGOCD_ADMIN_PW=""
if kubectl -n argocd get secret argocd-initial-admin-secret >/dev/null 2>&1; then
  ARGOCD_ADMIN_PW="$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
fi

echo ""
echo "========================================================================"
echo "LocalKart K3s + Argo CD Bootstrap Complete"
echo "========================================================================"
echo "Argo CD initial admin credentials:"
echo "  Username : admin"
if [ -n "${ARGOCD_ADMIN_PW}" ]; then
  echo "  Password : ${ARGOCD_ADMIN_PW}"
else
  echo "  Password : (argocd-initial-admin-secret not found / already rotated)"
fi
echo ""
echo "Access Instructions (ensure EC2 Security Group allows ports 80, 30080, 30300):"
echo "  1. LocalKart Storefront (Traefik Ingress) : http://${EC2_PUBLIC_IP}/"
echo "  2. LocalKart Storefront (NodePort 30080)  : http://${EC2_PUBLIC_IP}:30080"
echo "  3. Grafana Dashboard (NodePort 30300)     : http://${EC2_PUBLIC_IP}:30300"
echo "  4. Argo CD UI (SSH tunnel / port-forward) :"
echo "       kubectl port-forward svc/argocd-server -n argocd 8080:443"
echo "       https://localhost:8080"
echo "========================================================================"
