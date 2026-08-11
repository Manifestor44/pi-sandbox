#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

for script in scripts/*.sh tests/*.sh; do
  bash -n "$script"
done

grep -F 'target: /etc/agent-sandbox/runtime/compose' compose/base.yml >/dev/null
grep -F 'target: /etc/agent-sandbox/runtime/policy' compose/base.yml >/dev/null
grep -F 'proxy-agentbox-run:/run/agentbox:ro' compose/base.yml >/dev/null
if grep -F '/workspace/.agent-sandbox' compose/base.yml >/dev/null; then
  echo 'workspace-local runtime configuration mount still exists' >&2
  exit 1
fi

grep -F 'name: operating-in-pi-sandbox' images/base/skills/operating-in-pi-sandbox/SKILL.md >/dev/null
grep -F '/run/agentbox/policy.yaml' images/base/skills/operating-in-pi-sandbox/SKILL.md >/dev/null
grep -F 'secret: gemini_api_key' policy/user.agent.pi.policy.yaml >/dev/null
grep -F 'x-goog-api-key:' policy/user.agent.pi.policy.yaml >/dev/null
if grep -E 'OPEN(ROUTER|AI)_API_KEY|GEMINI_API_KEY' compose/user.agent.pi.override.yml >/dev/null; then
  echo 'raw provider key environment variables remain in Compose' >&2
  exit 1
fi

for wrapper in build up down logs shell validate cleanup; do
  grep -F 'sandbox.sh' "scripts/$wrapper.sh" >/dev/null
done

if grep -E 'ps -q (agent|proxy)' scripts/sandbox.sh >/dev/null; then
  echo 'podman-compose ps still receives an unsupported service argument' >&2
  exit 1
fi

grep -F 'FATAL: Firewall initialization failed.' images/base/entrypoint.sh >/dev/null

echo 'All static checks passed.'
