# Git Workflow

## Branch Strategy

```
main          ← stable, always buildable, tagged releases
 └── dev      ← integration branch
      ├── feature/<topic>   ← individual features
      └── fix/<topic>       ← bug fixes
```

## Rules

1. **Never commit directly to `main`.** All changes go through `dev` or a feature branch.
2. **Squash-merge** feature/fix branches into `dev`. One commit per PR.
3. **Merge `dev` into `main`** for releases. Tag with `vX.Y.Z`.
4. **Commit messages** follow conventional commits:
   - `feat: add fabric agent image`
   - `fix: correct proxy reload signal handler`
   - `docs: expand troubleshooting guide`
   - `chore: update dependencies`
   - `refactor: simplify compose layering`
5. **No AI co-authors** in commit messages.

## Initial Setup

```bash
# Initialize
git init
git add -A
git commit -m "feat: initial commit — pi sandbox v1"

# Create dev branch
git checkout -b dev
git push -u origin dev

# Tag first release
git checkout main
git tag -a v0.1.0 -m "Pi Sandbox v0.1.0 — initial release"
```

## Release Process

1. Ensure `dev` is green (sandbox builds, `validate.sh` passes).
2. Merge `dev` into `main`: `git checkout main && git merge dev`.
3. Tag: `git tag -a v0.X.0 -m "Pi Sandbox v0.X.0 — <summary>"`.
4. Push: `git push origin main --tags`.

## What to Commit

- ✅ All source: compose, images, policy, scripts, skills, docs, stacks, examples
- ✅ `.gitignore`, `.gitattributes`, `AGENTS.md`, `README.md`, `LICENSE`
- ❌ Never: secrets, API keys, `.env` files, generated CA certs, container volumes
- ❌ Never: build artifacts, `node_modules/`, `__pycache__/`

## Pre-commit Checklist

- [ ] `./scripts/build.sh` succeeds
- [ ] `./scripts/up.sh` starts the stack
- [ ] `./scripts/validate.sh` passes (when implemented)
- [ ] No secrets in staged files: `git diff --cached | grep -iE '(key|token|secret|password)'`
- [ ] Commit message follows conventional commits

```

```
