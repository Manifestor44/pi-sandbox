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
export STUB_WORK_CREATED="$TEST_ROOT/work-container"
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
if [[ $arguments == *'/compose/work.yml '* ]]; then
  [[ ${PODMAN_COMPOSE_IN_POD:-} == false && ${TAG:-} == local ]] || exit 17
  podman_path=podman
  podman_args=()
  while [[ $# -gt 0 ]]; do
    case $1 in
      --podman-path) podman_path=$2; shift ;;
      --podman-args=*) podman_args+=("${1#*=}") ;;
      ps)
        # podman-compose 1.6.0 places --podman-args after the subcommand.
        "$podman_path" ps "${podman_args[@]}" -a --filter "label=io.podman.compose.project=pi-work-$WORKSPACE_ID" --format '{{.ID}}'
        exit $?
        ;;
      up) touch "$STUB_WORK_CREATED"; exit 0 ;;
    esac
    shift
  done
  exit 17
fi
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
local_mode=0
if [[ ${1:-} == --remote=false ]]; then
  local_mode=1
  shift
fi
case "${1:-}" in
  ps)
    if [[ ${2:-} == --remote=false ]]; then
      printf 'Error: unknown flag: --remote\n' >&2
      exit 125
    fi
    [[ $local_mode == 1 ]] || { printf 'Expected explicit local Podman\n' >&2; exit 125; }
    if [[ -f $STUB_WORK_CREATED ]]; then
      printf '%s\n' 0123456789ab
    fi
    ;;
  info) printf '%s\n' "${STUB_ROOTLESS:-true}" ;;
  exec) exit "${STUB_EXEC_STATUS:-0}" ;;
  rm) rm -f "$STUB_WORK_CREATED" ;;
  inspect)
    if [[ $* == *'HostConfig.NetworkMode'* ]]; then
      printf '%s\n' "${STUB_WORK_NETWORK:-none}"
    elif [[ $* == *'com.docker.compose.service'* ]]; then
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

printf '%s\n' 'test: offline Work is standalone and uses the canonical workspace and existing volume name'
canonical_alpha=$(realpath -e -- "$alpha")
digest=$(printf '%s' "$canonical_alpha" | sha256sum)
: > "$STUB_LOG"
"$BACKEND" work "$alpha" >/dev/null
assert_contains 'podman args=--remote=false ps -a --filter' "$STUB_LOG"
assert_not_contains 'podman args=ps --remote=false' "$STUB_LOG"
assert_eq "$beta" "$(<"$XDG_STATE_HOME/pi-sandbox/active-workspace")" 'Strict selection after offline Work'
assert_contains "workspace=$canonical_alpha" "$STUB_LOG"
assert_contains "-p pi-work-${digest:0:24} -f $REPO_ROOT/compose/work.yml" "$STUB_LOG"
assert_not_contains 'compose/base.yml' "$STUB_LOG"
assert_contains 'up --no-start --no-build --no-recreate' "$STUB_LOG"
assert_contains 'HostConfig.NetworkMode' "$STUB_LOG"
assert_contains 'podman args=--remote=false start 0123456789ab' "$STUB_LOG"
assert_contains 'podman args=--remote=false exec -i 0123456789ab zsh' "$STUB_LOG"
assert_contains 'podman args=--remote=false rm -f 0123456789ab' "$STUB_LOG"
assert_not_contains 'volume rm' "$STUB_LOG"

printf '%s\n' 'test: offline Work preserves command arguments and exit status; no Strict state is created'
: > "$STUB_LOG"
status=0
PI_SANDBOX_ACTIVE_WORKSPACE_FILE="$TEST_ROOT/no-strict-selection" STUB_EXEC_STATUS=42 \
  "$BACKEND" work "$alpha" printf '%s\n' 'two words' >/dev/null || status=$?
assert_eq 42 "$status" 'Work command exit status'
assert_contains 'two\ words' "$STUB_LOG"
assert_contains 'podman args=--remote=false rm -f 0123456789ab' "$STUB_LOG"
[[ ! -e $TEST_ROOT/no-strict-selection ]] || fail 'Work created a Strict selection'

printf '%s\n' 'test: offline Work cannot start a container without verified network isolation'
: > "$STUB_LOG"
if STUB_WORK_NETWORK=pasta "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work accepted a networked offline container'
fi
assert_contains 'Offline network isolation was not applied' "$TEST_ROOT/rejected"
assert_not_contains 'podman args=--remote=false start' "$STUB_LOG"
assert_not_contains 'podman args=--remote=false exec' "$STUB_LOG"
assert_contains 'podman args=--remote=false rm -f 0123456789ab' "$STUB_LOG"
: > "$STUB_LOG"
if STUB_ROOTLESS=false "$BACKEND" work "$alpha" >/dev/null 2>&1; then
  fail 'Work accepted rootful Podman'
fi
assert_not_contains 'up --no-start' "$STUB_LOG"

printf '%s\n' 'test: offline Work does not take over an existing container'
: > "$STUB_LOG"
touch "$STUB_WORK_CREATED"
if "$BACKEND" work "$alpha" >/dev/null 2>&1; then
  fail 'Work took over an existing container'
fi
assert_not_contains 'up --no-start' "$STUB_LOG"
assert_not_contains 'rm -f' "$STUB_LOG"
rm -f "$STUB_WORK_CREATED"

printf '%s\n' 'test: Work Online only delegates to the trusted installed launcher'
# Rebase the hard-coded install path in a test copy. Never touch or run any
# real host launcher, and do not provide a production path override.
install_path=/usr/local/libexec/pi-work-online
launcher="$TEST_ROOT/installed/pi-work-online"
test_backend="$TEST_ROOT/online-backend.sh"
backend_source=$(<"$BACKEND")
[[ $backend_source == *"$install_path"* ]] || fail 'fixed launcher path missing'
printf '%s\n' "${backend_source//"$install_path"/"$launcher"}" > "$test_backend"
mkdir -p "$(dirname "$launcher")"
cat > "$TEST_ROOT/bin/pi-work-online" <<'STUB'
#!/bin/bash
printf 'launcher %q ' "$@" >> "$STUB_LOG"
exit 41
STUB
chmod +x "$TEST_ROOT/bin/pi-work-online"
: > "$STUB_LOG"
if bash "$test_backend" work online "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work Online succeeded with no installed launcher'
fi
assert_contains 'Work Online launcher not installed' "$TEST_ROOT/rejected"
assert_eq '' "$(<"$STUB_LOG")" 'missing launcher did not fall back to PATH, Compose or Podman'

cp "$TEST_ROOT/bin/pi-work-online" "$launcher"
cat > "$TEST_ROOT/bin/stat" <<'STUB'
#!/bin/bash
printf '%s\n' "${STUB_PATH_METADATA:-0 755}"
STUB
chmod +x "$TEST_ROOT/bin/stat"
if STUB_PATH_METADATA='0 775' bash "$test_backend" work online "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work Online accepted a writable launcher path'
fi
assert_contains 'Untrusted Work Online launcher path' "$TEST_ROOT/rejected"
assert_eq '' "$(<"$STUB_LOG")" 'untrusted launcher was not executed'
rm -f "$launcher"
ln -s "$TEST_ROOT/bin/pi-work-online" "$launcher"
if bash "$test_backend" work online "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work Online followed a symlink at the install path'
fi
assert_contains 'Untrusted Work Online launcher path' "$TEST_ROOT/rejected"
assert_eq '' "$(<"$STUB_LOG")" 'symlinked launcher was not executed'
rm -f "$launcher"
cp "$TEST_ROOT/bin/pi-work-online" "$launcher"
status=0
bash "$test_backend" work online "$alpha" printf 'two words' || status=$?
assert_eq 41 "$status" 'installed launcher exit status'
assert_contains "launcher $canonical_alpha launcher printf launcher two\ words" "$STUB_LOG"
assert_eq "$beta" "$(<"$XDG_STATE_HOME/pi-sandbox/active-workspace")" 'Strict selection after Work Online'

if command -v fish >/dev/null; then
  printf '%s\n' 'test: the Fish Work picker dispatches without selecting a Strict workspace'
  export PI_SANDBOX_ROOT="$TEST_ROOT/fish-backend" PICKED_WORKSPACE="$TEST_ROOT/project with spaces"
  mkdir -p "$PI_SANDBOX_ROOT/scripts"
  cat > "$PI_SANDBOX_ROOT/scripts/sandbox.sh" <<'STUB'
#!/bin/bash
if [[ "$*" == 'workspace list --plain' ]]; then
  printf '%s\n' "$PICKED_WORKSPACE"
else
  printf '%q ' "$@" >> "$STUB_LOG"
  printf '\n' >> "$STUB_LOG"
fi
STUB
  cat > "$TEST_ROOT/bin/fzf" <<'STUB'
#!/bin/bash
head -n 1
STUB
  chmod +x "$PI_SANDBOX_ROOT/scripts/sandbox.sh" "$TEST_ROOT/bin/fzf"
  : > "$STUB_LOG"
  fish --no-config -c 'source "$argv[1]"; sandbox work; and sandbox work online; and sandbox work /explicit pi' \
    "$REPO_ROOT/scripts/sandbox.fish"
  selected=$(printf '%q' "$PICKED_WORKSPACE")
  assert_contains "work $selected" "$STUB_LOG"
  assert_contains "work online $selected" "$STUB_LOG"
  assert_contains 'work /explicit pi' "$STUB_LOG"
  assert_not_contains 'workspace use' "$STUB_LOG"

  printf '%s\n' 'test: Fish completes the Work command, explicit online mode and workspace directories'
  cd "$REPO_ROOT"
  fish --no-config -c 'source scripts/sandbox.fish; complete -C "sandbox wo"; complete -C "sandbox work on"; complete -C "sandbox work online docs/ad"' \
    > "$TEST_ROOT/completions"
  assert_contains 'work' "$TEST_ROOT/completions"
  assert_contains $'online\tOpen Work with public IPv4' "$TEST_ROOT/completions"
  assert_contains 'docs/adr/' "$TEST_ROOT/completions"
else
  printf '%s\n' 'skip: Fish Work picker and completion checks (fish not installed)'
fi

printf '%s\n' 'All sandbox backend tests passed.'
