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

echo 'Work Mode isolation checks passed.'
