# pstack as the default way of working

- The Skill tool refuses most of pstack's skills. To run one, read `skills/<name>/SKILL.md` under the `installPath` that `~/.claude/plugins/installed_plugins.json` gives for `pstack@cursor-plugins`, and follow it.
- Run every non-trivial task in poteto-mode from the first message. A one-line answer or a trivial edit needs no playbook.
- Where pstack and the owner's rules conflict, the owner's rules win. Ask the user before each push, pull request, merge, or post outside the session (chat, email, issues, tickets, comments), even where poteto-mode's Autonomy section or a playbook says to proceed. A step the user's own message asked for needs no second ask. Neither do the comments and approvals that the `stage` in `pr-review-loop`'s `config.yaml` allows: setting the stage is the approval.
- `cursor-team-kit` is not in the marketplace Claude Code installs from. Where poteto-mode names `/deslop`, use the `simplify` skill; where it names `control-ui` or `control-cli`, use the `run` skill or the project's verify skill.
- When the user corrects the same mistake again, run pstack's `correct` skill to make it fail in a check, instead of adding prose to a rule file.
