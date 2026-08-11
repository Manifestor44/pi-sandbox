#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND="$REPO_ROOT/scripts/sandbox.sh"
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT

export HOME="$TEST_ROOT/home"
export XDG_CONFIG_HOME="$TEST_ROOT/config"
export XDG_STATE_HOME="$TEST_ROOT/state"
export PI_SANDBOX_ENV_FILE="$TEST_ROOT/legacy.env"
export PATH="$TEST_ROOT/bin:$PATH"
export STUB_LOG="$TEST_ROOT/commands.log"
mkdir -p "$HOME" "$TEST_ROOT/bin" "$TEST_ROOT/data/projects/alpha" "$TEST_ROOT/data/projects/beta"
ln -s "$TEST_ROOT/data/projects" "$HOME/Projects"
: > "$STUB_LOG"

cat > "$TEST_ROOT/bin/podman-compose" <<'STUB'
#!/bin/bash
set -u
{
  printf 'compose workspace=%q args=' "${WORKSPACE_ROOT:-}"
  printf '%q ' "$@"
  printf '\n'
} >> "$STUB_LOG"

arguments=" $* "
if [[ ${STUB_STRICT_COMPOSE_PS:-0} == 1 && $arguments =~ \ ps\ -q\ (agent|proxy)\  ]]; then
  printf 'podman-compose: error: unrecognized arguments: %s\n' "${BASH_REMATCH[1]}" >&2
  exit 2
fi
if [[ $arguments == *' ps -q agent '* ]]; then
  [[ ${STUB_RUNTIME_RUNNING:-0} == 1 ]] && printf '%s\n' agent-container
elif [[ $arguments == *' ps -q proxy '* ]]; then
  printf '%s\n' proxy-container
elif [[ $arguments == *' ps -q '* && ${STUB_RUNTIME_RUNNING:-0} == 1 ]]; then
  printf '%s\n' agent-container proxy-container
fi
if [[ $arguments == *' up -d '* && ${WORKSPACE_ROOT:-} == "${STUB_FAIL_WORKSPACE:-never}" ]]; then
  exit 42
fi
STUB

cat > "$TEST_ROOT/bin/podman" <<'STUB'
#!/bin/bash
set -u
{
  printf 'podman args='
  printf '%q ' "$@"
  printf '\n'
} >> "$STUB_LOG"
case "${1:-}" in
  inspect)
    if [[ $* == *'com.docker.compose.service'* ]]; then
      case "${*: -1}" in
        agent-container) printf '%s\n' agent ;;
        proxy-container) printf '%s\n' proxy ;;
      esac
    else
      [[ ${STUB_RUNTIME_RUNNING:-0} == 1 ]] && printf '%s\n' true || printf '%s\n' false
    fi
    ;;
  image)
    if [[ ${2:-} == exists ]]; then
      [[ ${STUB_IMAGE_EXISTS:-0} == 1 ]]
    fi
    ;;
esac
STUB
chmod +x "$TEST_ROOT/bin/podman-compose" "$TEST_ROOT/bin/podman"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  local expected=$1 actual=$2 message=$3
  [[ $actual == "$expected" ]] || fail "$message (expected '$expected', got '$actual')"
}

assert_contains() {
  local needle=$1 file=$2
  grep -F -- "$needle" "$file" >/dev/null || fail "Expected '$needle' in $file"
}

assert_not_contains() {
  local needle=$1 file=$2
  if grep -F -- "$needle" "$file" >/dev/null; then
    fail "Did not expect '$needle' in $file"
  fi
}

alpha="$HOME/Projects/alpha"
beta="$HOME/Projects/beta"

printf '%s\n' 'test: workspace use registers and preserves the logical symlink path'
"$BACKEND" workspace use "$alpha" >/dev/null
assert_eq "$alpha" "$("$BACKEND" workspace current)" 'active workspace'
assert_eq "$alpha" "$("$BACKEND" workspace list --plain)" 'registered workspace'

printf '%s\n' 'test: sandbox repository can be selected now that runtime config mounts elsewhere'
"$BACKEND" workspace use "$REPO_ROOT" >/dev/null
assert_eq "$REPO_ROOT" "$("$BACKEND" workspace current)" 'sandbox repository workspace'

printf '%s\n' 'test: an existing pre-switcher runtime is reconciled during first selection'
rm -f "$XDG_STATE_HOME/pi-sandbox/active-workspace"
: > "$STUB_LOG"
STUB_RUNTIME_RUNNING=1 "$BACKEND" workspace use "$alpha" >/dev/null
assert_eq "$alpha" "$("$BACKEND" workspace current)" 'adopted active workspace'
assert_contains ' down ' "$STUB_LOG"
assert_contains ' up -d ' "$STUB_LOG"

printf '%s\n' 'test: start reconciles the active workspace with compose up'
: > "$STUB_LOG"
"$BACKEND" start >/dev/null
assert_contains "workspace=$alpha" "$STUB_LOG"
assert_contains ' up -d ' "$STUB_LOG"

printf '%s\n' 'test: a running runtime switches down then up and commits state'
: > "$STUB_LOG"
STUB_RUNTIME_RUNNING=1 "$BACKEND" workspace use "$beta" >/dev/null
assert_eq "$beta" "$("$BACKEND" workspace current)" 'switched active workspace'
assert_contains "workspace=$alpha" "$STUB_LOG"
assert_contains ' down ' "$STUB_LOG"
assert_contains "workspace=$beta" "$STUB_LOG"
assert_contains ' up -d ' "$STUB_LOG"

printf '%s\n' 'test: failed live switch rolls back and leaves prior state active'
"$BACKEND" workspace use "$alpha" >/dev/null
: > "$STUB_LOG"
if STUB_RUNTIME_RUNNING=1 STUB_FAIL_WORKSPACE="$beta" "$BACKEND" workspace use "$beta" >/dev/null 2>&1; then
  fail 'failed workspace startup unexpectedly succeeded'
fi
assert_eq "$alpha" "$("$BACKEND" workspace current)" 'rolled-back active workspace'
assert_contains "workspace=$beta" "$STUB_LOG"
assert_contains "workspace=$alpha" "$STUB_LOG"

printf '%s\n' 'test: validate uses podman-compose ps syntax without a service argument'
: > "$STUB_LOG"
STUB_RUNTIME_RUNNING=1 STUB_STRICT_COMPOSE_PS=1 "$BACKEND" validate >/dev/null
assert_not_contains ' ps -q agent ' "$STUB_LOG"
assert_not_contains ' ps -q proxy ' "$STUB_LOG"
assert_contains ' ps -q ' "$STUB_LOG"
assert_contains 'podman args=exec proxy-container' "$STUB_LOG"
assert_contains 'podman args=exec agent-container' "$STUB_LOG"

printf '%s\n' 'test: build forwards explicit Pi version but owns no duplicate default'
: > "$STUB_LOG"
STUB_IMAGE_EXISTS=1 PI_VERSION=1.2.3 "$BACKEND" build pi --pull >/dev/null
assert_contains 'PI_VERSION=1.2.3' "$STUB_LOG"
assert_contains '--pull' "$STUB_LOG"
: > "$STUB_LOG"
STUB_IMAGE_EXISTS=1 env -u PI_VERSION "$BACKEND" build pi >/dev/null
assert_not_contains 'PI_VERSION=' "$STUB_LOG"

printf '%s\n' 'test: legacy external workspace is imported only when state is absent'
rm -f "$XDG_STATE_HOME/pi-sandbox/active-workspace"
printf 'WORKSPACE_ROOT=%s\n' "$beta" > "$PI_SANDBOX_ENV_FILE"
assert_eq "$beta" "$("$BACKEND" workspace current)" 'legacy workspace import'

printf '%s\n' 'test: removing the active workspace is rejected'
if "$BACKEND" workspace remove "$beta" >/dev/null 2>&1; then
  fail 'active workspace removal unexpectedly succeeded'
fi

printf '%s\n' 'All sandbox backend tests passed.'
