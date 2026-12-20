# Keep Work Mode separate and offline

Offline Work Mode reuses the Pi image but starts `sleep infinity` through a standalone Compose file: the inherited entrypoint requires firewall privileges and must continue to fail closed in Strict Mode. Rootless Podman drops all capabilities and disables networking, so the offline runtime needs neither the proxy nor its secrets. Only the workspace is bind-mounted; a named Pi volume keyed by the canonical workspace path keeps state across restarts without sharing it with Strict Mode or another workspace, at the cost of starting fresh after a move.

Offline remains the default. [ADR 0003](0003-use-filtered-rootless-pasta-for-work-mode.md) adds an opt-in IPv4 launcher, not a Compose override. It reuses the Pi volume for the same workspace, so state written offline is readable online. If the site's network boundary cannot be verified, use offline Work Mode.
