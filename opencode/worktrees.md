# Worktrees

New worktrees go **next to the user's existing ones**, not where the
`worktree_create` tool puts them (`~/.local/share/opencode/worktree/...`), and
are named after the issue they belong to.

Do not call `worktree_create`. Create the worktree with git, from the main
checkout.

## Layout

Each project keeps its worktrees side by side in one parent directory, with the
main checkout as one of them. Run `git worktree list` to see it. For the runner
repository:

- Parent directory: `~/Projects/runner/`.
- Main checkout: `~/Projects/runner/main` (branch `main`). Do not work in it.
- Every other worktree is a sibling folder named `<issue-number>-<short-kebab-description>`,
  for example `2372-stuck-in-restarting`, `2374-dirty-testplan`, `2371-log-events`.
- The branch has the same name as the folder (`git worktree add -b <name> <parent>/<name>`).
  Some older ones use a `fix/` or `feat/` prefix on the branch only; the folder never has it.
- Work with no issue (docs, release notes, tooling) gets a plain descriptive
  kebab-case name, for example `ReleaseNotes-2.9.0` or `devops`.

Other projects follow their own layout. Always read it from `git worktree list`
rather than assuming the runner one.

## Creating one

1. Run `git worktree list` and find the parent directory the existing worktrees
   share, ignoring any under `~/.local/share/opencode/worktree/`.
2. Find out whether the work belongs to an issue. If the user gave a number or
   a link, use it. If the work looks like a bug or feature that has an issue and
   you were not given the number, **ask for it before creating the worktree**;
   do not guess and do not search GitHub for it. Only skip the number when the
   user says there is no issue, or the work is clearly not issue work.
3. Name it `<issue-number>-<short-kebab-description>` (number first, then a few
   words on what it is), and create it from the main checkout:
   `git worktree add -b <name> <parent>/<name>`.
4. Work in it by passing its path as `workdir` or by using absolute paths. Do
   not touch the main checkout while doing the task.

If the user asks for a worktree without a name, pick a short descriptive
kebab-case one and say which. If a worktree was created without its issue
number or in the wrong place, fix it with `git worktree move <old> <new>` and
`git branch -m <old> <new>`; the branch is not renamed by the move.

Leave worktrees you did not create alone, including any under
`~/.local/share/opencode/worktree/`.
