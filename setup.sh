#!/usr/bin/env bash
# Installs or updates everything: k3s, Jenkins and the jobs. Safe to run again.
# Extra arguments go to ansible-playbook, for example: ./setup.sh --tags jenkins
#
#   ./setup.sh test               test every build template in Jenkins
#   ./setup.sh test rust node     test only these
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/ansible"
if [ "$(id -u)" = 0 ]; then
  echo "Run this from your normal account, not with sudo; it asks for the password itself." >&2
  exit 1
fi

# Hide a harmless warning from a library Ansible uses.
export PYTHONWARNINGS="ignore:DSA is deprecated"

venv=../.venv
wanted=$(cat requirements.txt requirements.yml | sha256sum)
if [ "$(cat "$venv/installed" 2>/dev/null)" != "$wanted" ]; then
  echo "Installing Ansible into .venv ..."
  python3 -m venv "$venv"
  "$venv/bin/pip" install -q --disable-pip-version-check -r requirements.txt
  "$venv/bin/ansible-galaxy" collection install -r requirements.yml -p "$venv/collections" >/dev/null
  echo "$wanted" > "$venv/installed"
fi

if [ "${1:-}" = test ]; then
  shift
  only=$(IFS=,; echo "$*")
  exec "$venv/bin/ansible-playbook" test-templates.yml -e "only=$only"
fi

# Only the k3s part needs sudo, so skip the password prompt when it is left out.
ask=(--ask-become-pass)
case " $* " in
  *" --tags jenkins "* | *" --tags jobs "* | *" --tags jenkins,jobs "* | *" --skip-tags k3s "* | *" --syntax-check "*) ask=() ;;
esac
exec "$venv/bin/ansible-playbook" site.yml "${ask[@]}" "$@"
