# pstack as the default way of working

- Run every non-trivial task in poteto-mode: read `skills/poteto-mode/SKILL.md` under the `installPath` that `~/.claude/plugins/installed_plugins.json` gives for `pstack@cursor-plugins`, and follow it from the first message. The Skill tool refuses it, and Claude Code has no custom mode to keep it on, so this rule does. A one-line answer or a trivial edit needs no playbook.
- `cursor-team-kit` is not in the marketplace Claude Code installs from. Where poteto-mode names `/deslop`, use the `simplify` skill; where it names `control-ui` or `control-cli`, use the `run` skill or the project's verify skill.
- When the user corrects the same mistake again, use the `pstack:correct` skill to make it fail in a check, instead of adding prose to a rule file.
