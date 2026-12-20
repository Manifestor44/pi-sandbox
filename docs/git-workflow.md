# Git workflow

## Branches

`main` is the stable, buildable branch. Use short-lived branches named `feature/<topic>`, `fix/<topic>`, or `docs/<topic>` and merge them after review and verification.

The existing `dev` branch may remain while the current rebuild is completed. Merge it into `main` and retire it once the documented host smoke test passes.

## Commits

Use focused conventional commits, for example:

```text
feat: add workspace switching
fix: restore previous runtime after failed switch
docs: document proxy-side Gemini credentials
```

Keep generated state, provider keys, `.env`, image artifacts, and container volumes out of Git.

## Before merging

```bash
bash -n scripts/*.sh tests/*.sh
tests/static_test.sh
tests/sandbox_test.sh
tests/entrypoint_test.sh
tests/work_mode_test.sh  # uses yq and jq from the base image
python3 -IB tests/work_online_test.py
git diff --check
git status --short
```

On the Podman host, also run the smoke test from the README:

```fish
fish -n scripts/sandbox.fish
sandbox up
sandbox validate
sandbox down
```

Inspect staged content before committing:

```bash
git diff --cached --check
git diff --cached --name-only
git diff --cached | grep -iE '(api[_-]?key|token|secret|password)'
```

The final grep is a review prompt, not an automatic failure: policy and documentation legitimately mention secret identifiers.

## Selective upstream updates

Upstream is `https://github.com/mattolson/agent-sandbox`. Import changes deliberately rather than merging its branch wholesale.

For each candidate update:

1. Identify the security or runtime behavior being adopted.
2. Compare proxy, firewall, CA, credential-shim, and skill changes together.
3. Exclude Go scaffolding, generated templates, and unrelated agents.
4. Run proxy tests when their Python environment is available.
5. Build the affected image and run `sandbox validate` on the host.
6. Record surprising architectural decisions in `docs/adr/`.
