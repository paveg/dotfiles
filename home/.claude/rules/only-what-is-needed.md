# Keep only what is needed, and repeat it

- Delete what nothing needs: unused code, files, options, dependencies, docs, and steps. Do not comment it out or keep it "just in case"; git keeps the history.
- Add only what the task needs: no speculative options, abstractions, or features.
- Before adding something, use what already does it. Follow the way the repository already works (its commands, layout, naming, and checks) instead of adding a second way to do the same thing.
- When a new way replaces an old one, move every caller and delete the old one in the same change.
- Write the shortest text that keeps every fact, in comments, docs, commit messages, pull request descriptions, and replies. Cut filler, restatement, and summaries of what was just said, except the goal restatement poteto-mode asks for.
- Make small changes that each end in a checked state.
- Stop a failing loop early: when the same fix fails twice, change the approach instead of trying a third variant.
