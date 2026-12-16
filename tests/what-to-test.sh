#!/usr/bin/env bash
# Prints what a push needs tested: "nothing", "install" or "install templates".
# Usage: tests/what-to-test.sh [LAST_PASSED_COMMIT]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

base=${1:-}
changed=
if [ -n "$base" ] && git cat-file -e "$base^{commit}" 2>/dev/null; then
  changed=$(git diff --name-only --no-renames "$base" HEAD)
fi

if [ -z "$changed" ]; then
  echo "install templates" # no commit given, nothing changed, or rewritten history
elif ! grep -qv '\.md$' <<< "$changed"; then
  echo "nothing"           # only documentation
elif grep -qE '^(templates/|tests/|jenkins-job$|ansible/)' <<< "$changed"; then
  echo "install templates" # ansible/ holds the Jenkins and k3s settings the builds rely on
else
  echo "install"
fi
