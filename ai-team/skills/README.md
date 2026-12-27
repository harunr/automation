# Playbooks (skills) for the AI team leads

Each lead has its own folder here (`lead-video`, `lead-seo`, `lead-marketing`, ...); `shared` is for every lead.
A playbook is a short step-by-step file: line 1 `# Title`, then `Use when:` (comma-separated words that pick it for a
task), `About:` (one line) and optionally `Default: yes` (used when no other playbook fits).

How a run uses them (scripts\run-agent.ps1, lib.ps1 Get-Playbooks):
- Claude runs get only the list (path, title, one line) and open the one that fits with the Read tool, so a run pays
  for one playbook, not all of them.
- Gemini and FreeLLMAPI runs cannot open files, so they get the text of the best one or two inline.
- A lead never sees another lead's playbooks.

Add or edit a playbook here and save; the next run uses it. No rebuild needed.
