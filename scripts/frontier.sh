#!/usr/bin/env bash
# Print the Tickets of one Spec that may be started now.
#
# Usage:
#   frontier.sh --repo <owner/name> --spec <n>
#
# The ticket set follows the Spec-to-Ticket rules in SKILL.md step 0 (the
# Spec's sub-issues, otherwise the implementation tickets named on its
# `实现票：#N` line and their sub-issues), read from pipeline-status.sh --graph
# through scripts/lib-graph.sh, the reading layer landing-check.sh shares.
# A ticket is in the frontier when GitHub's `dependencies/blocked_by` holds no
# open blocker for it, it is not shelved, it does not carry `ready-for-human`,
# and it carries `ready-for-agent` without any of `needs-info`, `needs-triage`
# and `wontfix` beside it (票 #86: a Pending ticket — GLOSSARY.md 待定票, not a
# map's Decision ticket — waits for a person's triage, whether it is unlabelled
# or held by one of those three labels whatever else it carries, so nothing is
# dispatched for it until a person triages it). Among such tickets carrying the
# `shared-counter` label (the graph's `shared_counter` flag: it bumps a shared
# counter) only the lowest-numbered one is in the frontier; the others wait in
# `# blocked`, naming it, until that one is merged and closed.
#
# The loose source ticket of the Spec (the graph's `source` flag: the mapless
# ticket its `实现票：#N` line names when the Spec has no sub-issues, 票 #83) is
# never in the frontier. It is not an execution ticket: nothing is dispatched
# for it, and it is closed together with the Spec when that lands (SKILL.md
# step 9). It is listed under `# source`, without a blocker query.
#
# Output:
#   zero or more lines `#<t>` — the frontier, one ticket per line, ascending;
#   then the sections `# blocked` (blocked tickets with their open blockers,
#   `shared-counter` tickets waiting for the one released:
#   `（等共享计数器：#m）`, and an open execution ticket already merged into the
#   integration branch but not closed, waiting for platform CI evidence:
#   `（等平台 CI 证据）`), `# human` (ready-for-human tickets, never
#   dispatched), `# decision` (Pending tickets: those without `ready-for-agent`
#   or held by `needs-info` / `needs-triage` / `wontfix` beside it — never
#   dispatched either), `# shelved` (shelved tickets) and `# source` (the loose
#   source ticket). A ticket may appear in more than one of `# human`,
#   `# shelved` and `# source`; one under `# decision` is in that section alone,
#   and neither it nor the source ticket is asked for its blockers.
#
# A Ticket is "merged and waiting for platform CI evidence" when the integration
# branch's first-parent merge subjects name its branch (`spec-<n>-t<m>` in
# `git log --first-parent --merges --format=%s spec-<n>`, the same record step 9
# reads for "已合入") and it is still open. Such a Ticket is moved out of the
# frontier into `# blocked` with `（等平台 CI 证据）`; nothing is dispatched for it
# until the evidence is green and the session closes it. When the integration
# branch cannot be read here (a run outside the integration worktree, or no git),
# nothing is added and the output is unchanged. landing-check.sh is not changed:
# it still counts such a Ticket as `# open` and refuses to land.
#
# Exit codes:
#   0  success
#   1  fail closed: pipeline-status.sh or a gh query failed. Nothing is printed
#      on stdout in this case. The failure may pass: step 1 runs it once more.
#   3  fail closed for good: the graph has no such Spec. Nothing is printed on
#      stdout in this case. Waiting brings nothing back: step 1 parks at once.
#  64  bad usage

set -u

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib-graph.sh
source "$HERE/lib-graph.sh"
# The "已合入" read merge-ticket.sh's --close-only shares (the first-parent
# merge subjects, 票 #264 审查 Standards 3).
# shellcheck source=lib-git.sh
source "$HERE/lib-git.sh"

graph_parse_args "$@"
graph_require_tools
graph_load

# The execution Tickets already merged into the integration branch and still
# open wait for platform CI evidence (票 #263, 规格 #252): the first-parent merge
# subjects name each ticket branch `spec-<n>-t<m>`, the same record step 9 reads
# for "已合入". When the branch cannot be read here (a run outside the
# integration worktree, or no git), the set stays empty and the output is as
# before. The set reaches the node layer through the environment.
integration_branch=spec-$GRAPH_SPEC
# lib-git.sh's git_merged_tickets does the read and the right-boundary anchoring
# (`spec-<n>-t26` must not match `spec-<n>-t261`, 票 #264 审查 Spec (c)5); this
# keeps the ticket numbers only. A branch that cannot be read prints nothing.
merged_tickets=$(git_merged_tickets . "$integration_branch" "$GRAPH_SPEC" |
  awk '{ print $1 }' | sort -n -u)
export ISS_FRONTIER_MERGED="$merged_tickets"

graph_node <<'NODE'
const merged = new Set(
  String(process.env.ISS_FRONTIER_MERGED || '')
    .split('\n')
    .map((value) => value.trim())
    .filter((value) => value !== '')
    .map((value) => Number(value)),
);

const blockers = new Map();
for (const ticket of open) {
  const number = Number(ticket.number);
  // The loose source ticket and a Ticket under `# decision` are listed, never
  // dispatched: no blocker query for either. A merged Ticket waiting for
  // platform CI evidence is not dispatched either, so it is asked for no
  // blockers (the evidence is the only thing it waits on).
  if (ticket.source === true || isPending(ticket)) continue;
  if (merged.has(number) && ticket.shelved !== true && ticket.human !== true) continue;
  blockers.set(number, openBlockersOf(number));
}

const frontier = [];
const blocked = [];
const human = [];
const pending = [];
const shelved = [];
const source = [];
// The one `shared-counter` ticket released this run (the lowest-numbered among
// those that pass the other frontier conditions; `open` is ascending, so the
// first one met is it). The rest wait for it in `# blocked`, naming it.
let releasedCounterTicket = null;
for (const ticket of open) {
  const number = Number(ticket.number);
  const line = titled(ticket);
  if (ticket.human === true) human.push(`${line}（人工）`);
  if (ticket.shelved === true) shelved.push(`${line}（搁置）`);
  if (ticket.source === true) {
    source.push(`${line}（源票）`);
    continue;
  }
  if (isPending(ticket)) {
    pending.push(`${line}（待定）`);
    continue;
  }
  // An open execution Ticket already merged into the integration branch is not
  // dispatched: it waits for platform CI evidence, listed under `# blocked`.
  if (merged.has(number) && ticket.shelved !== true && ticket.human !== true) {
    blocked.push(`${line}（等平台 CI 证据）`);
    continue;
  }
  const openBlockers = blockers.get(number) || [];
  if (openBlockers.length > 0) {
    blocked.push(`${line}（阻塞：${openBlockers.map((value) => `#${value}`).join(' ')}）`);
  }
  if (openBlockers.length === 0 && ticket.shelved !== true && ticket.human !== true) {
    if (ticket.shared_counter !== true) {
      frontier.push(`#${number}`);
    } else if (releasedCounterTicket === null) {
      releasedCounterTicket = number;
      frontier.push(`#${number}`);
    } else {
      blocked.push(`${line}（等共享计数器：#${releasedCounterTicket}）`);
    }
  }
}

const out = [...frontier];
for (const [title, lines] of [
  ['# blocked', blocked],
  ['# human', human],
  ['# decision', pending],
  ['# shelved', shelved],
  ['# source', source],
]) {
  out.push(...section(title, lines));
}
process.stdout.write(`${out.join('\n')}\n`);
NODE
