'use strict';

// Direct tests for scripts/lib-state.js (票 #224, 规格 #222): the one place
// that defines a Pending ticket, and the reading of the first wave's partial
// Specs. One fixture: a directory link the module is required through. No
// network, no gh/git/Orca: the module is pure, so the suite calls node on it
// directly (票 #224 acceptance).

const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

const modulePath = path.join(__dirname, 'lib-state.js');
const state = require(modulePath);

let passed = 0;
let failed = 0;

function testCase(name, run) {
  try {
    run();
    passed += 1;
    console.log(`PASS ${name}`);
  } catch (error) {
    failed += 1;
    console.log(`FAIL ${name}`);
    console.log(error && error.stack ? error.stack : error);
  }
}

// A graph-shaped Ticket: the flags pipeline-status.sh --graph emits.
function ticket(overrides = {}) {
  return Object.assign({
    state: 'open',
    ready_for_agent: false,
    on_hold: false,
    human: false,
    shelved: false,
    source: false,
  }, overrides);
}

// --- Pending ticket -------------------------------------------------------

testCase('a closed Ticket is never Pending, even without ready-for-agent', () => {
  assert.strictEqual(state.isPending(ticket({state: 'closed'})), false);
});

testCase('a closed Ticket is never Pending, even under a hold label', () => {
  assert.strictEqual(state.isPending(ticket({state: 'closed', on_hold: true})), false);
});

testCase('a Ticket without a state is not known open, so not Pending', () => {
  assert.strictEqual(state.isPending({ready_for_agent: false}), false);
});

testCase('an open Ticket without ready-for-agent is Pending', () => {
  assert.strictEqual(state.isPending(ticket()), true);
});

testCase('an open Ticket with ready-for-agent is not Pending', () => {
  assert.strictEqual(state.isPending(ticket({ready_for_agent: true})), false);
});

testCase('on_hold wins over ready-for-agent', () => {
  assert.strictEqual(state.isPending(ticket({ready_for_agent: true, on_hold: true})), true);
});

testCase('on_hold alone is Pending', () => {
  assert.strictEqual(state.isPending(ticket({on_hold: true})), true);
});

testCase('a human Ticket is not Pending', () => {
  assert.strictEqual(state.isPending(ticket({human: true})), false);
});

testCase('a shelved Ticket is not Pending', () => {
  assert.strictEqual(state.isPending(ticket({shelved: true})), false);
});

testCase('the loose source Ticket is not Pending', () => {
  assert.strictEqual(state.isPending(ticket({source: true})), false);
});

testCase('human / shelved / source exclusion wins over on_hold', () => {
  assert.strictEqual(state.isPending(ticket({on_hold: true, human: true})), false);
  assert.strictEqual(state.isPending(ticket({on_hold: true, shelved: true})), false);
  assert.strictEqual(state.isPending(ticket({on_hold: true, source: true})), false);
});

testCase('a missing Ticket is not Pending', () => {
  assert.strictEqual(state.isPending(null), false);
  assert.strictEqual(state.isPending(undefined), false);
});

// --- first wave partial Specs --------------------------------------------

function wave(...entries) {
  return {next_wave: {wave1: entries}};
}

testCase('partial Specs are read from wave1[].partial', () => {
  const graph = wave(
    {spec: 10, partial: true},
    {spec: 11, partial: false},
    {spec: 12, partial: true},
    {spec: 13}
  );
  assert.deepStrictEqual([...state.partialSpecNumbers(graph)].sort((a, b) => a - b), [10, 12]);
});

testCase('the next_wave object itself may be passed', () => {
  const nextWave = {wave1: [{spec: 21, partial: true}, {spec: 22, partial: false}]};
  assert.deepStrictEqual([...state.partialSpecNumbers(nextWave)], [21]);
});

testCase('an entry without partial is not partial', () => {
  assert.deepStrictEqual([...state.partialSpecNumbers(wave({spec: 31}))], []);
});

testCase('only a true partial counts', () => {
  const graph = wave({spec: 41, partial: 1}, {spec: 42, partial: 'true'}, {spec: 43, partial: true});
  assert.deepStrictEqual([...state.partialSpecNumbers(graph)], [43]);
});

testCase('an empty wave has no partial Specs', () => {
  assert.deepStrictEqual([...state.partialSpecNumbers(wave())], []);
  assert.deepStrictEqual([...state.partialSpecNumbers({next_wave: {wave1: []}})], []);
});

testCase('a graph without next_wave or wave1 has no partial Specs', () => {
  assert.deepStrictEqual([...state.partialSpecNumbers({})], []);
  assert.deepStrictEqual([...state.partialSpecNumbers(null)], []);
  assert.deepStrictEqual([...state.partialSpecNumbers({next_wave: {}})], []);
});

testCase('spec numbers come back as numbers', () => {
  assert.deepStrictEqual([...state.partialSpecNumbers(wave({spec: '51', partial: true}))], [51]);
});

// --- Launch state auto_land default --------------------------------------
//
// A registered repository lands unattended unless its Launch state says the
// literal boolean false (票 #244). A missing field, state that could not be
// read or parsed (the caller passes null), or any other value keeps the
// default of landing unattended.

testCase('a literal false auto_land withholds unattended landing', () => {
  assert.strictEqual(state.isAutoLandAllowed({auto_land: false}), false);
});

testCase('an explicit true auto_land allows unattended landing', () => {
  assert.strictEqual(state.isAutoLandAllowed({auto_land: true}), true);
});

testCase('a Launch state without auto_land allows unattended landing', () => {
  assert.strictEqual(state.isAutoLandAllowed({workers: 4, specs: 2, apart: []}), true);
});

testCase('unreadable or unparseable Launch state (null) allows unattended landing', () => {
  assert.strictEqual(state.isAutoLandAllowed(null), true);
  assert.strictEqual(state.isAutoLandAllowed(undefined), true);
});

testCase('a non-boolean auto_land does not withhold unattended landing', () => {
  assert.strictEqual(state.isAutoLandAllowed({auto_land: 'false'}), true);
  assert.strictEqual(state.isAutoLandAllowed({auto_land: 0}), true);
  assert.strictEqual(state.isAutoLandAllowed({auto_land: null}), true);
});

testCase('a non-object Launch state allows unattended landing', () => {
  assert.strictEqual(state.isAutoLandAllowed('false'), true);
  assert.strictEqual(state.isAutoLandAllowed(0), true);
});

// --- Claim status ---------------------------------------------------------

// claim.sh status prints, on its first line, `free`, `active <record JSON>`
// or `interrupted <record JSON|none|raw>`; an empty record prints
// `interrupted ` with a trailing space. claimStatus reads that one line only.

testCase('free normalizes to the free state with no record', () => {
  const claim = state.claimStatus('free');
  assert.strictEqual(claim.state, 'free');
  assert.strictEqual(claim.word, 'free');
  assert.strictEqual(claim.record, null);
});

testCase('active carries the record fields', () => {
  const claim = state.claimStatus('active {"spec":12,"branch":"spec-12","worktree":"/tmp/wt","pid":4242,"pid_start":"Mon","claimed_at":"2026-11-28T00:52:58+0800"}');
  assert.strictEqual(claim.state, 'active');
  assert.deepStrictEqual(claim.record, {
    spec: 12, branch: 'spec-12', worktree: '/tmp/wt', pid: 4242,
    pid_start: 'Mon', claimed_at: '2026-11-28T00:52:58+0800',
    handoff: null, handoff_until_epoch: null,
  });
});

testCase('interrupted with a record keeps the state and reads the fields', () => {
  const claim = state.claimStatus('interrupted {"spec":19,"branch":"spec-19","worktree":"/tmp/wt"}');
  assert.strictEqual(claim.state, 'interrupted');
  assert.strictEqual(claim.record.worktree, '/tmp/wt');
});

testCase('interrupted none has no record', () => {
  const claim = state.claimStatus('interrupted none');
  assert.strictEqual(claim.state, 'interrupted');
  assert.strictEqual(claim.record, null);
});

testCase('interrupted with an empty record (trailing space) has no record', () => {
  const claim = state.claimStatus('interrupted ');
  assert.strictEqual(claim.state, 'interrupted');
  assert.strictEqual(claim.record, null);
});

testCase('an empty line is unknown, never free', () => {
  assert.strictEqual(state.claimStatus('').state, 'unknown');
  assert.strictEqual(state.claimStatus('   ').state, 'unknown');
  assert.strictEqual(state.claimStatus('').record, null);
});

testCase('a missing line is unknown, never free', () => {
  assert.strictEqual(state.claimStatus(null).state, 'unknown');
  assert.strictEqual(state.claimStatus(undefined).state, 'unknown');
});

testCase('an unrecognized status word is unknown and keeps the raw word', () => {
  const claim = state.claimStatus('garbage {"spec":1}');
  assert.strictEqual(claim.state, 'unknown');
  assert.strictEqual(claim.word, 'garbage');
  assert.strictEqual(claim.record, null);
});

testCase('active with damaged JSON keeps the state but has no record', () => {
  const claim = state.claimStatus('active {not json');
  assert.strictEqual(claim.state, 'active');
  assert.strictEqual(claim.record, null);
});

testCase('a non-object JSON value is not a record', () => {
  assert.strictEqual(state.claimStatus('active []').record, null);
  assert.strictEqual(state.claimStatus('active 42').record, null);
  assert.strictEqual(state.claimStatus('active null').record, null);
});

testCase('missing fields normalize to null', () => {
  const claim = state.claimStatus('active {}');
  assert.deepStrictEqual(claim.record, {
    spec: null, branch: null, worktree: null, pid: null,
    pid_start: null, claimed_at: null, handoff: null, handoff_until_epoch: null,
  });
});

testCase('only fresh or resume is a handoff mode', () => {
  assert.strictEqual(state.claimStatus('active {"handoff":"fresh"}').record.handoff, 'fresh');
  assert.strictEqual(state.claimStatus('active {"handoff":"resume"}').record.handoff, 'resume');
  assert.strictEqual(state.claimStatus('active {"handoff":"other"}').record.handoff, null);
  assert.strictEqual(state.claimStatus('active {"handoff":true}').record.handoff, null);
});

testCase('a positive integer pid starts a claim', () => {
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {"pid":4242}')), true);
});

testCase('a null, missing, zero or non-integer pid does not start a claim', () => {
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {"pid":null}')), false);
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {}')), false);
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {"pid":0}')), false);
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {"pid":-3}')), false);
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {"pid":1.5}')), false);
  assert.strictEqual(state.isClaimStarted(state.claimStatus('active {"pid":"4242"}')), false);
});

testCase('a Handoff reservation with a null pid is not started', () => {
  const claim = state.claimStatus('active {"pid":null,"handoff":"fresh","handoff_until_epoch":2000}');
  assert.strictEqual(state.isClaimStarted(claim), false);
});

testCase('free and unknown claims are not started', () => {
  assert.strictEqual(state.isClaimStarted(state.claimStatus('free')), false);
  assert.strictEqual(state.isClaimStarted(state.claimStatus('')), false);
  assert.strictEqual(state.isClaimStarted(null), false);
});

testCase('a handoff reservation is live before its expiry and not at or after it', () => {
  const claim = state.claimStatus('active {"pid":null,"handoff":"fresh","handoff_until_epoch":2000}');
  assert.strictEqual(state.handoffReservationLive(claim, 1999), true);
  assert.strictEqual(state.handoffReservationLive(claim, 2000), false);
  assert.strictEqual(state.handoffReservationLive(claim, 2001), false);
});

testCase('a resume handoff is live the same way', () => {
  const claim = state.claimStatus('active {"pid":null,"handoff":"resume","handoff_until_epoch":2000}');
  assert.strictEqual(state.handoffReservationLive(claim, 1500), true);
});

testCase('a non-handoff record has no live reservation', () => {
  assert.strictEqual(state.handoffReservationLive(state.claimStatus('active {"pid":4242}'), 0), false);
  assert.strictEqual(state.handoffReservationLive(state.claimStatus('active {"handoff":"other","handoff_until_epoch":2000}'), 1000), false);
  assert.strictEqual(state.handoffReservationLive(state.claimStatus('free'), 0), false);
  assert.strictEqual(state.handoffReservationLive(null, 0), false);
});

testCase('a handoff without a safe integer expiry is not live', () => {
  assert.strictEqual(state.handoffReservationLive(state.claimStatus('active {"handoff":"fresh"}'), 0), false);
  assert.strictEqual(state.handoffReservationLive(state.claimStatus('active {"handoff":"fresh","handoff_until_epoch":"2000"}'), 0), false);
  assert.strictEqual(state.handoffReservationLive(state.claimStatus('active {"handoff":"fresh","handoff_until_epoch":1.5}'), 0), false);
});

testCase('the reservation compares against the caller-supplied time, not a clock', () => {
  const claim = state.claimStatus('active {"handoff":"fresh","handoff_until_epoch":1000000000}');
  assert.strictEqual(state.handoffReservationLive(claim, 0), true);
  assert.strictEqual(state.handoffReservationLive(claim, 4000000000), false);
});

// The installed skill directory is a link to the checkout; the module must
// load by the path relative to the calling script, as board.sh loads
// board-render.js (票 #224 acceptance). Windows uses a junction -- what the
// installer makes, no privilege needed -- and elsewhere a `dir` symlink, so the
// fixture asks for the same link form test-install.sh's fixture_link does. When
// the link cannot be made, Windows prints a line starting with SKIP (test-all.sh
// keeps those in the open) and skips this case; elsewhere it records FAIL,
// because a symlink must work there (scripts/lib-platform.sh:35-37, 票 #112).
const symlinkType = process.platform === 'win32' ? 'junction' : 'dir';
const linkRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'lib-state-link-'));
const linkDir = path.join(linkRoot, 'implement-spec-split');
let linkError = null;
try {
  fs.symlinkSync(__dirname, linkDir, symlinkType);
} catch (error) {
  linkError = error;
}

// Remove the temp link and its directory; a cleanup error is reported, never
// thrown, so it cannot mask a real assertion failure.
function cleanupLink() {
  try {
    if (fs.existsSync(linkDir)) {
      try {
        fs.unlinkSync(linkDir);
      } catch (error) {
        // A Windows junction is a directory reparse point; rmdir removes it.
        fs.rmdirSync(linkDir);
      }
    }
  } catch (error) {
    console.log(`WARN could not remove the temp link: ${error.message}`);
  }
  try {
    if (fs.existsSync(linkRoot)) fs.rmdirSync(linkRoot);
  } catch (error) {
    console.log(`WARN could not remove the temp dir: ${error.message}`);
  }
}

if (linkError && process.platform === 'win32') {
  console.log(`SKIP the module loads through a symlinked skill directory (could not make a Windows junction here: ${linkError.message})`);
  cleanupLink();
} else {
  testCase('the module loads through a symlinked skill directory', () => {
    try {
      assert.strictEqual(linkError, null, `could not make a directory link: ${linkError && linkError.message}`);
      const loaded = require(path.join(linkDir, 'lib-state.js'));
      assert.strictEqual(typeof loaded.isPending, 'function');
      assert.strictEqual(typeof loaded.partialSpecNumbers, 'function');
      assert.strictEqual(typeof loaded.isAutoLandAllowed, 'function');
      assert.strictEqual(loaded.isPending({state: 'open'}), true);
      assert.strictEqual(typeof loaded.claimStatus, 'function');
      assert.strictEqual(typeof loaded.isClaimStarted, 'function');
      assert.strictEqual(typeof loaded.handoffReservationLive, 'function');
      assert.strictEqual(loaded.claimStatus('free').state, 'free');
    } finally {
      cleanupLink();
    }
  });
}

console.log(`Summary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exitCode = 1;
