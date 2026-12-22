#!/bin/bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SANDBOX_ROOT="$(dirname "$SCRIPT_DIR")"
PODMAN_COMPOSE="${PODMAN_COMPOSE:-podman-compose}"
PODMAN="${PODMAN:-podman}"

CONFIG_HOME="${XDG_CONFIG_HOME:-${HOME}/.config}"
STATE_HOME="${XDG_STATE_HOME:-${HOME}/.local/state}"
WORKSPACES_FILE="${PI_SANDBOX_WORKSPACES_FILE:-${CONFIG_HOME}/pi-sandbox/workspaces}"
ACTIVE_WORKSPACE_FILE="${PI_SANDBOX_ACTIVE_WORKSPACE_FILE:-${STATE_HOME}/pi-sandbox/active-workspace}"
LEGACY_ENV_FILE="${PI_SANDBOX_ENV_FILE:-${SANDBOX_ROOT}/.env}"

COMPOSE_OPTIONS=()
COMPOSE_FILES=(
  -f "$SANDBOX_ROOT/compose/base.yml"
  -f "$SANDBOX_ROOT/compose/agent.pi.yml"
  -f "$SANDBOX_ROOT/compose/user.agent.pi.override.yml"
  -f "$SANDBOX_ROOT/compose/user.override.yml"
)

usage() {
  cat <<'EOF'
Usage: sandbox.sh COMMAND [ARGUMENTS]

Workspace:
  workspace add PATH                Register a workspace
  workspace remove PATH             Remove an inactive workspace
  workspace list [--plain]          List registered workspaces
  workspace current                 Print the active workspace
  workspace use PATH                Register and select a workspace
  ws ...                            Alias for workspace

Work (does not select a Strict workspace):
  work PATH [COMMAND...]            Open an offline Work session
  work online PATH [COMMAND...]     Open Work Online via the installed host launcher
                                    In Fish, omit PATH to pick a registered workspace

Lifecycle:
  start, up                         Create or reconcile the selected runtime
  stop                              Stop containers without removing them
  down                              Remove runtime containers and network
  restart                           Recreate the runtime with current configuration
  recreate                          Force-recreate the runtime

Images:
  build [base|proxy|pi|all] [OPTS]  Build images only
  rebuild [TARGET] [OPTS]           Build, then recreate the runtime
  rebuild-no-cache [TARGET] [OPTS]  Rebuild without cache, then recreate
  update pi VERSION                Verify and install an exact Pi image version
  cleanup                           Remove dangling and legacy build artifacts

Operations:
  shell [COMMAND...]                Open zsh or run a command in the agent
  logs [SERVICE]                    Follow runtime logs
  proxy-logs                        Follow proxy logs
  proxy-reload                      Reload proxy policy with SIGHUP
  status, ps                        Show runtime status
  validate                          Run runtime smoke checks
  help                              Show this help
EOF
}

error() {
  printf 'Error: %s\n' "$*" >&2
}

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    error "Required command not found: $1"
    return 127
  fi
}

logical_absolute_path() {
  local path=${1:-}
  case "$path" in
    "~") path=$HOME ;;
    "~/"*) path="$HOME/${path#~/}" ;;
  esac
  if [[ $path != /* ]]; then
    path="$PWD/$path"
  fi
  realpath -ms -- "$path"
}

validate_workspace() {
  local logical
  logical=$(logical_absolute_path "$1") || return 1

  if [[ ! -d $logical ]]; then
    error "Workspace directory does not exist: $logical"
    return 1
  fi
  if [[ ! -r $logical || ! -x $logical ]]; then
    error "Workspace directory is not readable: $logical"
    return 1
  fi

  printf '%s\n' "$logical"
}

same_workspace() {
  local left=$1 right=$2
  [[ $left == "$right" ]] && return 0
  [[ -e $left && -e $right ]] || return 1
  [[ $(realpath -- "$left" 2>/dev/null) == $(realpath -- "$right" 2>/dev/null) ]]
}

registered_path_for() {
  local candidate=$1 registered
  [[ -f $WORKSPACES_FILE ]] || return 1
  while IFS= read -r registered || [[ -n $registered ]]; do
    [[ -n $registered ]] || continue
    if same_workspace "$candidate" "$registered"; then
      printf '%s\n' "$registered"
      return 0
    fi
  done < "$WORKSPACES_FILE"
  return 1
}

append_registration() {
  local workspace=$1
  mkdir -p "$(dirname "$WORKSPACES_FILE")" || return 1
  printf '%s\n' "$workspace" >> "$WORKSPACES_FILE"
}

ensure_registered() {
  local workspace=$1 existing
  if existing=$(registered_path_for "$workspace"); then
    printf '%s\n' "$existing"
    return 0
  fi
  append_registration "$workspace" || return 1
  printf 'Registered workspace: %s\n' "$workspace" >&2
  printf '%s\n' "$workspace"
}

read_active_raw() {
  [[ -f $ACTIVE_WORKSPACE_FILE ]] || return 1
  local active
  IFS= read -r active < "$ACTIVE_WORKSPACE_FILE" || true
  [[ -n $active ]] || return 1
  printf '%s\n' "$active"
}

write_active() {
  local workspace=$1 directory temporary
  directory=$(dirname "$ACTIVE_WORKSPACE_FILE")
  mkdir -p "$directory" || return 1
  temporary=$(mktemp "$directory/.active-workspace.XXXXXX") || return 1
  if ! printf '%s\n' "$workspace" > "$temporary" || ! mv -f "$temporary" "$ACTIVE_WORKSPACE_FILE"; then
    rm -f "$temporary"
    return 1
  fi
}

legacy_workspace_value() {
  [[ -f $LEGACY_ENV_FILE ]] || return 1
  local line value
  line=$(grep -E '^WORKSPACE_ROOT=' "$LEGACY_ENV_FILE" | tail -n 1) || return 1
  value=${line#WORKSPACE_ROOT=}
  value=${value%$'\r'}
  if [[ $value == \"*\" && $value == *\" ]]; then
    value=${value:1:${#value}-2}
  elif [[ $value == \'*\' && $value == *\' ]]; then
    value=${value:1:${#value}-2}
  fi
  [[ -n $value ]] || return 1
  printf '%s\n' "$value"
}

maybe_import_legacy_workspace() {
  local legacy validated registered
  legacy=$(legacy_workspace_value) || return 1
  validated=$(validate_workspace "$legacy") || return 1
  registered=$(ensure_registered "$validated") || return 1
  write_active "$registered" || return 1
  printf 'Imported active workspace from %s: %s\n' "$LEGACY_ENV_FILE" "$registered" >&2
}

active_workspace() {
  local active
  if ! active=$(read_active_raw); then
    maybe_import_legacy_workspace >/dev/null 2>&1 || true
    active=$(read_active_raw) || {
      error "No active workspace. Run: sandbox workspace use ~/Projects/<workspace>"
      return 1
    }
  fi
  validate_workspace "$active"
}

check_strict_workspace() {
  python3 -IB "$SCRIPT_DIR/work-online.py" --strict-workspace "$1"
}

compose() {
  local workspace=$1
  shift
  require_command "$PODMAN_COMPOSE" || return $?
  if [[ ${1:-} == up ]]; then
    check_strict_workspace "$workspace" || return $?
  fi
  (
    cd "$SANDBOX_ROOT" || exit 1
    env SANDBOX_ROOT="$SANDBOX_ROOT" WORKSPACE_ROOT="$workspace" \
      "$PODMAN_COMPOSE" "${COMPOSE_OPTIONS[@]}" "${COMPOSE_FILES[@]}" "$@"
  )
}

service_container_id() {
  local workspace=$1 service=$2 container_ids container_id label
  require_command "$PODMAN" || return $?
  container_ids=$(compose "$workspace" ps -q) || return 1

  for container_id in $container_ids; do
    label=$("$PODMAN" inspect --format '{{ index .Config.Labels "com.docker.compose.service" }}' "$container_id" 2>/dev/null || true)
    if [[ $label == "$service" ]]; then
      printf '%s\n' "$container_id"
      return 0
    fi

    label=$("$PODMAN" inspect --format '{{ index .Config.Labels "io.podman.compose.service" }}' "$container_id" 2>/dev/null || true)
    if [[ $label == "$service" ]]; then
      printf '%s\n' "$container_id"
      return 0
    fi
  done
  return 0
}

runtime_is_running() {
  local workspace=$1 container_id
  container_id=$(service_container_id "$workspace" agent 2>/dev/null) || return 1
  [[ -n $container_id ]]
}

workspace_add() {
  [[ $# -eq 1 ]] || { error 'Usage: sandbox workspace add PATH'; return 2; }
  local validated registered
  validated=$(validate_workspace "$1") || return 1
  if registered=$(registered_path_for "$validated"); then
    printf 'Workspace already registered: %s\n' "$registered"
    return 0
  fi
  append_registration "$validated" || return 1
  printf 'Registered workspace: %s\n' "$validated"
}

workspace_remove() {
  [[ $# -eq 1 ]] || { error 'Usage: sandbox workspace remove PATH'; return 2; }
  local candidate active registered found=0 temporary
  candidate=$(logical_absolute_path "$1") || return 1

  if active=$(read_active_raw 2>/dev/null) && same_workspace "$candidate" "$active"; then
    error "Cannot remove the active workspace: $active"
    error 'Select another workspace first.'
    return 1
  fi
  [[ -f $WORKSPACES_FILE ]] || { error "Workspace is not registered: $candidate"; return 1; }

  temporary=$(mktemp "$(dirname "$WORKSPACES_FILE")/.workspaces.XXXXXX") || return 1
  while IFS= read -r registered || [[ -n $registered ]]; do
    [[ -n $registered ]] || continue
    if same_workspace "$candidate" "$registered"; then
      found=1
      continue
    fi
    printf '%s\n' "$registered" >> "$temporary"
  done < "$WORKSPACES_FILE"

  if [[ $found -eq 0 ]]; then
    rm -f "$temporary"
    error "Workspace is not registered: $candidate"
    return 1
  fi
  mv -f "$temporary" "$WORKSPACES_FILE" || return 1
  printf 'Removed workspace: %s\n' "$candidate"
}

workspace_list() {
  local plain=0 active='' registered marker
  if [[ ${1:-} == --plain ]]; then
    plain=1
    shift
  fi
  [[ $# -eq 0 ]] || { error 'Usage: sandbox workspace list [--plain]'; return 2; }
  [[ -f $WORKSPACES_FILE ]] || return 0
  active=$(read_active_raw 2>/dev/null || true)
  while IFS= read -r registered || [[ -n $registered ]]; do
    [[ -n $registered ]] || continue
    if [[ $plain -eq 1 ]]; then
      printf '%s\n' "$registered"
    else
      marker=' '
      [[ -n $active ]] && same_workspace "$registered" "$active" && marker='*'
      printf '%s %s\n' "$marker" "$registered"
    fi
  done < "$WORKSPACES_FILE"
}

workspace_current() {
  [[ $# -eq 0 ]] || { error 'Usage: sandbox workspace current'; return 2; }
  active_workspace
}

workspace_use() {
  [[ $# -eq 1 ]] || { error 'Usage: sandbox workspace use PATH'; return 2; }
  local validated target previous='' running=0 result rollback_result
  validated=$(validate_workspace "$1") || return 1
  target=$(ensure_registered "$validated") || return 1
  previous=$(read_active_raw 2>/dev/null || true)

  if [[ -n $previous ]] && same_workspace "$target" "$previous"; then
    printf 'Workspace is already active: %s\n' "$previous"
    return 0
  fi

  if [[ -n $previous ]]; then
    runtime_is_running "$previous" && running=1
  else
    # A pre-switcher runtime may exist without XDG state. The fixed Compose
    # project name lets us detect and reconcile it using the new valid path.
    runtime_is_running "$target" && running=1
  fi

  if [[ $running -eq 0 ]]; then
    write_active "$target" || return 1
    printf 'Active workspace: %s\n' "$target"
    return 0
  fi

  check_strict_workspace "$target" || return $?
  if [[ -z $previous ]]; then
    printf 'Activating workspace for existing runtime: %s\n' "$target"
    compose "$target" down || return 1
    if compose "$target" up -d && write_active "$target"; then
      printf 'Active workspace: %s\n' "$target"
      return 0
    fi
    error 'Failed to activate workspace; no previous workspace was available for rollback.'
    compose "$target" down >/dev/null 2>&1 || true
    return 1
  fi

  printf 'Switching workspace:\n  from: %s\n  to:   %s\n' "$previous" "$target"
  if ! compose "$previous" down; then
    error 'Could not stop the current runtime; active workspace was not changed.'
    return 1
  fi

  compose "$target" up -d
  result=$?
  if [[ $result -eq 0 ]]; then
    if write_active "$target"; then
      printf 'Active workspace: %s\n' "$target"
      return 0
    fi
    error 'Runtime started, but active workspace state could not be saved. Rolling back.'
    compose "$target" down >/dev/null 2>&1 || true
    result=1
  else
    error "Failed to start runtime for: $target"
  fi

  printf 'Rolling back to: %s\n' "$previous" >&2
  compose "$previous" up -d
  rollback_result=$?
  if [[ $rollback_result -ne 0 ]]; then
    error "Rollback also failed for: $previous"
  fi
  return "$result"
}

workspace_command() {
  local subcommand=${1:-}
  [[ $# -gt 0 ]] && shift
  case "$subcommand" in
    add) workspace_add "$@" ;;
    remove|rm) workspace_remove "$@" ;;
    list|ls) workspace_list "$@" ;;
    current) workspace_current "$@" ;;
    use) workspace_use "$@" ;;
    ''|help|-h|--help)
      usage
      ;;
    *) error "Unknown workspace command: $subcommand"; return 2 ;;
  esac
}

work_online() {
  local launcher=/usr/local/libexec/pi-work-online path owner mode
  if [[ ! -f $launcher || ! -x $launcher ]]; then
    error "Work Online launcher not installed: $launcher (see docs/work-online.md)"
    return 1
  fi
  path=$launcher
  while :; do
    if [[ -L $path ]] || ! read -r owner mode < <(stat -c '%u %a' -- "$path") ||
       [[ $owner != 0 || ! $mode =~ ^[0-7]{3,4}$ ]] || (( 8#$mode & 8#22 )); then
      error "Untrusted Work Online launcher path: $path (see docs/work-online.md)"
      return 1
    fi
    [[ $path != / ]] || break
    path=${path%/*}
    path=${path:-/}
  done
  exec "$launcher" "$@"
}

work_mount_row() {
  # Match Podman's Go template below; hex fields keep path delimiters unambiguous.
  local field
  for field in "$1" "$2"; do
    printf '%s' "$field" | od -An -v -tx1 | tr -d ' \n'
    printf ' '
  done
  printf '%s ' "$3"
  printf '%s' "$4" | od -An -v -tx1 | tr -d ' \n'
  printf '\n'
}

work_offline() (
  local workspace=$1 digest containers cid network podman_bin
  local base karpathy matt append actual expected mount_format plan state_plan verifier="$SCRIPT_DIR/work-online.py"
  shift
  [[ $# -gt 0 ]] || set -- zsh
  if ! podman_bin=$(type -P -- "$PODMAN"); then
    error "Required command not found: $PODMAN"
    return 127
  fi
  require_command "$PODMAN_COMPOSE" || return $?
  # Compose can change directories before invoking Podman.
  [[ $podman_bin == /* ]] || podman_bin="$PWD/$podman_bin"
  export PI_SANDBOX_WORK_PODMAN="$podman_bin"
  local podman="$SCRIPT_DIR/work-local-podman.sh"
  local -a tty=()
  if [[ $("$podman" info --format '{{.Host.Security.Rootless}}') != true ]]; then
    error 'Offline Work requires local rootless Podman.'
    return 1
  fi

  digest=$(printf '%s' "$workspace" | sha256sum) || return 1
  export WORKSPACE_ROOT="$workspace" WORKSPACE_ID="${digest:0:24}" TAG=local
  # This is one disposable container, with no Compose pod to clean up.
  export PODMAN_COMPOSE_IN_POD=false
  local -a work_compose=("$PODMAN_COMPOSE" --env-file /dev/null --podman-path "$podman"
    --podman-run-args=--http-proxy=false
    -p "pi-work-$WORKSPACE_ID" -f "$SANDBOX_ROOT/compose/work.yml")
  expected=$(work_mount_row bind /workspace true "$workspace"
             work_mount_row volume /home/dev/.pi true "pi-work-$WORKSPACE_ID-pi-state")
  plan=$(python3 -IB "$verifier" --offline-plan "$workspace" "$podman") || return $?
  base=${plan%%$'\n'*}
  plan=${plan#*$'\n'}
  if [[ -n $base ]]; then
    karpathy="$base/skills/karpathy-skills/skills"
    matt="$base/skills/mattpocock-skills/skills"
    append="$base/agent/APPEND_SYSTEM.md"
    export WORK_SHARED_PI_ROOT="$base"
    work_compose+=(-f "$SANDBOX_ROOT/compose/work.shared-resources.yml")
    expected+=$'\n'$(work_mount_row bind /home/dev/.agents/skills/karpathy false "$karpathy"
                     work_mount_row bind /home/dev/.agents/skills/mattpocock false "$matt"
                     work_mount_row bind /home/dev/.pi/agent/APPEND_SYSTEM.md false "$append")
  fi
  containers=$("${work_compose[@]}" ps -q) || return $?
  if [[ -n $containers ]]; then
    error 'An offline Work container already exists for this workspace. End that session or clean up the abandoned container first.'
    return 1
  fi

  # Some Compose versions omit network_mode: none. Verify the stopped
  # container before starting it or running a workspace command.
  "${work_compose[@]}" up --no-start --no-build --no-recreate || return $?
  cid=$("${work_compose[@]}" ps -q) || return $?
  if [[ ! $cid =~ ^[a-f0-9]{12,64}$ ]]; then
    error 'Expected exactly one newly created offline Work container.'
    return 1
  fi
  trap '"$podman" rm -f "$cid" >/dev/null' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  network=$("$podman" inspect --format '{{.HostConfig.NetworkMode}}' "$cid") || return $?
  if [[ $network != none ]]; then
    error 'Offline network isolation was not applied. Use a podman-compose version that supports network_mode: none.'
    return 1
  fi
  mount_format='{{range .Mounts}}{{printf "%x %x %t " .Type .Destination .RW}}{{if eq .Type "volume"}}{{printf "%x\n" .Name}}{{else}}{{printf "%x\n" .Source}}{{end}}{{end}}'
  actual=$("$podman" inspect --format "$mount_format" "$cid") || return $?
  actual=$(LC_ALL=C sort <<< "$actual") && expected=$(LC_ALL=C sort <<< "$expected") || {
    error 'Cannot sort Offline Work mounts; refusing to start.'
    return 1
  }
  if [[ $actual != "$expected" ]]; then
    error 'Unexpected Offline Work mounts; refusing to start.'
    return 1
  fi
  state_plan=$(python3 -IB "$verifier" --offline-state "$podman" "pi-work-$WORKSPACE_ID-pi-state" "$plan") || return $?
  "$podman" start "$cid" >/dev/null || return $?
  python3 -IB "$verifier" --offline-verify "$podman" "$cid" "$plan" "$state_plan" || return $?
  [[ ! -t 0 || ! -t 1 ]] || tty=(-t)
  "$podman" exec -i "${tty[@]}" "$cid" "$@"
)

work_command() {
  local mode=offline workspace
  if [[ ${1:-} == online ]]; then
    mode=online
    shift
  fi
  case ${1:-} in
    help|-h|--help) usage; return ;;
    ''|-*) error 'Usage: sandbox work [online] PATH [COMMAND...]'; return 2 ;;
  esac
  workspace=$(validate_workspace "$1") || return 1
  workspace=$(realpath -e -- "$workspace") || return 1
  shift
  if [[ $mode == online ]]; then
    work_online "$workspace" "$@"
  else
    work_offline "$workspace" "$@"
  fi
}

append_env_build_arg() {
  local array_name=$1 env_name=$2 build_name=$3 value
  local -n destination=$array_name
  if [[ ${!env_name+x} ]]; then
    value=${!env_name}
    destination+=(--build-arg "$build_name=$value")
  fi
}

build_base() {
  local tag=$1
  shift
  local options=("$@") args=(--build-arg "TZ=${TZ:-Europe/Berlin}")
  append_env_build_arg args GIT_VERSION GIT_VERSION
  append_env_build_arg args GIT_TARBALL_SHA256 GIT_TARBALL_SHA256
  append_env_build_arg args YQ_VERSION YQ_VERSION
  append_env_build_arg args EXTRA_PACKAGES EXTRA_PACKAGES
  append_env_build_arg args STACKS STACKS
  "$PODMAN" build "${options[@]}" "${args[@]}" -t "agent-sandbox-base:$tag" "$SANDBOX_ROOT/images/base"
}

build_proxy() {
  local tag=$1
  shift
  local options=("$@") args=()
  append_env_build_arg args PROXY_EXTRA_PACKAGES EXTRA_PACKAGES
  "$PODMAN" build "${options[@]}" "${args[@]}" -t "pi-proxy:$tag" "$SANDBOX_ROOT/images/proxy"
}

build_pi() {
  local base=$1 image=$2
  shift 2
  local options=("$@") args=(--build-arg "BASE_IMAGE=$base" --build-arg "TZ=${TZ:-Europe/Berlin}")
  append_env_build_arg args PI_VERSION PI_VERSION
  append_env_build_arg args PI_EXTRA_PACKAGES EXTRA_PACKAGES
  [[ -z $image ]] || args+=(-t "$image")
  "$PODMAN" build "${options[@]}" "${args[@]}" "$SANDBOX_ROOT/images/agents/pi"
}

lock_image_store() {
  local graphroot result=0
  require_command "$PODMAN" || return $?
  graphroot=$("$PODMAN" info --format '{{.Store.GraphRoot}}') || return $?
  if [[ $graphroot != /* || ! -d $graphroot ]]; then
    error 'Cannot lock the local Podman image store.'
    return 1
  fi
  # Lock the directory itself: all wrapper invocations targeting this store
  # share its inode, regardless of checkout, TAG or XDG state directory.
  exec {IMAGE_LOCK_FD}< "$graphroot" || return $?
  # The inherited descriptor shares the lock with this Bash process.
  python3 -IB -c '
import fcntl, sys
try:
    fcntl.flock(int(sys.argv[1]), fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(75)
' "$IMAGE_LOCK_FD" || result=$?
  case $result in
    0) ;;
    75) error 'Another sandbox image operation is using this Podman store. Retry when it finishes.' ;;
    *) error 'Could not lock the Podman image store.' ;;
  esac
  return "$result"
}

run_build() {
  local action=$1
  shift
  local target=all tag=${TAG:-local} result=0
  local options=()

  case ${1:-} in
    base|proxy|pi|agent|all)
      target=$1
      shift
      ;;
  esac
  options=("$@")
  [[ $action != rebuild-no-cache ]] || options=(--no-cache "${options[@]}")

  lock_image_store || return $?
  case "$target" in
    base)
      build_base "$tag" "${options[@]}" || result=$?
      ;;
    proxy)
      build_proxy "$tag" "${options[@]}" || result=$?
      ;;
    pi|agent)
      if ! "$PODMAN" image exists "agent-sandbox-base:$tag"; then
        printf 'Base image not found; building agent-sandbox-base:%s first.\n' "$tag"
        build_base "$tag" "${options[@]}" || result=$?
      fi
      if [[ $result -eq 0 ]]; then
        build_pi "agent-sandbox-base:$tag" "pi-agent:$tag" "${options[@]}" || result=$?
      fi
      ;;
    all)
      build_base "$tag" "${options[@]}" || result=$?
      if [[ $result -eq 0 ]]; then
        build_proxy "$tag" "${options[@]}" || result=$?
      fi
      if [[ $result -eq 0 ]]; then
        build_pi "agent-sandbox-base:$tag" "pi-agent:$tag" "${options[@]}" || result=$?
      fi
      ;;
  esac
  [[ $result -eq 0 ]] || return "$result"

  if [[ $action != build ]]; then
    local workspace
    workspace=$(active_workspace) || return 1
    restart_strict "$workspace"
  fi
}

restart_strict() {
  local workspace=$1
  shift
  check_strict_workspace "$workspace" && compose "$workspace" down && compose "$workspace" up -d "$@"
}

image_id() {
  local id
  id=$("$PODMAN" image inspect --format '{{.Id}}' "$1") || return $?
  id=${id#sha256:}
  [[ $id =~ ^[0-9a-f]{64}$ ]] || { error "Invalid image ID for $1"; return 1; }
  printf '%s\n' "$id"
}

optional_image_id() {
  local result=0
  "$PODMAN" image exists "$1" || result=$?
  case $result in
    0) image_id "$1" ;;
    1) return 0 ;; # Podman uses 1 for a missing image, 125 for a storage error.
    *) return "$result" ;;
  esac
}

save_image_ref() {
  local id=$1 ref=$2 existing
  existing=$(optional_image_id "$ref") || return $?
  if [[ -z $existing ]]; then
    "$PODMAN" tag "$id" "$ref" || return $?
    existing=$(image_id "$ref") || return $?
  fi
  [[ $existing == "$id" ]] || { error "Image tag collision: $ref"; return 1; }
}

pi_image_version() {
  "$PODMAN" image inspect --format '{{ index .Labels "com.mattolson.agentsandbox.pi-version" }}' "$1"
}

verify_pi_candidate() {
  local candidate=$1 version=$2 scratch=$3 label probe isolation actual
  local -a podman=("$PODMAN" --default-mounts-file=/dev/null --hooks-dir="$scratch")
  label=$(pi_image_version "$candidate") || return $?
  [[ $label == "$version" ]] || { error "Pi image label is '$label', expected '$version'."; return 1; }

  probe=$("${podman[@]}" create --cidfile "$scratch/cid" --pull=never --network=none \
    --http-proxy=false --env-host=false --env PI_OFFLINE=1 --no-healthcheck --image-volume=ignore \
    --privileged=false --cap-drop=ALL --security-opt=no-new-privileges --user=dev --read-only \
    --read-only-tmpfs=false --workdir / --entrypoint /bin/sh "$candidate" \
    -ec 'awk "$1" /proc/self/status; exec pi --version' sh \
    '/^Cap(Inh|Prm|Eff|Bnd|Amb):/ {n++; if ($2 !~ /^0+$/) bad=1}
     /^NoNewPrivs:/ {nn++; if ($2 != 1) bad=1}
     END {exit (bad || n != 5 || nn != 1)}') || return $?
  [[ $probe =~ ^[0-9a-f]{64}$ ]] || { error 'Invalid Pi verification container ID.'; return 1; }
  isolation=$("${podman[@]}" container inspect --format '{{.HostConfig.NetworkMode}} {{len .Mounts}} {{.HostConfig.Privileged}}' "$probe") || return $?
  [[ $isolation == 'none 0 false' ]] || { error 'Unexpected isolation on Pi verification container.'; return 1; }
  actual=$("${podman[@]}" start --attach "$probe") || return $?
  [[ $actual == "$version" ]] || { error "Pi CLI reports '$actual', expected '$version'."; return 1; }
}

strict_image_state() {
  "$PODMAN" container inspect --format '{{.State.Running}} {{.ImageName}} {{.Image}}' "$1"
}

maybe_restart_updated_strict() {
  local active=$1 candidate=$2 scratch=$3 workspace cid state running ref id answer old_ref new_cid
  if [[ ! -t 0 || ! -t 2 ]] || ! workspace=$(read_active_raw); then
    printf 'Strict was not restarted. Run sandbox restart separately when ready.\n'
    return 0
  fi
  workspace=$(validate_workspace "$workspace") || return $?
  cid=$(service_container_id "$workspace" agent) || return $?
  [[ -n $cid ]] || return 0
  state=$(strict_image_state "$cid") || return $?
  read -r running ref id <<< "$state"
  id=${id#sha256:}
  [[ $running == true && ( $ref == "$active" || $ref == "${active#localhost/}" ) && $id != "$candidate" ]] || return 0
  [[ $id =~ ^[0-9a-f]{64}$ ]] || { error 'Invalid running Strict image ID.'; return 1; }

  printf 'Restart Strict now? [y/N] ' >&2
  IFS= read -r answer || answer=''
  case ${answer,,} in
    y|yes) ;;
    *) printf 'Strict was not restarted.\n'; return 0 ;;
  esac
  if [[ $(read_active_raw) != "$workspace" || $(service_container_id "$workspace" agent) != "$cid" ||
        $(strict_image_state "$cid") != "$state" || $(image_id "$active") != "$candidate" ]]; then
    error 'Strict workspace, container or active image changed during confirmation; not restarting Strict.'
    return 1
  fi
  old_ref="localhost/pi-agent-rollback:$id"
  save_image_ref "$id" "$old_ref" || return $?
  printf 'Strict rollback image: %s\n' "$old_ref"
  # Use the verified local tag, even if a Compose override would otherwise pull an image.
  printf 'services:\n  agent:\n    image: %s\n    pull_policy: never\n' "$active" > "$scratch/verified-agent.yml" || return $?
  COMPOSE_FILES+=(-f "$scratch/verified-agent.yml")
  if ! restart_strict "$workspace" --no-build; then
    error 'The image is installed, but Strict restart failed. See the Strict rollback image above.'
    return 1
  fi
  new_cid=$(service_container_id "$workspace" agent) || return $?
  if [[ -z $new_cid ]] || ! state=$(strict_image_state "$new_cid"); then
    error 'Could not verify the restarted Strict agent.'
    return 1
  fi
  read -r running ref id <<< "$state"
  if [[ $running != true || ${id#sha256:} != "$candidate" ]]; then
    error 'Strict is not running the verified Pi image. See the Strict rollback image above.'
    return 1
  fi
  printf 'Strict is running the verified Pi image.\n'
  validate_runtime "$workspace" || { error 'Strict smoke checks failed. See the Strict rollback image above.'; return 1; }
}

update_pi() (
  local version=${2:-} tag=${TAG:-local} podman_bin scratch base active previous previous_version default_version
  local candidate snapshot rollback='' current result=0
  if [[ $# -ne 2 || ${1:-} != pi || ${#version} -gt 63 || ! $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    error 'Usage: sandbox update pi MAJOR.MINOR.PATCH'
    return 2
  fi
  [[ $tag =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ ]] || { error "Invalid image TAG: $tag"; return 2; }
  if ! podman_bin=$(type -P -- "$PODMAN"); then
    error "Required command not found: $PODMAN"
    return 127
  fi
  [[ $podman_bin == /* ]] || podman_bin="$PWD/$podman_bin"
  export PI_SANDBOX_WORK_PODMAN="$podman_bin"
  PODMAN="$SCRIPT_DIR/work-local-podman.sh"
  [[ $("$PODMAN" info --format '{{.Host.Security.Rootless}}') == true ]] || {
    error 'Pi update requires local rootless Podman.'
    return 1
  }
  lock_image_store || return $?

  default_version=$(grep -m 1 '^ARG PI_VERSION=' "$SANDBOX_ROOT/images/agents/pi/Dockerfile") || {
    error 'Could not read the Pi version default from the Dockerfile.'
    return 1
  }
  default_version=${default_version#ARG PI_VERSION=}
  active="localhost/pi-agent:$tag"
  base="localhost/agent-sandbox-base:$tag"
  previous=$(optional_image_id "$active") || return $?
  if [[ -n $previous ]]; then
    previous_version=$(pi_image_version "$previous") || return $?
    printf 'Current %s: Pi %s (Dockerfile default: %s)\n' "$active" "${previous_version:-unknown}" "$default_version"
  else
    printf 'No existing %s (Dockerfile default: %s).\n' "$active" "$default_version"
  fi

  "$PODMAN" image exists "$base" || result=$?
  case $result in
    0) ;;
    1) printf 'Base image not found; building %s first.\n' "$base"; build_base "$tag" || return $? ;;
    *) return "$result" ;;
  esac

  scratch=$(mktemp -d) || return $?
  trap 'if [[ -s $scratch/cid ]]; then "$PODMAN" rm --ignore --force --cidfile "$scratch/cid" >/dev/null; fi; rm -rf -- "$scratch"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  PI_VERSION="$version" build_pi "$base" '' --layers --pull=never --iidfile "$scratch/image" || return $?
  candidate=$(<"$scratch/image") || return $?
  candidate=${candidate#sha256:}
  [[ $candidate =~ ^[0-9a-f]{64}$ ]] || { error 'Invalid Pi candidate image ID.'; return 1; }
  verify_pi_candidate "$candidate" "$version" "$scratch" || return $?

  snapshot="localhost/pi-agent-verified:$version-$candidate"
  save_image_ref "$candidate" "$snapshot" || return $?
  if [[ -n $previous && $previous != "$candidate" ]]; then
    rollback="localhost/pi-agent-rollback:$previous"
    save_image_ref "$previous" "$rollback" || return $?
    printf 'Rollback image: %s\n' "$rollback"
  fi
  current=$(optional_image_id "$active") || return $?
  [[ $current == "$previous" ]] || { error "Image tag changed during update: $active"; return 1; }
  if [[ $current != "$candidate" ]]; then
    "$PODMAN" tag "$candidate" "$active" || return $?
  fi
  if ! current=$(image_id "$active") || [[ $current != "$candidate" ]]; then
    error "Activated image ID does not match the verified candidate: $active (expected $candidate, found ${current:-unknown})."
    return 1
  fi
  printf 'Installed Pi %s as %s (%s; Dockerfile default: %s).\n' "$version" "$active" "$candidate" "$default_version"
  if [[ $version != "$default_version" ]]; then
    printf 'Installed version differs from the Dockerfile default; an unpinned build still uses %s.\n' "$default_version"
  fi
  printf 'Verified image: %s\n' "$snapshot"
  export TAG="$tag"
  # Do not let a caller's COMPOSE_PROJECT_NAME select a Work project.
  COMPOSE_OPTIONS=(--podman-path "$PODMAN" -p pi-sandbox-build)
  maybe_restart_updated_strict "$active" "$candidate" "$scratch"
)

cleanup() {
  lock_image_store || return $?
  printf '%s\n' '=== Current images ==='
  "$PODMAN" images
  printf '%s\n' '=== Removing dangling images ==='
  "$PODMAN" image prune -f
  printf '%s\n' '=== Removing legacy images and volumes ==='
  "$PODMAN" image rm -f \
    localhost/pi-agent:latest localhost/pi-proxy:latest \
    localhost/pi-base-agent:latest localhost/agent-sandbox-pi:local \
    ghcr.io/mattolson/agent-sandbox-pi:latest \
    ghcr.io/mattolson/agent-sandbox-proxy:latest 2>/dev/null || true
  "$PODMAN" volume rm -f \
    pi-sandbox-build_proxy-credential-shims \
    pi-sandbox_proxy-agentbox-run pi-sandbox_pi-state \
    pi-sandbox_pi-history 2>/dev/null || true
}

validate_runtime() {
  local workspace=${1:-} proxy_id agent_id result=0
  [[ -n $workspace ]] || workspace=$(active_workspace) || return 1
  proxy_id=$(service_container_id "$workspace" proxy) || return 1
  agent_id=$(service_container_id "$workspace" agent) || return 1
  if [[ -z $proxy_id || -z $agent_id ]]; then
    error 'Proxy and agent must be running. Run: sandbox up'
    return 1
  fi

  printf '%s\n' '=== Checking proxy health ==='
  if "$PODMAN" exec "$proxy_id" nc -z localhost 8080; then printf '%s\n' '  proxy: OK'; else printf '%s\n' '  proxy: FAIL'; result=1; fi
  printf '%s\n' '=== Checking Pi agent ==='
  if "$PODMAN" exec "$agent_id" sh -c 'command -v pi >/dev/null'; then printf '%s\n' '  pi: OK'; else printf '%s\n' '  pi: FAIL'; result=1; fi
  printf '%s\n' '=== Checking firewall ==='
  if "$PODMAN" exec "$agent_id" sh -c 'iptables -S OUTPUT | grep -q "^-P OUTPUT DROP"'; then printf '%s\n' '  firewall: OK'; else printf '%s\n' '  firewall: FAIL'; result=1; fi
  printf '%s\n' '=== Checking proxy CA ==='
  if "$PODMAN" exec "$agent_id" test -f /etc/ssl/certs/mitmproxy-ca.pem; then printf '%s\n' '  CA: OK'; else printf '%s\n' '  CA: FAIL'; result=1; fi
  printf '%s\n' '=== Checking effective policy ==='
  if "$PODMAN" exec "$agent_id" test -f /run/agentbox/policy.yaml; then printf '%s\n' '  policy: OK'; else printf '%s\n' '  policy: FAIL'; result=1; fi
  return "$result"
}

main() {
  local action=${1:-help} workspace container_id
  [[ $# -gt 0 ]] && shift

  case "$action" in
    workspace|ws) workspace_command "$@" ;;
    work) work_command "$@" ;;
    start|up)
      workspace=$(active_workspace) || return 1
      compose "$workspace" up -d
      ;;
    stop)
      workspace=$(active_workspace) || return 1
      compose "$workspace" stop
      ;;
    down)
      workspace=$(active_workspace) || return 1
      compose "$workspace" down
      ;;
    restart)
      workspace=$(active_workspace) || return 1
      restart_strict "$workspace"
      ;;
    recreate)
      workspace=$(active_workspace) || return 1
      compose "$workspace" up -d --force-recreate
      ;;
    build|rebuild|rebuild-no-cache)
      run_build "$action" "$@"
      ;;
    update) update_pi "$@" ;;
    shell)
      workspace=$(active_workspace) || return 1
      if [[ $# -eq 0 ]]; then
        compose "$workspace" exec --user dev --workdir /workspace agent zsh
      else
        compose "$workspace" exec --user dev --workdir /workspace agent "$@"
      fi
      ;;
    logs)
      workspace=$(active_workspace) || return 1
      [[ $# -le 1 ]] || { error 'Usage: sandbox logs [SERVICE]'; return 2; }
      compose "$workspace" logs -f "$@"
      ;;
    proxy-logs)
      workspace=$(active_workspace) || return 1
      compose "$workspace" logs -f proxy
      ;;
    proxy-reload)
      workspace=$(active_workspace) || return 1
      container_id=$(service_container_id "$workspace" proxy) || return 1
      [[ -n $container_id ]] || { error 'Proxy is not running. Run: sandbox up'; return 1; }
      "$PODMAN" kill --signal HUP "$container_id" >/dev/null && printf '%s\n' 'Proxy reload signal sent.'
      ;;
    status|ps)
      workspace=$(active_workspace) || return 1
      compose "$workspace" ps
      ;;
    validate) validate_runtime ;;
    cleanup) cleanup ;;
    help|-h|--help|'') usage ;;
    *) error "Unknown sandbox command: $action"; usage >&2; return 2 ;;
  esac
}

main "$@"
