# Base Runtime Contract

**Status:** Implemented
**Source of truth:** `images/base/entrypoint.sh`
**Related contract:** `docs/contracts/base-image.md`

---

# Purpose

The Base Runtime initializes the container environment before handing control to the requested process.

It defines runtime orchestration shared by every derived image.

It does not define image contents.

---

# Scope

The Base Runtime owns container startup.

It does not own:

- image construction
- package installation
- filesystem definition
- compose orchestration
- agent logic

---

# Responsibilities

## Owns

- startup sequencing
- runtime initialization
- helper script execution
- environment preparation
- process handoff

## Does Not Own

- image build
- agent behavior
- proxy policy
- compose lifecycle

---

# Startup Sequence

Container Starts

↓

Firewall Initialization

↓

Proxy CA Installation

↓

Package Manager Proxy

↓

Dotfile Linking

↓

Skill Linking

↓

Shell Initialization

↓

Runtime Handoff

Every phase should be independently executable.

---

# Runtime Phases

## Firewall Initialization

Purpose:

Configure container firewall.

Depends on:

- init-firewall.sh

Best effort.

---

## Proxy CA Installation

Purpose:

Install proxy CA certificates.

Depends on:

- install-proxy-ca.sh

Runs only when certificates are present.

---

## Package Manager Proxy

Purpose:

Configure package managers.

Depends on:

- configure-apt-proxy.sh

Optional.

---

## Dotfile Linking

Purpose:

Expose mounted user configuration.

Depends on:

- link-dotfiles.sh

Host remains source of truth.

---

## Skill Linking

Purpose:

Expose bundled skills.

Depends on:

- link-skills.sh

Image remains source of truth.

---

## Shell Initialization

Purpose:

Load runtime shell hooks.

Depends on:

- shell initialization scripts

---

## Runtime Handoff

Purpose:

Replace entrypoint with requested process.

Mandatory.

---

# Failure Model

## Mandatory

- runtime handoff

## Best Effort

- firewall
- proxy CA
- package manager proxy
- dotfile linking
- skill linking
- shell initialization

Optional failures should be logged without preventing startup whenever safe.

---

# Interfaces

## Consumes

- environment variables
- mounted certificates
- mounted dotfiles
- mounted workspace
- helper scripts

## Produces

- initialized runtime
- trusted certificate store
- configured package managers
- linked user configuration
- linked skills
- prepared shell environment

---

# Ownership Matrix

| Component              | Owns                          | Must Not Own         |
| ---------------------- | ----------------------------- | -------------------- |
| entrypoint.sh          | startup orchestration         | agent logic          |
| init-firewall.sh       | firewall                      | proxy policy         |
| install-proxy-ca.sh    | CA trust                      | routing              |
| configure-apt-proxy.sh | package manager configuration | package installation |
| link-dotfiles.sh       | symbolic links                | user configuration   |
| link-skills.sh         | skill links                   | skill implementation |

---

# Validation Criteria

The Base Runtime is valid when:

- startup phases execute in documented order
- optional phases degrade gracefully
- helper scripts execute successfully
- shell environment is initialized
- requested process starts
- runtime handoff succeeds

---

# Related Contracts

- Base Image
- Proxy
- Policy
- Pi Agent
