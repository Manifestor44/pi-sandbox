# Pi Sandbox

A Pi-only sandbox with a shared Strict Mode and a workspace-specific Work Mode.

## Language

**Sandbox repository**:
The repository that owns the sandbox behavior and policy.
_Avoid_: Project, workspace

**Workspace**:
A host project directory mounted into the agent container at `/workspace`.
_Avoid_: Project, repository

**Runtime**:
The isolated environment containing the Pi agent and its network boundary.
_Avoid_: Workspace, sandbox repository

**Strict Mode**:
The default shared runtime with policy-controlled network access.

**Work Mode**:
A separate offline runtime with Pi state dedicated to one workspace.

**Active workspace**:
The workspace currently selected for Strict Mode.
_Avoid_: Active project, target

**Workspace registration**:
A remembered workspace path that can later be selected as the active workspace; it does not generate runtime files in that workspace.
_Avoid_: Initialization, `agentbox init`
