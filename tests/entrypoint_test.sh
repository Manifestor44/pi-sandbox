#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT
mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/home"

cat > "$TEST_ROOT/bin/iptables" <<'STUB'
#!/bin/bash
exit 1
STUB

cat > "$TEST_ROOT/bin/sudo" <<'STUB'
#!/bin/bash
if [[ ${1:-} == /usr/local/bin/init-firewall.sh ]]; then
  exit 1
fi
exit 0
STUB
chmod +x "$TEST_ROOT/bin/iptables" "$TEST_ROOT/bin/sudo"

set +e
output=$(env \
  PATH="$TEST_ROOT/bin:$PATH" \
  HOME="$TEST_ROOT/home" \
  HTTP_PROXY= HTTPS_PROXY= \
  "$REPO_ROOT/images/base/entrypoint.sh" true 2>&1)
status=$?
set -e

if [[ $status -eq 0 ]]; then
  printf '%s\n' "$output" >&2
  echo 'FAIL: entrypoint continued after firewall initialization failed' >&2
  exit 1
fi

grep -F 'FATAL: Firewall initialization failed' <<< "$output" >/dev/null || {
  printf '%s\n' "$output" >&2
  echo 'FAIL: entrypoint did not report a fatal firewall error' >&2
  exit 1
}

echo 'Firewall fail-fast test passed.'
