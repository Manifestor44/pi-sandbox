# Base Image Contract

**Status:** Implemented
**Source of truth:** `images/base/`
**Related contract:** `docs/contracts/base-runtime.md`

---

# Purpose

The Base Image defines the reusable container image shared by all sandbox agent images.

It specifies the operating system base, installed software, filesystem layout, security baseline, and stable interfaces available to derived images.

It does not define container startup behavior.

---

# Scope

The Base Image owns build-time image contents.

It does not own:

- runtime initialization
- agent startup
- compose orchestration
- proxy behavior
- policy enforcement
- user configuration
- host configuration

Those responsibilities belong to the Base Runtime or higher-level contracts.

---

# Design Principles

## Shared Foundation

Provide the common runtime environment required by every derived image.

## Immutable Infrastructure

Image contents are fixed at build time.

Runtime customization occurs through mounted state or environment variables.

## Layered Construction

The image is assembled from reusable build stages.

## Least Privilege

The default runtime user is non-root.

Infrastructure remains root-owned.

---

# Responsibilities

## Owns

- Debian Bookworm base
- installed system packages
- Git installation
- yq installation
- optional language stacks
- runtime helper binaries
- static runtime assets
- filesystem layout
- default environment
- security baseline

## Does Not Own

- startup sequencing
- firewall initialization
- proxy configuration
- dotfile linking
- skill linking
- compose configuration
- agent installation

---

# Build Model

Debian Base

↓

Build Tool Stages

↓

Base Runtime Image

↓

Optional Language Stacks

↓

Reusable Base Image

---

# Build Stages

## Debian Base

Provides the operating system.

## Git Builder

Builds Git from source.

Produces:

- `/usr/local/bin/git`

## yq Builder

Provides the canonical `mikefarah/yq` binary.

## Base Runtime Image

Assembles the reusable filesystem.

## Optional Language Stacks

Adds selected language runtimes.

---

# Filesystem Layout

## Runtime Configuration

`/etc/agent-sandbox`

## Runtime Assets

`/usr/local/share/agent-sandbox`

## Executables

`/usr/local/bin`

## Workspace

`/workspace`

## Command History

`/commandhistory`

## Runtime User

`/home/dev`

## System Git Configuration

`/usr/local/etc/gitconfig`

## Shell Drop-ins

`/home/dev/.config/agent-sandbox/shell.d`

---

# User Model

Runtime executes as the non-root user `dev`.

Infrastructure remains owned by root.

---

# Security Model

## Root-owned

- runtime configuration
- helper binaries
- bundled assets
- system Git configuration
- controlled shell hooks

## User-owned

- workspace
- shell history
- user runtime state

---

# Environment

The image provides stable default environment variables.

Examples:

- LANG
- SHELL
- EDITOR
- VISUAL
- SSL_CERT_FILE
- REQUESTS_CA_BUNDLE

Runtime-specific variables are injected by the Base Runtime.

---

# Language Stacks

Language runtimes are optional image features.

Derived images select required stacks.

---

# Interfaces

## Consumes

- build arguments
- helper scripts
- language stack definitions

## Produces

- reusable base image
- common filesystem layout
- installed tooling
- runtime helper binaries

---

# Validation Criteria

The Base Image is valid when:

- image builds successfully
- Git is installed
- yq is installed
- filesystem layout matches this contract
- non-root user exists
- workspace is writable
- derived images build successfully

---

# Related Contracts

- Base Runtime
- Proxy
- Policy
- Pi Agent
