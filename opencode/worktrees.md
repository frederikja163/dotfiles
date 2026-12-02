# Worktrees

New worktrees go **next to the user's existing ones**, not where the
`worktree_create` tool puts them (`~/.local/share/opencode/worktree/...`).

Do not call `worktree_create`. Create the worktree with git, from the main
checkout:

1. Run `git worktree list` and read where the existing worktrees live. They sit
   side by side in one parent directory, usually with the main checkout as one
   of them (for example `~/Projects/runner/main` and
   `~/Projects/runner/2372-stuck-in-restarting`).
2. Put the new one in that same parent directory, in a folder named after the
   branch: `git worktree add -b <branch> <parent>/<branch>`. Where the work
   belongs to an issue, start the name with its number, as the existing ones
   do (`2372-stuck-in-restarting`).
3. Work in it by passing its path as `workdir` or by using absolute paths. Do
   not touch the main checkout while doing the task.

If the user asks for a worktree without a name, pick a short descriptive
kebab-case one and say which. If a worktree was already created in the wrong
place, `git worktree move <old> <new>` relocates it and keeps the branch.

Leave worktrees you did not create alone, including any under
`~/.local/share/opencode/worktree/`.
