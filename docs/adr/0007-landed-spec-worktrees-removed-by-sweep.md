# Landed Spec worktrees are removed by the keeper's sweep, not by the session inside them

An unattended landing used to end with `close-self.sh --remove-worktree`, which ran `orca worktree rm` on the Spec worktree from the session's own terminal inside that worktree. Since 2026-12-05 Orca refuses this every time ("would stop the terminal running it … Nothing was removed"); all 16 landings recorded in `close-self.log` from then until 2026-12-10, in this repository and in oa-helper, failed this way. The branch `spec-<n>` then stayed. `claim.sh status` reads a present branch as `interrupted`, and the sweep keeps every claimed worktree, so the leftovers could never be cleaned (票 #279).

We decided (2026-12-11) that the session never removes its own Spec worktree. close-self still closes its terminal, releases Ticket worktrees and deletes the remote integration branch. **Landed cleanup** in the keeper's sweep becomes the only remover of Spec worktrees. It runs from outside, so Orca's self-removal rule does not apply. The sweep removes a worktree whose Spec issue is closed, whose branch is fully merged into the default branch, whose tree is clean and in which no agent runs. It closes the worktree's idle shell terminals first, and an `interrupted` claim does not stop it.

This reverses #101, where the sweep kept every `interrupted` worktree and cleanup was left to the Supervisor by hand. #101 feared losing half-done work. A closed issue with fully merged, clean work has nothing left to lose. The same conditions are why the sweep may close idle terminals here, while close-self keeps its "never `--all`" boundary.

## Considered Options

- Keep self-removal and detach a background process that waits for the terminal to close and then removes the worktree: rejected. The process may die with the terminal, and its failures would be invisible.
- Have the Supervisor clean up by hand, as in #101 and #279: rejected. It already left leftovers in every repository on this machine.
- Let the sweep treat any `interrupted` claim as free: rejected. It would delete parked and abandoned work.
