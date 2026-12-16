#!/usr/bin/env bash
# shellcheck disable=SC2016  # the quoted commands expand inside the machine
# Tests a complete install and every build template on an empty Fedora machine, in a
# temporary virtual machine.
# Runs as root in a Fedora container that can open /dev/kvm; see Jenkinsfile.
# Usage: tests/install-in-vm.sh [WORK_FOLDER]
# Set TEST_TEMPLATES=false to leave out the build templates.
set -euo pipefail

image=Fedora-Cloud-Base-Generic-45-1.4.x86_64.qcow2
mirror=https://download.fedoraproject.org/pub/fedora/linux/releases/45/Cloud/x86_64/images
sha256=50bdc5e70f6a24f540932d15411c1c6ae9fcfa40fb990d876d83c5cc823b2ad0
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=${1:-$(mktemp -d)}
mkdir -p "$work"
cd "$work"

step() { echo; echo "==> $*"; }
vm() { ssh -q -i key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  -o ConnectTimeout=5 -o ServerAliveInterval=15 tester@127.0.0.1 "$@"; }
wait_for() { # SECONDS COMMAND...: run a command in the machine until it succeeds
  local end=$((SECONDS + $1)); shift
  until vm "$@" >/dev/null 2>&1; do
    if [ $SECONDS -ge $end ]; then echo "Timed out waiting for: $*" >&2; return 1; fi
    sleep 5
  done
}
setup() { # the account's sudo password is given on standard input
  echo tester | vm "cd k3s-jenkins && ./setup.sh" 2>&1 | tee setup.log
}
finish() {
  status=$?
  if [ $status -ne 0 ]; then
    echo "FAILED. State of the machine:"
    vm 'sudo -S -p "" journalctl -u k3s -n 30 --no-pager <<< tester; k3s --version; kubectl --kubeconfig ~/.kube/config get pods -A' 2>&1 || tail -30 console.log
  fi
  if [ -e qemu.pid ]; then kill "$(cat qemu.pid)" 2>/dev/null || true; fi
}
trap finish EXIT

step "Install the virtual machine tools"
dnf -y -q install --setopt=install_weak_deps=False \
  qemu-kvm-core qemu-img xorriso openssh-clients tar >/dev/null 2>&1

step "Download Fedora"
for _ in 1 2 3 4 5; do # each try may use another mirror, and continues where the last stopped
  curl -fsSL -C - --speed-limit 50000 --speed-time 30 -o "$image" "$mirror/$image" && break
  sleep 5
done
echo "$sha256  $image" | sha256sum -c -

step "Start an empty machine"
rm -f key key.pub disk.qcow2 qemu.pid
ssh-keygen -q -t ed25519 -N '' -f key
cat > user-data <<CLOUD
#cloud-config
users:
  - name: tester
    groups: wheel
    shell: /bin/bash
    lock_passwd: false
    ssh_authorized_keys: ["$(cat key.pub)"]
chpasswd: {expire: false, users: [{name: tester, password: tester, type: text}]}
packages: [firewalld]
runcmd: [[systemctl, enable, --now, firewalld]]
CLOUD
echo 'instance-id: install-test' > meta-data
xorriso -as mkisofs -quiet -V cidata -J -r -o seed.iso user-data meta-data 2>/dev/null
qemu-img create -q -f qcow2 -b "$image" -F qcow2 disk.qcow2 40G
qemu-system-x86_64 -machine q35,accel=kvm -cpu host -smp 6 -m 7G -display none -daemonize -pidfile qemu.pid \
  -serial file:console.log \
  -drive file=disk.qcow2,if=virtio,cache=unsafe -drive file=seed.iso,if=virtio,format=raw,readonly=on \
  -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22
wait_for 180 true
vm 'cloud-init status --wait >/dev/null; . /etc/os-release; echo "$PRETTY_NAME, SELinux $(getenforce), firewalld $(systemctl is-active firewalld)"'

step "Install everything with setup.sh"
tar -C "$repo" --exclude=.git --exclude=.venv --exclude='./jobs/*' -cf - . | vm 'mkdir k3s-jenkins && tar -xf - -C k3s-jenkins'
# One small job instead of the real ones, to prove that builds work.
vm 'cd k3s-jenkins && mkdir -p jobs && cp tests/jenkinsfile.toml jobs/first-job.toml'
setup

step "Run setup.sh again; nothing should change"
setup
grep -Eq 'changed=0 .*failed=0' setup.log || { echo "The second run made changes"; exit 1; }

# Succeeds once Jenkins answers and the job's build has passed.
vm 'cat > check.sh' <<'CHECK'
password=$(kubectl -n jenkins get secret jenkins-admin -o jsonpath='{.data.jenkins-admin-password}' | base64 -d)
curl -fsS -u "admin:$password" http://jenkins.localhost/job/first-job/lastBuild/api/json | grep -q '"result":"SUCCESS"'
CHECK

step "Build a job"
wait_for 600 bash -l check.sh

step "Reboot"
before=$(vm cat /proc/sys/kernel/random/boot_id)
vm 'sudo -S -p "" systemctl reboot <<< tester' || true
wait_for 180 "test \$(cat /proc/sys/kernel/random/boot_id) != $before"
wait_for 600 bash -l check.sh
vm 'bash -lc "kubectl get nodes; kubectl get pods -A"; echo "SELinux $(getenforce)"'

if [ "${TEST_TEMPLATES:-true}" = true ]; then
  step "Test every build template"
  vm 'cd k3s-jenkins && ./setup.sh test' 2>&1
else
  step "Skip the build templates; nothing that affects them changed"
fi

step "Passed"
