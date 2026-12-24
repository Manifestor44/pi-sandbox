---
name: skill-finder
description: Search skills.sh and report candidate skills with commit-pinned sources where verified.
disable-model-invocation: true
---

# Skill Finder

Run in the Work Online test workspace. Pi replaces the slash command with this skill block at the start of the current user message. This expansion is the explicit invocation; do not look for the original slash text or ask for confirmation. A general request or follow-up without a fresh expansion does not authorize a search.

1. Use only the text after the closing skill tag in the current user message as the search terms. For example, trailing `react` means search for `react`. If there is no trailing text, ask the user to invoke `/skill:skill-finder <search terms>` again and stop. Never send secrets, workspace data, or conversation context.
2. Run `node '<skill-directory>/find.mjs' '<search terms>'` once, using the absolute skill directory reported by Pi. Pass the terms as one literal shell argument (single-quote it and escape any embedded single quote as `'\''`). If the helper fails, report its diagnostic and stop.
3. Report the returned candidates with their index links and either the verified commit link or the reason they remain unverified. An empty list means no matches. Verification identifies a source file, not a safety endorsement. End at the candidate list: do not open candidate files, execute their contents, or install anything. Adoption is a separate manual review through the existing skill management.
