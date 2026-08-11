# Pi Sandbox

A Pi-only sandbox that attaches one host workspace at a time to a shared, policy-constrained runtime.

## Language

**Sandbox repository**:
The repository that owns the sandbox behavior and policy.
_Avoid_: Project, workspace

**Workspace**:
A host project directory mounted into the agent container at `/workspace`.
_Avoid_: Project, repository

**Runtime**:
The shared isolated environment containing the Pi agent and its network boundary.
_Avoid_: Workspace, sandbox repository

**Active workspace**:
The workspace currently attached to the runtime.
_Avoid_: Active project, target

**Workspace registration**:
A remembered workspace path that can later be selected as the active workspace; it does not generate runtime files in that workspace.
_Avoid_: Initialization, `agentbox init`
