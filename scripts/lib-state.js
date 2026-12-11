'use strict';

// The state model module (票 #224; 规格 #222). It is the one place for each of
// these rules, so a script that needs one reads it here instead of carrying a
// copy:
// - a Pending ticket (票 #224);
// - which first-wave Specs are only partly blocked (票 #223);
// - whether a repository lands unattended from its Launch state's `auto_land`
//   (票 #244);
// - the first line of `claim.sh status` (票 #243; 规格 #240);
// - `git worktree list --porcelain` into worktree identities, and the
//   classification of a `spec-<n>` branch (票 #245; 规格 #241);
// - whether a terminal Orca lists has a live agent in it (规格 #281 票 #282);
// - a Spec Run root's name: recognizing it, sorting a repository and Spec's
//   Run roots by name, and naming a new one (票 #246; 规格 #241).
// Pure functions over the values the callers already read: no I/O, no gh, git
// or Orca, no other module. Callers require it by the path relative to their
// own directory, the way board.sh requires board-render.js, so it loads from
// the installed skill directory (a symlink to the checkout) too.
//
// The graph's Ticket flags are snake_case, as pipeline-status.sh --graph emits
// them: state, ready_for_agent, on_hold, human, shelved, source.

// A Pending ticket (GLOSSARY.md "Pending ticket"; 票 #86, #91): an open Ticket
// that waits for a person's triage before any agent may take it. It carries no
// `ready-for-agent` flag, or one of the labels that hold it for a person
// beside it (the graph folds `needs-info`, `needs-triage` and `wontfix` into
// `on_hold`; those win over `ready-for-agent`, as the ticket says without
// condition: a Ticket that is both ready for an AFK agent and waiting on a
// person is mislabelled). It is none of the other kinds accounted for
// elsewhere — a human Ticket (`ready-for-human`), a shelved one, the loose
// source ticket. The open check lives here too, so a closed Ticket is never
// Pending and callers need no open-state guard of their own (规格 #222, US8).
function isPending(ticket) {
  if (!ticket || ticket.state !== 'open') return false;
  return (ticket.ready_for_agent !== true || ticket.on_hold === true) &&
    ticket.human !== true && ticket.shelved !== true && ticket.source !== true;
}

// The first wave's `partial` boolean (票 #223) read in one place: the Spec
// numbers of a graph's next_wave.wave1 whose `partial` is true, meaning a Spec
// whose Tickets are only partly blocked can start some now. Takes the whole
// graph or its next_wave. Read the field, never the human-readable note.
function partialSpecNumbers(graphOrNextWave) {
  const source = graphOrNextWave && typeof graphOrNextWave === 'object'
    ? graphOrNextWave : {};
  const nextWave = source.next_wave !== undefined ? source.next_wave : source;
  const wave1 = nextWave && Array.isArray(nextWave.wave1) ? nextWave.wave1 : [];
  const numbers = new Set();
  for (const entry of wave1) {
    if (!entry || entry.partial !== true) continue;
    const number = Number(entry.spec);
    if (Number.isFinite(number)) numbers.add(number);
  }
  return numbers;
}

// Whether a registered repository lands unattended (票 #244): read one place
// for the Launch state's `auto_land` default, shared by launch-wave, keeper and
// the sweep. Takes the Launch state value the caller already read (an object,
// or null when the file could not be read or parsed); only the literal boolean
// false withholds unattended landing. A missing field, unreadable or invalid
// state (null), or any other value keeps the default of allowing it.
function isAutoLandAllowed(launchState) {
  if (!launchState || typeof launchState !== 'object') return true;
  return launchState.auto_land !== false;
}

// The Claim record's fields (票 #243): claim.sh take writes spec, branch,
// worktree, pid, pid_start, claimed_at; a Handoff reservation writes a null
// pid and adds handoff (fresh|resume) and handoff_until_epoch. Normalized so a
// missing or mistyped field is null, and a handoff mode is only the two words
// claim.sh itself accepts.
function claimRecord(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const text = (value) => (typeof value === 'string' ? value : null);
  const integer = (value) => (Number.isSafeInteger(value) ? value : null);
  return {
    spec: integer(raw.spec),
    branch: text(raw.branch),
    worktree: text(raw.worktree),
    pid: integer(raw.pid),
    pid_start: text(raw.pid_start),
    claimed_at: text(raw.claimed_at),
    handoff: raw.handoff === 'fresh' || raw.handoff === 'resume' ? raw.handoff : null,
    handoff_until_epoch: Number.isSafeInteger(raw.handoff_until_epoch) ? raw.handoff_until_epoch : null,
  };
}

// What `claim.sh status` prints on its first line, read in one place (票 #243):
// `free`, `active <record JSON>` or `interrupted <record JSON|none|raw>`, and
// `interrupted ` (trailing space) for an empty record. The caller reads the
// line and owns the command, its failure and its policy; this only turns the
// line into a state and the record fields. A line that is empty or starts with
// no recognized word is unknown, never free: a reader that cannot tell what
// the command said must not mistake it for nobody's claim.
function claimStatus(line) {
  const text = typeof line === 'string' ? line.trim() : '';
  const split = text.search(/\s/);
  const word = split === -1 ? text : text.slice(0, split);
  const rest = split === -1 ? '' : text.slice(split).trim();
  if (word === 'free') return {state: 'free', word, record: null};
  if (word === 'active' || word === 'interrupted') {
    return {state: word, word, record: claimRecord(parseJson(rest))};
  }
  return {state: 'unknown', word, record: null};
}

function parseJson(text) {
  if (!text) return null;
  try {
    return JSON.parse(text);
  } catch (_) {
    return null;
  }
}

// A claim record starts the session only when it names a positive integer pid.
// The Handoff reservation launch-wave writes has a null pid on purpose and is
// not a started claim (票 #243).
function isClaimStarted(claim) {
  const record = claim && claim.record;
  return !!(record && Number.isSafeInteger(record.pid) && record.pid > 0);
}

// Whether a Handoff reservation is still live (票 #243): its handoff mode is
// one claim.sh accepts and its expiry is after the time the caller passes in.
// The clock is the caller's, so the answer is deterministic in tests.
function handoffReservationLive(claim, now) {
  const record = claim && claim.record;
  if (!record || (record.handoff !== 'fresh' && record.handoff !== 'resume')) return false;
  const until = record.handoff_until_epoch;
  const current = Number(now);
  return Number.isSafeInteger(until) && Number.isFinite(current) && current < until;
}

// A repository's worktrees, read in one place (票 #245; 规格 #241): each block
// of `git worktree list --porcelain` is a `worktree <path>` line and, unless
// the worktree is detached, a `branch <ref>` line, with blocks separated by a
// blank line. `branch` is the full ref git prints (`refs/heads/...`), empty for
// a detached worktree; git always lists the main worktree first, so the first
// entry is the main one. Paths stay exactly as git prints them; realpath
// normalization is the caller's, as running git is.
function worktreeIdentities(text) {
  const source = typeof text === 'string' ? text : '';
  const identities = [];
  let first = true;
  for (const block of source.split(/\n\n+/)) {
    const lines = block.split('\n');
    const worktree = lines.find((line) => line.startsWith('worktree '));
    if (!worktree) continue;
    const branch = lines.find((line) => line.startsWith('branch '));
    identities.push({
      path: worktree.slice('worktree '.length),
      branch: branch ? branch.slice('branch '.length) : '',
      isMain: first,
    });
    first = false;
  }
  return identities;
}

// The main worktree (票 #245; 规格 #241): porcelain's first entry. The rule
// lives here so launch-wave and the sweep both read it instead of each deciding
// that the first `worktree ` line is the main one.
function mainWorktree(worktrees) {
  if (!Array.isArray(worktrees) || !worktrees.length) return null;
  const first = worktrees[0];
  return first && first.isMain === true ? first : null;
}

// The short form of a ref (票 #245; 规格 #241): git porcelain and Orca print
// `refs/heads/...`, while pipeline-status prints `%(refname:short)`. Shared by
// branchIdentity and specBranchNumber so both read the same form.
function shortRef(ref) {
  return String(ref || '').replace(/^refs\/heads\//, '');
}

// A branch's identity in this pipeline (票 #245; 规格 #241): a Spec branch is
// exactly `spec-<n>`, a Ticket branch is `spec-<n>-t<m>`, and anything else
// does not belong to the pipeline. A leading zero (`spec-01`) is not a Spec
// number; sweep's old regex and git's own branch names agree. Takes the ref as
// git and Orca print it (`refs/heads/...`) and also the short form, so
// pipeline-status's `%(refname:short)` names and sweep's full refs classify
// alike. Sweep reads this on both its git porcelain lines and its Orca
// workspace-list lines (the orphan-Ticket test).
function branchIdentity(ref) {
  const short = shortRef(ref);
  const spec = short.match(/^spec-([1-9][0-9]*)$/);
  if (spec) return {kind: 'spec', spec: Number(spec[1]), ticket: null};
  const ticket = short.match(/^spec-([1-9][0-9]*)-t([1-9][0-9]*)$/);
  if (ticket) return {kind: 'ticket', spec: Number(ticket[1]), ticket: Number(ticket[2])};
  return {kind: 'other', spec: null, ticket: null};
}

// Which Spec a branch belongs to (票 #245; 规格 #241): `spec-<n>` and every
// `spec-<n>-…` variant (a Ticket branch, a fix branch, the legacy
// `spec-<n>-old`) map to n; anything else maps to null. pipeline-status decides
// exact-first and which variant still carries work; this only says whose branch
// it is.
function specBranchNumber(ref) {
  const short = shortRef(ref);
  const match = short.match(/^spec-([1-9][0-9]*)(?:-|$)/);
  return match ? Number(match[1]) : null;
}

// The worktree that holds a Spec's own branch (票 #245; 规格 #241): the
// identity whose branch is exactly `refs/heads/spec-<n>`, or null. keeper's
// worktree_for and pipeline-status's checkout lookup share this. A detached
// worktree has an empty branch and never matches.
function worktreeForSpec(worktrees, specNumber) {
  if (!Array.isArray(worktrees)) return null;
  const wanted = `refs/heads/spec-${specNumber}`;
  const match = worktrees.find((worktree) => worktree && worktree.branch === wanted);
  return match ? match.path : null;
}

// Whether a terminal Orca lists has a live agent in it (规格 #281 票 #282;
// 取舍 1 B): connected, not orphaned, and carrying an agentIdentity. Read in
// one place so the sweep's Landed cleanup and pipeline-status's live-agent
// check agree instead of each hand-writing the predicate. A terminal Orca
// lists as orphaned (its worktree is gone) or disconnected names an agent that
// is no longer there, even when the row still carries one; the sweep may close
// such a terminal as idle. An agent that exited while its terminal stays
// connected and still names it is read as live: Orca keeps no field that tells
// the two apart here, and keeping a tab is the reversible side.
function isLiveAgentTerminal(terminal) {
  return !!(terminal && terminal.connected && !terminal.orphaned && terminal.agentIdentity);
}

// A Spec Run root's name, read in one place (票 #246; 规格 #241). The shape is
// `<repo>-<spec>-<YYYYmmdd>-<HHMM>`: an eight-digit date, a dash, then the
// time; anything else is not a Run root (null). The repository name may contain
// dashes, so the split happens from the right: the spec is the digits between
// the last dashes of the name and the date. A sibling repository's Run root is
// kept out by identity, not by a prefix glob: runRootNames parses each name and
// keeps only the identities whose repository and Spec are exactly the ones
// asked for, so repo `foo`'s Spec 1 never takes `foo-1-8-<ts>` -- repo `foo-1`,
// Spec 8. The date is fixed width, so name order is time order. Reading a
// directory stays the caller's; this only parses a name it already has.
function runRootIdentity(name) {
  if (typeof name !== 'string') return null;
  const match = name.match(/^(.+)-([1-9][0-9]*)-([0-9]{8}-.*)$/);
  if (!match) return null;
  return {repo: match[1], spec: Number(match[2]), timestamp: match[3]};
}

// One repository and Spec's Run roots, by name, newest last (票 #246; 规格
// #241): the caller lists the names, this keeps the ones whose identity is
// exactly that repository and Spec and sorts them. The date is fixed width,
// so name order is time order; keeper walks this list backwards for its
// newest-readable-run.json fallback instead of sorting a prefix match itself.
function runRootNames(names, repo, spec) {
  if (!Array.isArray(names)) return [];
  const wantedRepo = String(repo);
  const wantedSpec = Number(spec);
  return names
    .filter((name) => {
      const identity = runRootIdentity(name);
      return identity !== null && identity.repo === wantedRepo && identity.spec === wantedSpec;
    })
    .sort();
}

// A repository and Spec's newest Run root (票 #246; 规格 #241): the last of
// runRootNames, or null when the repository and Spec have none. run-phase
// creates a new Run root on null; keeper, the sweep and launch-wave read the
// newest one's run.json. Reading that file stays the caller's.
function newestRunRoot(names, repo, spec) {
  const matches = runRootNames(names, repo, spec);
  return matches.length ? matches[matches.length - 1] : null;
}

// The name of a new Run root (票 #246; 规格 #241): the one shape the writer,
// run-phase, stamps, `<repo>-<spec>-<timestamp>`. The clock is the caller's:
// it runs `date +%Y%m%d-%H%M` and passes the timestamp in, so this module
// never reads the time itself and the name a caller builds parses back to the
// identity it started from.
function runRootName(repo, spec, timestamp) {
  return `${repo}-${spec}-${timestamp}`;
}

module.exports = {
  isPending,
  partialSpecNumbers,
  isAutoLandAllowed,
  claimStatus,
  isClaimStarted,
  handoffReservationLive,
  worktreeIdentities,
  mainWorktree,
  branchIdentity,
  specBranchNumber,
  worktreeForSpec,
  isLiveAgentTerminal,
  runRootIdentity,
  runRootNames,
  newestRunRoot,
  runRootName,
};
