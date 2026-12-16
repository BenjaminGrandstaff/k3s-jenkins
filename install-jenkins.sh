#!/usr/bin/env bash
# Installs Jenkins on k3s, or applies changes made to jenkins.yaml. No sudo needed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/config}

kubectl get crd helmcharts.helm.cattle.io >/dev/null || {
  echo "This needs a running k3s cluster; run install-k3s.sh first." >&2
  exit 1
}

# Create the admin login once. It exists only in the cluster, never in this repo.
kubectl create namespace jenkins --dry-run=client -o yaml | kubectl apply -f -
if [ -z "$(kubectl -n jenkins get secret jenkins-admin --ignore-not-found -o name)" ]; then
  password_file=$(mktemp)
  trap 'rm -f "$password_file"' EXIT
  openssl rand -hex 16 | tr -d '\n' > "$password_file"
  kubectl -n jenkins create secret generic jenkins-admin \
    --from-literal=jenkins-admin-user=admin \
    --from-file=jenkins-admin-password="$password_file"
fi

kubectl apply -f jenkins.yaml

echo "Waiting for Jenkins (the first start downloads images and plugins)..."
for _ in $(seq 60); do
  [ -n "$(kubectl -n jenkins get statefulset jenkins --ignore-not-found -o name)" ] && break
  sleep 3
done
kubectl -n jenkins rollout status statefulset/jenkins --timeout=600s

cat <<'MSG'

Jenkins: http://jenkins.localhost (user: admin). Show the password with:
  kubectl -n jenkins get secret jenkins-admin -o jsonpath='{.data.jenkins-admin-password}' | base64 -d; echo
MSG
