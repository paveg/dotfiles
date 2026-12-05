# Where git worktrees go

- Create a linked worktree at `<repo>/.claude/worktrees/<name>`, for example `git worktree add .claude/worktrees/fix-login -b fix-login`.
- Never create one beside the repository, such as `git worktree add ../<repo>-<name>`. The repositories live under the ghq root (`~/repos/<host>/<owner>/<repo>`), so a sibling directory shows up in `ghq list` as if it were another repository.
- A directory outside the ghq root, such as your scratchpad or `~/orca/workspaces`, is also fine when a tool or a repository's own instructions say to put it there.
- `.claude/worktrees/` is in the global git ignore, so worktrees there stay out of the repository's status, and ghq does not descend into a repository, so they stay out of `ghq list`.
- Remove a worktree with `git worktree remove` once its branch is merged or abandoned.
