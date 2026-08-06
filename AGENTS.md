# Agent Operational Guidelines

- **DONT READ!** => /home/dev/Projects/pi-sandbox-build/docs/\_archive

---

## Environment & Boundaries

- Scope: Execute commands and file changes strictly within the `/workspace` directory.
- Network Access: Direct outbound socket connections are disabled at the network layer. Route all network requests through the configured environment proxy (`http://proxy:8080`).

## Secret Handling

- Do not attempt to read, log, or request raw API keys or access tokens.
- Rely entirely on proxy-side secret injection for upstream authentication.

## Version Control & CLI Operations

- Use standard `git` commands. Credential prompts are handled transparently via container-level `git-askpass` shims.
- Expect HTTP 403 responses if attempting to reach domains or API path prefixes not explicit in policy configuration (`user.policy.yaml`).
