#!/usr/bin/env bash
# Installs a single-node k3s cluster on Fedora, with SELinux and firewalld left on.
# Run from your normal account: sudo ./install-k3s.sh
set -euo pipefail

VERSION=v1.37.3+k3s1
# The official installer (https://get.k3s.io), pinned to a commit and checksum.
INSTALLER_URL=https://raw.githubusercontent.com/k3s-io/k3s/2b723db54007ab1509fc86ee2712ecc93cc49843/install.sh
INSTALLER_SHA256=c2a2643dd7c259121a876d16538844c60928de3d38ae98f22f7b95a7ffcfab9d

[ "$(id -u)" = 0 ] || { echo "Run with sudo." >&2; exit 1; }
user=${SUDO_USER:?Run with sudo from your normal account, not as root}
home=$(getent passwd "$user" | cut -d: -f6)
group=$(id -gn "$user")
kubectl=(/usr/local/bin/k3s kubectl)

echo "==> Download installer"
installer=$(mktemp)
trap 'rm -f "$installer"' EXIT
curl -fsSL "$INSTALLER_URL" -o "$installer"
echo "$INSTALLER_SHA256  $installer" | sha256sum -c -

echo "==> k3s config"
install -d -m 755 /etc/rancher/k3s
if [ ! -e /etc/rancher/k3s/config.yaml ]; then
  printf 'selinux: true\nwrite-kubeconfig-mode: "0600"\n' > /etc/rancher/k3s/config.yaml
fi

if systemctl is-active --quiet firewalld; then
  echo "==> firewalld: trust the pod and service networks"
  for net in 10.42.0.0/16 10.43.0.0/16; do
    firewall-cmd --zone=trusted --add-source="$net"
    firewall-cmd --permanent --zone=trusted --add-source="$net"
  done
fi

echo "==> Install k3s $VERSION"
INSTALL_K3S_VERSION=$VERSION sh "$installer"

echo "==> Wait for the node"
for _ in $(seq 60); do
  [ -n "$("${kubectl[@]}" get nodes -o name 2>/dev/null)" ] && break
  sleep 2
done
"${kubectl[@]}" wait --for=condition=Ready node --all --timeout=180s

echo "==> kubeconfig for $user"
install -d -m 700 -o "$user" -g "$group" "$home/.kube"
dest=$home/.kube/config
# Never replace a kubeconfig that belongs to another cluster.
if [ -e "$dest" ] && ! cmp -s /etc/rancher/k3s/k3s.yaml "$dest"; then
  dest=$home/.kube/k3s.yaml
fi
install -m 600 -o "$user" -g "$group" /etc/rancher/k3s/k3s.yaml "$dest"

"${kubectl[@]}" get nodes -o wide
echo
echo "Done. To use kubectl without sudo, add this to your shell profile:"
echo "  export KUBECONFIG=$dest"
