#!/bin/bash
# podman-compose appends extra arguments after the subcommand. Force local
# mode before it instead, including for Compose's own Podman queries.
exec "${PI_SANDBOX_WORK_PODMAN:?Missing Offline Work Podman path}" --remote=false "$@"
