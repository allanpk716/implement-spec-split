'use strict';

// The state model module (票 #224; 规格 #222): the one place that defines a
// Pending ticket, the one place that reads which first-wave Specs are only
// partly blocked, the one place that decides whether a repository lands
// unattended from its Launch state's `auto_land` (票 #244), and (票 #243;
// 规格 #240) the one place that reads the first line of `claim.sh status`.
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

module.exports = {
  isPending,
  partialSpecNumbers,
  isAutoLandAllowed,
  claimStatus,
  isClaimStarted,
  handoffReservationLive,
};
