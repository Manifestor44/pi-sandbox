# Use an owned Pi-only shared runtime

This project is an owned Pi-only derivative of Agent Sandbox, not an upstream-compatible fork. It selectively carries forward upstream security fixes while using one centrally configured Podman runtime that is retargeted between registered workspaces; this avoids restoring Go scaffolding and multi-agent generation, at the cost of shared Pi state and no simultaneous workspace runtimes.
