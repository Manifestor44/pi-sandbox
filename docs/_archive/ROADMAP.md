# Roadmap

**Status:** Active — Phase 1 & 2 complete, Phase 4 partial

---

# Vision

Build a reproducible, maintainable local AI sandbox for a single `pi-code-agent`.

---

# Phase 1 — Foundation

- [x] Define project vision
- [x] Define architecture
- [x] Define interfaces
- [x] Record architectural decisions
- [x] Define repository layout
- [x] Create compose stack (4 layers)
- [x] Create base image
- [x] Create proxy image
- [x] Create pi agent image

---

# Phase 2 — Runtime

- [x] Build images
- [x] Start sandbox
- [x] Validate networking (firewall + proxy)
- [x] Validate workspace mounts
- [x] Validate proxy policy (11 hosts loaded)
- [x] Validate agent startup (init complete)

---

# Phase 3 — Skills

- [x] Write local operating skill (`skills/operating-in-pi-sandbox.md`)
- [ ] Document host conventions
- [ ] Document container conventions
- [ ] Document troubleshooting workflow

---

# Phase 4 — Automation

- [x] Build script (`scripts/build.sh`)
- [x] Up script (`scripts/up.sh`)
- [x] Down script (`scripts/down.sh`)
- [x] Shell script (`scripts/shell.sh`)
- [x] Logs script (`scripts/logs.sh`)
- [x] Validation script (`scripts/validate.sh`)
- [ ] Proxy-reload script (`scripts/proxy-reload.sh`)
- [x] Cleanup script (`scripts/cleanup.sh`)

---

# Phase 5 — Documentation

- [ ] Complete README
- [ ] Add usage examples
- [ ] Expand troubleshooting guide
- [ ] Document recovery procedures

---

# Phase 6 — Future Scaling (Optional)

> Door open for adding more agents without restructuring.

- [ ] Add second agent (e.g., claude, codex) — requires:
  - New `images/agents/<name>/` directory
  - New `compose/agent.<name>.yml`
  - New `policy/<name>.yaml`
  - Update `scripts/build.sh` to include new agent
- [ ] Add language stacks (`stacks/python.sh`, `stacks/node.sh`, etc.)
- [ ] Add credential shims (`credential-shims/git-askpass`)
- [ ] Add provider API-key support (m17)

---

# Version 1 Complete

Version 1 is complete when:

- [x] the sandbox can be built from a fresh clone;
- [x] all validation checks pass (firewall, proxy, agent startup);
- [x] documentation reflects the implementation;
- [x] no manual configuration is required outside documented prerequisites.

**Current status:** v1 functionally complete. Documentation and skills pending.
