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
export STUB_LOG="$TEST_ROOT/commands.log" STUB_GRAPHROOT="$TEST_ROOT/graphroot"
mkdir -p "$STUB_GRAPHROOT"
export STUB_WORK_CREATED="$TEST_ROOT/work-container"
export STUB_STATE_VOLUME="$TEST_ROOT/work-pi-state" STUB_MOUNT_FIXTURE="$REPO_ROOT/tests/work_mount_fixture.py"
mkdir -p "$HOME" "$TEST_ROOT/bin" "$TEST_ROOT/data/projects/alpha" "$TEST_ROOT/data/projects/beta" "$STUB_STATE_VOLUME"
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
if [[ $arguments == *' up -d '* && -n ${STUB_STRICT_RESTARTED:-} ]]; then
  while [[ $# -gt 1 ]]; do
    if [[ $1 == -f && $2 == */verified-agent.yml ]]; then
      grep -Fx "    image: localhost/pi-agent:${TAG:-local}" "$2" >/dev/null &&
        grep -Fx '    pull_policy: never' "$2" >/dev/null || exit 17
      touch "$STUB_STRICT_RESTARTED"
      exit 0
    fi
    shift
  done
  exit 17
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
while [[ ${1:-} == --default-mounts-file=* || ${1:-} == --hooks-dir=* ]]; do shift; done
case "${1:-}" in
  ps)
    if [[ ${2:-} == --remote=false ]]; then
      printf 'Error: unknown flag: --remote\n' >&2
      exit 125
    fi
    [[ $local_mode == 1 ]] || { printf 'Expected explicit local Podman\n' >&2; exit 125; }
    [[ ${2:-} != --no-trunc ]] || exit 0 # no other running sandboxes
    if [[ -f $STUB_WORK_CREATED ]]; then
      printf '%s\n' 0123456789ab
    fi
    ;;
  info)
    if [[ $* == *'.Store.GraphRoot'* ]]; then
      printf '%s\n' "$STUB_GRAPHROOT"
    else
      printf '%s\n' "${STUB_ROOTLESS:-true}"
    fi
    ;;
  build)
    if [[ -n ${STUB_PAUSE_BUILD:-} ]]; then
      touch "$STUB_PAUSE_BUILD.ready"
      read -r _ < "$STUB_PAUSE_BUILD"
    fi
    [[ -n ${STUB_UPDATE_STORE:-} ]] || exit 0
    [[ ${STUB_BUILD_FAILURE:-0} == 0 ]] || exit 42
    while [[ $# -gt 1 ]]; do
      case $1 in
        --iidfile) printf 'sha256:%s\n' "$STUB_CANDIDATE_ID" > "$2"; shift ;;
        -t) printf '%s\n' "$STUB_OLD_ID" > "$STUB_UPDATE_STORE/${2#localhost/}"; shift ;;
      esac
      shift
    done
    ;;
  create)
    [[ -n ${STUB_UPDATE_STORE:-} && $local_mode == 1 ]] || exit 17
    while [[ $# -gt 1 ]]; do
      if [[ $1 == --cidfile ]]; then
        printf '%s\n' "$STUB_PROBE_ID" > "$2"
        break
      fi
      shift
    done
    printf '%s\n' "$STUB_PROBE_ID"
    ;;
  start)
    if [[ ${2:-} == --attach ]]; then
      if [[ -n ${STUB_MOVE_ACTIVE_ON_PROBE:-} ]]; then
        printf '%s\n' "$STUB_MOVE_ACTIVE_ON_PROBE" > "$STUB_UPDATE_STORE/pi-agent:local"
      fi
      printf '%s\n' "${STUB_CLI_VERSION:-1.12.3}"
      exit "${STUB_PROBE_FAILURE:-0}"
    fi
    ;;
  tag)
    [[ -n ${STUB_UPDATE_STORE:-} && $local_mode == 1 ]] || exit 17
    target=${3#localhost/}
    image_id=${2#sha256:}
    if [[ $target == pi-agent:* && ${STUB_ACTIVATION_DRIFT:-0} == 1 ]]; then
      image_id=$STUB_OLD_ID
    fi
    printf '%s\n' "$image_id" > "$STUB_UPDATE_STORE/$target"
    ;;
  volume) printf '%s\n' "$STUB_STATE_VOLUME" ;;
  exec)
    if [[ ${2:-} == --workdir && ${5:-} == /bin/sh ]]; then
      exec python3 -IB "$STUB_MOUNT_FIXTURE" "$WORKSPACE_ROOT" "$STUB_STATE_VOLUME" "$HOME" \
        "${STUB_SHARED_MOUNTS:-0}" "${STUB_EFFECTIVE_DRIFT:-}"
    fi
    exit "${STUB_EXEC_STATUS:-0}"
    ;;
  rm)
    [[ ${2:-} == --ignore ]] || rm -f "$STUB_WORK_CREATED"
    ;;
  container)
    if [[ $* == *'HostConfig.NetworkMode'* ]]; then
      printf '%s\n' "${STUB_PROBE_ISOLATION:-none 0 false}"
    elif [[ $* == *'.State.Running'* ]]; then
      image_id=$STUB_STRICT_ID
      if [[ -f $STUB_STRICT_RESTARTED ]]; then
        image_id=${STUB_RESTART_IMAGE_ID:-$(<"$STUB_UPDATE_STORE/pi-agent:local")}
      fi
      printf '%s %s sha256:%s\n' "${STUB_STRICT_RUNNING:-true}" "${STUB_STRICT_IMAGE:-localhost/pi-agent:local}" "$image_id"
    fi
    ;;
  inspect)
    if [[ $* == *'HostConfig.NetworkMode'* ]]; then
      printf '%s\n' "${STUB_WORK_NETWORK:-none}"
    elif [[ $* == *'.Mounts'* ]]; then
      mount_row() {
        printf '%s %s %s %s\n' "$(hex "$1")" "$(hex "$2")" "$3" "$(hex "$4")"
      }
      hex() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
      mount_row bind /workspace true "$WORKSPACE_ROOT"
      mount_row volume /home/dev/.pi true "pi-work-$WORKSPACE_ID-pi-state"
      if [[ ${STUB_SHARED_MOUNTS:-0} == 1 ]]; then
        base="$HOME/.local/share/pi"
        mount_row bind /home/dev/.agents/skills/karpathy false "$base/skills/karpathy-skills/skills"
        mount_row bind /home/dev/.agents/skills/mattpocock "${STUB_SKILLS_RW:-false}" "${STUB_SKILLS_SOURCE:-$base/skills/mattpocock-skills/skills}"
        mount_row bind /home/dev/.pi/agent/APPEND_SYSTEM.md false "$base/agent/APPEND_SYSTEM.md"
      fi
      if [[ ${STUB_EXTRA_MOUNT:-0} == 1 ]]; then
        mount_row bind /unexpected false /unexpected-source
      fi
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
    if [[ -z ${STUB_UPDATE_STORE:-} ]]; then
      [[ ${2:-} == exists && ${STUB_IMAGE_EXISTS:-0} == 1 ]]
      exit $?
    fi
    reference=${*: -1}
    if [[ $2 == exists ]]; then
      [[ $reference != "${STUB_STORAGE_ERROR:-}" ]] || exit 125
      [[ -f $STUB_UPDATE_STORE/${reference#localhost/} ]]
    elif [[ $* == *'pi-version'* ]]; then
      if [[ ${reference#sha256:} == "$STUB_CANDIDATE_ID" ]]; then
        printf '%s\n' "${STUB_CANDIDATE_VERSION:-1.12.3}"
      else
        printf '%s\n' 1.10.0
      fi
    else
      printf 'sha256:%s\n' "$(<"$STUB_UPDATE_STORE/${reference#localhost/}")"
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

printf '%s\n' 'test: rebuild-no-cache still forwards build options and recreates Strict without confirmation'
: > "$STUB_LOG"
STUB_IMAGE_EXISTS=1 "$BACKEND" rebuild-no-cache pi --pull >/dev/null
assert_contains 'build --no-cache --pull' "$STUB_LOG"
assert_contains ' down ' "$STUB_LOG"
assert_contains ' up -d ' "$STUB_LOG"

printf '%s\n' 'test: Pi update verifies an isolated candidate before switching the image tag'
(
  export STUB_UPDATE_STORE="$TEST_ROOT/images"
  export STUB_OLD_ID=$(printf 'a%.0s' {1..64}) STUB_CANDIDATE_ID=$(printf 'b%.0s' {1..64}) STUB_PROBE_ID=$(printf 'c%.0s' {1..64})
  mkdir -p "$STUB_UPDATE_STORE"
  printf '%s\n' "$STUB_OLD_ID" > "$STUB_UPDATE_STORE/pi-agent:local"
  touch "$STUB_UPDATE_STORE/agent-sandbox-base:local"
  : > "$STUB_LOG"
  PI_VERSION=9.9.9 "$BACKEND" update pi 1.12.3 </dev/null > "$TEST_ROOT/update.out"
  assert_eq "$STUB_CANDIDATE_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" 'installed candidate ID'
  assert_eq "$STUB_OLD_ID" "$(<"$STUB_UPDATE_STORE/pi-agent-rollback:$STUB_OLD_ID")" 'retained previous image'
  assert_contains 'PI_VERSION=1.12.3' "$STUB_LOG"
  assert_not_contains 'PI_VERSION=9.9.9' "$STUB_LOG"
  assert_not_contains '--no-cache' "$STUB_LOG"
  assert_not_contains 'images/base' "$STUB_LOG"
  assert_not_contains 'images/proxy' "$STUB_LOG"
  for option in --network=none --http-proxy=false --env-host=false --cap-drop=ALL --security-opt=no-new-privileges \
      --image-volume=ignore --read-only --default-mounts-file=/dev/null; do
    assert_contains "$option" "$STUB_LOG"
  done
  assert_contains "start --attach $STUB_PROBE_ID" "$STUB_LOG"
  assert_not_contains ' down ' "$STUB_LOG"
  assert_not_contains ' up -d ' "$STUB_LOG"
  assert_contains 'Dockerfile default: 1.10.0' "$TEST_ROOT/update.out"
  assert_contains 'Installed Pi 1.12.3' "$TEST_ROOT/update.out"
  assert_contains 'Installed version differs from the Dockerfile default' "$TEST_ROOT/update.out"
  grep -E -- '--default-mounts-file=/dev/null .*start --attach ' "$STUB_LOG" >/dev/null || \
    fail 'candidate startup did not suppress default mounts and hooks'

  printf '%s\n' 'test: invalid version, probe failure and rollback collision never replace the active tag'
  : > "$STUB_LOG"
  for invalid in latest '1.*' '^1.12.3' v1.12.3 01.12.3 1.12.3-beta; do
    if "$BACKEND" update pi "$invalid" >/dev/null 2>&1; then fail "accepted version $invalid"; fi
  done
  assert_eq '' "$(<"$STUB_LOG")" 'invalid versions did not touch Podman'
  printf '%s\n' "$STUB_OLD_ID" > "$STUB_UPDATE_STORE/pi-agent:local"
  for envarg in 'STUB_ROOTLESS=false' 'STUB_BUILD_FAILURE=1' 'STUB_CANDIDATE_VERSION=1.12.4' 'STUB_CLI_VERSION=1.12.4' 'STUB_PROBE_FAILURE=42' \
    'STUB_PROBE_ISOLATION=none 1 false' 'STUB_PROBE_ISOLATION=pasta 0 false' 'STUB_PROBE_ISOLATION=none 0 true' \
    'STUB_STORAGE_ERROR=localhost/pi-agent:local'; do
    : > "$STUB_LOG"
    if env "$envarg" "$BACKEND" update pi 1.12.3 > "$TEST_ROOT/update.failed" 2>&1; then fail "update accepted $envarg"; fi
    assert_eq "$STUB_OLD_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" "active tag after $envarg"
    assert_not_contains ' tag ' "$STUB_LOG"
    assert_not_contains ' down ' "$STUB_LOG"
    if [[ $envarg == STUB_PROBE_ISOLATION=* || $envarg == STUB_CANDIDATE_VERSION=* ]]; then
      assert_not_contains ' start --attach ' "$STUB_LOG"
    fi
  done
  rollback_tag="pi-agent-rollback:$STUB_OLD_ID"
  printf '%s\n' "$STUB_CANDIDATE_ID" > "$STUB_UPDATE_STORE/$rollback_tag"
  if "$BACKEND" update pi 1.12.3 > "$TEST_ROOT/update.collision" 2>&1; then fail 'overwrote a rollback tag collision'; fi
  assert_contains 'Image tag collision:' "$TEST_ROOT/update.collision"
  assert_eq "$STUB_OLD_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" 'active tag after collision'
  assert_eq "$STUB_CANDIDATE_ID" "$(<"$STUB_UPDATE_STORE/$rollback_tag")" 'tag collision left intact'
  printf '%s\n' "$STUB_OLD_ID" > "$STUB_UPDATE_STORE/$rollback_tag"

  printf '%s\n' 'test: the update does not overwrite an external tag change observed before activation'
  if STUB_MOVE_ACTIVE_ON_PROBE="$STUB_PROBE_ID" "$BACKEND" update pi 1.12.3 > "$TEST_ROOT/update.changed" 2>&1; then
    fail 'update did not reject an external tag change'
  fi
  assert_contains 'Image tag changed during update:' "$TEST_ROOT/update.changed"
  assert_eq "$STUB_PROBE_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" 'external tag left intact'
  printf '%s\n' "$STUB_OLD_ID" > "$STUB_UPDATE_STORE/pi-agent:local"

  printf '%s\n' 'test: update supports a missing tagged base and agent; activation checks the real ID'
  if STUB_ACTIVATION_DRIFT=1 "$BACKEND" update pi 1.12.3 > "$TEST_ROOT/update.drift" 2>&1; then fail 'wrong activated ID was accepted'; fi
  assert_contains 'Activated image ID does not match' "$TEST_ROOT/update.drift"
  assert_eq "$STUB_OLD_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" 'unchanged active tag after rejected activation'
  : > "$STUB_LOG"
  if TAG=preview STUB_BUILD_FAILURE=1 "$BACKEND" update pi 1.12.3 > "$TEST_ROOT/update.base-failed" 2>&1; then
    fail 'a failed base build was accepted'
  fi
  [[ ! -e $STUB_UPDATE_STORE/pi-agent:preview ]] || fail 'a failed first install created an active tag'
  assert_not_contains '--iidfile' "$STUB_LOG"
  TAG=preview "$BACKEND" update pi 1.12.3 > "$TEST_ROOT/update.fresh"
  assert_eq "$STUB_CANDIDATE_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:preview")" 'fresh tag installed after build and verification'
  assert_eq "$STUB_OLD_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" 'custom TAG did not change Work image'
  assert_contains 'images/base' "$STUB_LOG"
  assert_contains 'No existing localhost/pi-agent:preview' "$TEST_ROOT/update.fresh"
  assert_contains 'Base image not found; building localhost/agent-sandbox-base:preview first.' "$TEST_ROOT/update.fresh"
  assert_not_contains 'Rollback image' "$TEST_ROOT/update.fresh"
  "$BACKEND" update pi 1.12.3 >/dev/null

  printf '%s\n' 'test: separate checkouts share the lock for the same image store'
  second_checkout="$TEST_ROOT/second-checkout"
  mkdir -p "$second_checkout/images/agents"
  cp -R "$REPO_ROOT/scripts" "$second_checkout/"
  cp -R "$REPO_ROOT/images/agents/pi" "$second_checkout/images/agents/"
  second_backend="$second_checkout/scripts/sandbox.sh"
  mkfifo "$TEST_ROOT/build-gate"
  exec {gate}<> "$TEST_ROOT/build-gate"
  : > "$STUB_LOG"
  STUB_PAUSE_BUILD="$TEST_ROOT/build-gate" "$BACKEND" build base > /dev/null &
  build_pid=$!
  for ((attempt=0; attempt<100; attempt++)); do
    [[ ! -e $TEST_ROOT/build-gate.ready ]] || break
    sleep .02
  done
  update_status=0 cleanup_status=0
  (
    cd "$second_checkout"
    TAG=preview XDG_STATE_HOME="$TEST_ROOT/second-state" "$second_backend" update pi 1.12.3
  ) > "$TEST_ROOT/update.busy" 2>&1 || update_status=$?
  XDG_STATE_HOME="$TEST_ROOT/second-state" "$second_backend" cleanup > "$TEST_ROOT/cleanup.busy" 2>&1 || cleanup_status=$?
  printf 'continue\n' >&"$gate"
  wait "$build_pid"
  exec {gate}>&-
  assert_eq 75 "$update_status" 'update in the second checkout rejected a busy store'
  assert_eq 75 "$cleanup_status" 'cleanup in the second checkout rejected a busy store'
  assert_contains 'Another sandbox image operation' "$TEST_ROOT/update.busy"
  assert_contains 'Another sandbox image operation' "$TEST_ROOT/cleanup.busy"
  assert_not_contains '--iidfile' "$STUB_LOG"
  assert_not_contains 'image prune' "$STUB_LOG"
  TAG=preview "$second_backend" update pi 1.12.3 >/dev/null

  if command -v script >/dev/null; then
    printf '%s\n' 'test: only an explicit terminal confirmation restarts Strict; Work remains running'
    export STUB_RUNTIME_RUNNING=1 STUB_STRICT_RESTARTED="$TEST_ROOT/strict-restarted"
    export STUB_STRICT_ID=$(printf 'd%.0s' {1..64})
    touch "$STUB_WORK_CREATED"
    : > "$STUB_LOG"
    "$BACKEND" update pi 1.12.3 <<< yes > "$TEST_ROOT/update.out"
    script -qec "'$BACKEND' update pi 1.12.3" /dev/null <<< no > "$TEST_ROOT/update.declined"
    assert_contains 'Restart Strict now?' "$TEST_ROOT/update.declined"
    script -qec "'$BACKEND' update pi 1.12.3" /dev/null < /dev/null > "$TEST_ROOT/update.eof"
    STUB_STRICT_RUNNING=false script -qec "'$BACKEND' update pi 1.12.3" /dev/null <<< yes > "$TEST_ROOT/update.stopped"
    STUB_STRICT_IMAGE=localhost/pi-agent:other script -qec "'$BACKEND' update pi 1.12.3" /dev/null <<< yes > "$TEST_ROOT/update.other"
    assert_not_contains 'Restart Strict now?' "$TEST_ROOT/update.stopped"
    assert_not_contains 'Restart Strict now?' "$TEST_ROOT/update.other"
    assert_not_contains ' down ' "$STUB_LOG"
    assert_not_contains ' up -d ' "$STUB_LOG"
    : > "$STUB_LOG"
    script -qec "'$BACKEND' update pi 1.12.3" /dev/null <<< yes > "$TEST_ROOT/update.accepted"
    assert_contains ' down ' "$STUB_LOG"
    assert_contains ' up -d --no-build ' "$STUB_LOG"
    assert_contains '-p pi-sandbox-build' "$STUB_LOG"
    assert_contains '/verified-agent.yml up -d --no-build ' "$STUB_LOG"
    assert_contains 'Strict is running the verified Pi image' "$TEST_ROOT/update.accepted"
    assert_contains 'policy: OK' "$TEST_ROOT/update.accepted"
    assert_eq "$STUB_STRICT_ID" "$(<"$STUB_UPDATE_STORE/pi-agent-rollback:$STUB_STRICT_ID")" 'retained Strict image that predates the former active tag'
    assert_eq "$alpha" "$(<"$XDG_STATE_HOME/pi-sandbox/active-workspace")" 'Strict workspace unchanged'
    assert_not_contains 'compose/work.yml' "$STUB_LOG"
    assert_not_contains 'volume rm' "$STUB_LOG"
    rm -f "$STUB_STRICT_RESTARTED"
    if STUB_RESTART_IMAGE_ID="$STUB_OLD_ID" script -qec "'$BACKEND' update pi 1.12.3" /dev/null <<< yes > "$TEST_ROOT/update.strict-drift"; then
      fail 'wrong restarted Strict image ID was accepted'
    fi
    assert_contains 'Strict is not running the verified Pi image' "$TEST_ROOT/update.strict-drift"
    assert_eq "$STUB_CANDIDATE_ID" "$(<"$STUB_UPDATE_STORE/pi-agent:local")" 'verified tag remains installed after Strict restart failure'
    [[ -f $STUB_WORK_CREATED ]] || fail 'Work container was interrupted'
    rm -f "$STUB_WORK_CREATED"
  else
    printf '%s\n' 'skip: terminal confirmation checks (script not installed)'
  fi
)

printf '%s\n' 'test: legacy external workspace is imported only when state is absent'
rm -f "$XDG_STATE_HOME/pi-sandbox/active-workspace"
printf 'WORKSPACE_ROOT=%s\n' "$beta" > "$PI_SANDBOX_ENV_FILE"
assert_eq "$beta" "$("$BACKEND" workspace current)" 'legacy workspace import'

printf '%s\n' 'test: removing the active workspace is rejected'
if "$BACKEND" workspace remove "$beta" >/dev/null 2>&1; then
  fail 'active workspace removal unexpectedly succeeded'
fi

printf '%s\n' 'test: offline Work is standalone and ignores the Work Online skill directory'
owned="$HOME/.config/pi-sandbox/work-online-skills"
mkdir -p "$owned/example"
touch "$owned/example/SKILL.md"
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
assert_not_contains 'work.shared-resources.yml' "$STUB_LOG"
assert_not_contains 'work-online-skills' "$STUB_LOG"

printf '%s\n' 'test: offline Work opt-in adds only the three shared read-only mounts'
marker="$HOME/.config/pi-sandbox/work-shared-resources"
base="$HOME/.local/share/pi"
karpathy="$base/skills/karpathy-skills/skills"
matt="$base/skills/mattpocock-skills/skills"
mkdir -p "$(dirname "$marker")" "$karpathy/guidelines" "$matt/review" "$base/agent"
touch "$marker" "$karpathy/guidelines/SKILL.md" "$matt/review/SKILL.md"
: > "$STUB_LOG"
if STUB_SHARED_MOUNTS=1 "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'enabled resources silently started without the baseline'
fi
assert_contains 'APPEND_SYSTEM.md' "$TEST_ROOT/rejected"
assert_not_contains 'up --no-start' "$STUB_LOG"
touch "$base/agent/APPEND_SYSTEM.md"
STUB_SHARED_MOUNTS=1 "$BACKEND" work "$alpha" >/dev/null
assert_contains "-f $REPO_ROOT/compose/work.shared-resources.yml" "$STUB_LOG"
assert_not_contains 'work-online-skills' "$STUB_LOG"
assert_contains 'podman args=--remote=false start' "$STUB_LOG"
: > "$STUB_LOG"
if STUB_SHARED_MOUNTS=1 STUB_WORK_NETWORK=pasta "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'enabled resources weakened offline network isolation'
fi
assert_contains 'Offline network isolation was not applied' "$TEST_ROOT/rejected"
assert_not_contains 'podman args=--remote=false start' "$STUB_LOG"

printf '%s\n' 'test: offline Work refuses to start if sorting the mount list fails'
: > "$STUB_LOG"
sort() { return 1; }
export -f sort
if STUB_SHARED_MOUNTS=1 "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work started after failing to sort the mount list'
fi
unset -f sort
assert_not_contains 'podman args=--remote=false start' "$STUB_LOG"

printf '%s\n' 'test: offline Work rejects an incomplete, altered or additional mount'
for bad_case in STUB_SHARED_MOUNTS=0 STUB_SKILLS_RW=true STUB_SKILLS_SOURCE=/wrong STUB_EXTRA_MOUNT=1; do
  : > "$STUB_LOG"
  if env STUB_SHARED_MOUNTS=1 "$bad_case" "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
    fail "Work accepted unexpected mounts ($bad_case)"
  fi
  assert_contains 'Unexpected Offline Work mounts' "$TEST_ROOT/rejected"
  assert_not_contains 'podman args=--remote=false start' "$STUB_LOG"
  assert_contains 'podman args=--remote=false rm -f' "$STUB_LOG"
done

printf '%s\n' 'test: offline Work rejects Git metadata, symlinks and overlapping workspaces when enabled'
for bad_entry in .git symlink fifo; do
  case $bad_entry in
    .git) mkdir "$matt/$bad_entry" ;;
    symlink) ln -s "$base/agent" "$matt/$bad_entry" ;;
    fifo) mkfifo "$matt/$bad_entry" ;;
  esac
  : > "$STUB_LOG"
  if STUB_SHARED_MOUNTS=1 "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
    fail "Work shared an invalid skill entry ($bad_entry)"
  fi
  assert_contains 'Invalid shared skill entry' "$TEST_ROOT/rejected"
  assert_not_contains 'up --no-start' "$STUB_LOG"
  rm -rf -- "$matt/$bad_entry"
done
if STUB_SHARED_MOUNTS=1 "$BACKEND" work "$base" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work mounted shared Pi resources via the writable workspace'
fi
assert_contains 'overlaps' "$TEST_ROOT/rejected"
printf '%s\n' 'test: Strict cannot start with a writable shared resource in its workspace'
printf '%s\n' "$base" > "$TEST_ROOT/overlapping-strict"
: > "$STUB_LOG"
if PI_SANDBOX_ACTIVE_WORKSPACE_FILE="$TEST_ROOT/overlapping-strict" "$BACKEND" start >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Strict started with a writable workspace overlapping shared resources'
fi
assert_contains 'Workspace overlaps shared-resource' "$TEST_ROOT/rejected"
assert_not_contains 'up -d' "$STUB_LOG"

printf '%s\n' 'test: kernel mount drift stops Offline Work before the user command'
for drift in rw inode nested extra; do
  : > "$STUB_LOG"
  if STUB_SHARED_MOUNTS=1 STUB_EFFECTIVE_DRIFT="$drift" "$BACKEND" work "$alpha" true >"$TEST_ROOT/rejected" 2>&1; then
    fail "Work accepted incorrect kernel mount ($drift)"
  fi
  assert_contains 'Unexpected' "$TEST_ROOT/rejected"
  assert_not_contains 'exec -i' "$STUB_LOG"
  assert_contains 'podman args=--remote=false rm -f' "$STUB_LOG"
done
rm "$marker"
ln -s "$base/agent/APPEND_SYSTEM.md" "$marker"
if "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work accepted a symlink marker'
fi
assert_contains 'Invalid Work shared-resource marker' "$TEST_ROOT/rejected"
rm "$marker"
printf '%s\n' 'test: Strict and Offline Work still protect the marker directory without opting in'
for mode in work start; do
  printf '%s\n' "$owned" > "$TEST_ROOT/overlapping-strict"
  args=("$mode")
  if [[ $mode == work ]]; then args+=("$owned"); fi
  if PI_SANDBOX_ACTIVE_WORKSPACE_FILE="$TEST_ROOT/overlapping-strict" "$BACKEND" "${args[@]}" >"$TEST_ROOT/rejected" 2>&1; then
    fail "$mode accepted a writable alias of the Work Online skill directory"
  fi
  assert_contains 'Workspace overlaps shared-resource' "$TEST_ROOT/rejected"
done
rm "$owned/example/SKILL.md"
rmdir "$owned/example" "$owned"
printf '%s\n' 'test: offline Work distinguishes an invalid marker path from opt-out'
rmdir "$(dirname "$marker")"
touch "$(dirname "$marker")"
: > "$STUB_LOG"
if "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work silently ignored an invalid marker path'
fi
assert_not_contains 'up --no-start' "$STUB_LOG"
rm "$(dirname "$marker")"
: > "$STUB_LOG"
if STUB_SHARED_MOUNTS=1 "$BACKEND" work "$alpha" >"$TEST_ROOT/rejected" 2>&1; then
  fail 'Work accepted shared mounts after opt-out'
fi
assert_contains 'Unexpected Offline Work mounts' "$TEST_ROOT/rejected"
assert_not_contains 'podman args=--remote=false start' "$STUB_LOG"
"$BACKEND" work "$alpha" >/dev/null
assert_not_contains 'work.shared-resources.yml' "$STUB_LOG"
assert_contains 'podman args=--remote=false start' "$STUB_LOG"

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
  fish --no-config -c 'source "$argv[1]"; sandbox work; and sandbox work online; and sandbox work /explicit pi; and sandbox update pi 1.12.3' \
    "$REPO_ROOT/scripts/sandbox.fish"
  selected=$(printf '%q' "$PICKED_WORKSPACE")
  assert_contains "work $selected" "$STUB_LOG"
  assert_contains "work online $selected" "$STUB_LOG"
  assert_contains 'work /explicit pi' "$STUB_LOG"
  assert_contains 'update pi 1.12.3' "$STUB_LOG"
  assert_not_contains 'workspace use' "$STUB_LOG"

  printf '%s\n' 'test: Fish completes Work commands, workspace directories and Pi update'
  cd "$REPO_ROOT"
  fish --no-config -c 'source scripts/sandbox.fish; complete -C "sandbox wo"; complete -C "sandbox work on"; complete -C "sandbox work online docs/ad"; complete -C "sandbox upd"; complete -C "sandbox update p"' \
    > "$TEST_ROOT/completions"
  assert_contains 'work' "$TEST_ROOT/completions"
  assert_contains $'online\tOpen Work with public IPv4' "$TEST_ROOT/completions"
  assert_contains 'docs/adr/' "$TEST_ROOT/completions"
  assert_contains 'update' "$TEST_ROOT/completions"
  assert_contains $'pi\tUpdate the Pi agent image' "$TEST_ROOT/completions"
else
  printf '%s\n' 'skip: Fish Work picker and completion checks (fish not installed)'
fi

printf '%s\n' 'All sandbox backend tests passed.'
