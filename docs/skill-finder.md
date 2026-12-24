# Skill Finder

The reviewed source is in [`skills/skill-finder/`](../skills/skill-finder/), outside Pi’s project-local discovery. To make `/skill:skill-finder` available in Work Online, follow the [host handoff](skill-finder-host-handoff.md) after separate approval. Do not copy the Finder into `.pi/skills/` in a workspace that uses the central copy.

The helper uses Node.js and the sandbox's mikefarah/yq. It sends one search to `skills.sh` and reads metadata from `api.github.com` for public GitHub candidates without credentials. It does not follow redirects, install or load candidate skills, or contact non-GitHub source hosts. Expect at most five results, a 20-request GitHub budget, and no verification for repositories with more than 12 candidate files. A pinned link attests to the file found at the checked commit, not to the quality or safety of the skill. Adoption is a separate manual review through the existing skill management.

Run the offline fixture tests from the checkout with `node --test tests/skill_finder_test.mjs`.

## Project-local prototype acceptance

Before the central rollout, the host operator reported these functional checks on Pi `1.11.0`:

| Check | Reported result |
| --- | --- |
| Run the helper directly | Passed. |
| Run `/skill:skill-finder react` | Passed after `SKILL.md` was corrected to recognize Pi’s expanded skill block and read the search terms after it. |
| General request and follow-up | Neither triggered a Finder search. |
| Live HTTP requests | Intermittent timeouts occurred; a subsequent search succeeded. This does not establish network reliability or the cause of the timeouts. |
| Skill directories | The before/after comparison found no differences. |

## M1: central deployment host acceptance

The host operator reported the following results for the M1 rollout:

| Check | Reported result |
| --- | --- |
| Installed Work Online launcher | Installed at `/usr/local/libexec/pi-work-online`; SHA-256 confirmed against the [reviewed launcher](skill-finder-host-handoff.md#1-stage-and-verify-the-reviewed-files). |
| Baseline before chezmoi adoption | Five data mounts: workspace, private Pi volume, and the three existing shared resources. |
| After chezmoi adoption | Six data mounts, including the read-only bind at `/home/dev/.agents/skills/owned` (`owned:ro`). |
| Central Finder | Used successfully in the development workspace. |
| Extended host checks | Deliberately not run for M1. This report does not cover a second workspace, all mount combinations, source/target identity comparisons, Strict and Offline regression checks, or rollback. The [full checklist](skill-finder-host-handoff.md#4-host-acceptance) is separate. |

The project-local Finder was removed from discovery in this checkout. If another workspace still contains a prototype copy, move it out of all Pi discovery paths before using the central version there: Pi keeps the first skill it discovers for a given name. The fixture tests import the repository source directly and need no chezmoi files, host mounts or Pi profile.
