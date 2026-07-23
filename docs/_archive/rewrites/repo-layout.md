# repo-layout.md

## File tree

 .
├──  AGENTS.md
├──  compose
│ ├──  active-target.env
│ ├──  agent.pi.yml
│ ├──  base.yml
│ ├──  user.agent.pi.override.yml
│ └──  user.override.yml
├──  docs
│ ├──  architecture-state.md
│ ├──  base-image-contract.md
│ ├──  base-runtime.md
│ ├──  compose-contract.md
│ ├──  current-state-correction-02.md
│ ├──  current-state-correction.md
│ ├──  current-state-currection-03.md
│ ├──  decisions.md
│ ├──  git-workflow.md
│ ├──  instructions
│ │ ├──  implementer.md
│ │ ├──  planner.md
│ │ └──  reviewer.md
│ ├──  interfaces.md
│ ├──  planning-artifact.md
│ ├──  project-context.md
│ ├──  rewrites
│ │ ├──  canonical-current-state.md
│ │ ├──  repo-layout.md
│ │ └──  spec.md
│ ├──  session-report-fabric-agent.md
│ ├──  spec.md
│ └──  troubleshooting.md
├──  images
│ ├──  agents
│ │ └──  pi
│ │ ├──  Dockerfile
│ │ └──  fabric-init.sh
│ ├──  base
│ │ ├──  agentbox-git-askpass.sh
│ │ ├──  configure-apt-proxy.sh
│ │ ├──  Dockerfile
│ │ ├──  entrypoint.sh
│ │ ├──  init-firewall.sh
│ │ ├──  install-proxy-ca.sh
│ │ ├──  link-dotfiles.sh
│ │ ├──  link-skills.sh
│ │ ├──  path-helpers.sh
│ │ ├──  shell-init.sh
│ │ ├──  skills
│ │ │ └──  operating-in-agent-sandbox
│ │ │ └──  SKILL.md
│ │ ├──  stacks
│ │ │ ├──  go.sh
│ │ │ ├──  node.sh
│ │ │ ├──  python.sh
│ │ │ └──  rust.sh
│ │ ├── 󰡯 system-gitconfig
│ │ ├── 󰡯 system-zshrc
│ │ ├──  tmux.conf
│ │ └── 󱆃 zshrc
│ └──  proxy
│ ├──  addons
│ │ ├──  enforcer.py
│ │ └──  policy_matcher.py
│ ├──  credential_shim.py
│ ├──  Dockerfile
│ ├──  entrypoint.sh
│ ├──  policy.yaml
│ ├──  policy_injection.py
│ ├── 󰡯 render-policy
│ ├──  secret_resolver.py
│ ├──  service_catalog.py
│ └──  tests
│ ├──  integration
│ │ ├──  **init**.py
│ │ ├──  harness.py
│ │ ├──  test_credential_shim_replace.py
│ │ ├──  test_github_git_injection.py
│ │ └──  test_proxy_enforcement.py
│ ├──  test_enforcer.py
│ ├──  test_policy_matcher.py
│ ├──  test_render_policy.py
│ ├──  test_secret_resolver.py
│ └──  test_service_catalog.py
├──  policy
│ ├──  policy-example.yaml
│ ├──  user.agent.pi.policy.yaml
│ ├──  user.agent.policy.yaml
│ ├──  user.policy-git-example.yaml
│ └──  user.policy.yaml
├── 󰂺 README.md
├──  ROADMAP.md
├──  scripts
│ ├──  build.sh
│ ├──  cleanup.sh
│ ├──  down.sh
│ ├──  logs.sh
│ ├──  shell.sh
│ ├──  up.sh
│ └──  validate.sh
├──  skills
│ ├──  browser-chat
│ │ ├──  browser-docs-writer.md
│ │ └──  browser-grill-with-docs.md
│ └──  operating-in-pi-sandbox.md
└──  validate-output.log
