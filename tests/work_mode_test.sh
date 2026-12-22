#!/bin/bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Use the YAML and JSON tools already shipped in the base image. No Podman needed.
yq -o=json '.' compose/work.yml | jq -e --arg image "$(yq '.services.agent.image' compose/agent.pi.yml)" '
  (keys == ["name", "services", "volumes"]) and
  (.name == "pi-work-${WORKSPACE_ID:?Set WORKSPACE_ID}") and
  (.volumes == {"pi-state": {name: (.name + "-pi-state")}}) and
  (.services | keys == ["agent"]) and
  (.services.agent |
    .image == $image and .pull_policy == "never" and .build == null and
    .init == true and .entrypoint == ["/bin/sleep"] and .command == ["infinity"] and
    .user == "dev" and .userns_mode == "keep-id:uid=1000,gid=1000" and
    .cap_drop == ["ALL"] and .cap_add == null and (.privileged | not) and
    .security_opt == ["no-new-privileges"] and .network_mode == "none" and
    .env_file == null and .secrets == null and .volumes_from == null and
    (.environment | sort) == (["HTTP", "HTTPS", "FTP", "ALL", "NO"] |
      map(. + "_PROXY=" | ., ascii_downcase) | sort) and
    .working_dir == "/workspace" and
    .volumes == [
      {type: "bind", source: "${WORKSPACE_ROOT:?Set WORKSPACE_ROOT}",
       target: "/workspace", bind: {create_host_path: false}},
      "pi-state:/home/dev/.pi"
    ]
  )
' >/dev/null || { echo 'Work Mode isolation check failed.' >&2; exit 1; }

yq -o=json '.' compose/work.shared-resources.yml | jq -e '
  (keys == ["services"]) and (.services | keys == ["agent"]) and
  (.services.agent | keys == ["volumes"]) and
  (.services.agent.volumes == ([
    ["skills/karpathy-skills/skills", "/home/dev/.agents/skills/karpathy"],
    ["skills/mattpocock-skills/skills", "/home/dev/.agents/skills/mattpocock"],
    ["agent/APPEND_SYSTEM.md", "/home/dev/.pi/agent/APPEND_SYSTEM.md"]
  ] | map({type: "bind", source: ("${WORK_SHARED_PI_ROOT:?Set WORK_SHARED_PI_ROOT}/" + .[0]),
           target: .[1], read_only: true, bind: {create_host_path: false}})))
' >/dev/null || { echo 'Work shared-resource isolation check failed.' >&2; exit 1; }

yq -o=json '.services.agent.volumes' compose/user.agent.pi.override.yml | jq -e '
  . == [
    "${HOME}/.local/share/pi/agent/APPEND_SYSTEM.md:/home/dev/.pi/agent/APPEND_SYSTEM.md:ro",
    "${HOME}/.local/share/pi/skills:/home/dev/.pi/agent/skills:ro",
    "${HOME}/.local/share/pi/agent:/home/dev/.pi/agent:rw"
  ]
' >/dev/null || { echo 'Strict shared-resource mount check failed.' >&2; exit 1; }

echo 'Work Mode isolation checks passed.'
