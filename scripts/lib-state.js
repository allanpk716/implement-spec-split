'use strict';

// The state model module (票 #224; 规格 #222): the one place that defines a
// Pending ticket, the one place that reads which first-wave Specs are only
// partly blocked, and the one place that decides whether a repository lands
// unattended from its Launch state's `auto_land` (票 #244). Pure functions over
// the values the callers already read: no I/O, no gh, git or Orca, no other
// module. Callers require it by the path relative to their own directory, the
// way board.sh requires board-render.js, so it loads from the installed skill
// directory (a symlink to the checkout) too.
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

module.exports = {isPending, partialSpecNumbers, isAutoLandAllowed};
