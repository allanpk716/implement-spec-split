'use strict';

// Direct tests for scripts/lib-state.js (票 #224, 规格 #222): the one place
// that defines a Pending ticket, the reading of the first wave's partial
// Specs, (票 #245, 规格 #241) the reading of `git worktree list --porcelain`
// and the classification of `spec-<n>` branches, and (票 #246, 规格 #241) the
// recognizing, sorting and naming of a Spec Run root. One fixture: a directory
// link the module is required through. No network, no gh/git/Orca: the module
// is pure, so the suite calls node on it directly (票 #224 acceptance).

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

// --- worktree identities --------------------------------------------------
//
// `git worktree list --porcelain` is blocks of a `worktree <path>` line and,
// unless the worktree is detached, a `branch <ref>` line, separated by a blank
// line; git lists the main worktree first (票 #245; 规格 #241).

function porcelain(...blocks) {
  return blocks.length ? blocks.join('\n\n') + '\n' : '';
}

const mainAndSpec = porcelain(
  'worktree /repo\nHEAD abc\nbranch refs/heads/main',
  'worktree /repo/spec-1\nHEAD def\nbranch refs/heads/spec-1',
);

testCase('porcelain parses paths and branches, the first entry is main', () => {
  assert.deepStrictEqual(state.worktreeIdentities(mainAndSpec), [
    {path: '/repo', branch: 'refs/heads/main', isMain: true},
    {path: '/repo/spec-1', branch: 'refs/heads/spec-1', isMain: false},
  ]);
});

testCase('a Ticket branch parses like any other branch', () => {
  assert.deepStrictEqual(
    state.worktreeIdentities(porcelain('worktree /repo\nbranch refs/heads/spec-2-t3')),
    [{path: '/repo', branch: 'refs/heads/spec-2-t3', isMain: true}],
  );
});

testCase('a detached worktree has no branch and is not main when it comes later', () => {
  const identities = state.worktreeIdentities(porcelain(
    'worktree /repo\nbranch refs/heads/main',
    'worktree /repo/detached\nHEAD abc\ndetached',
  ));
  assert.deepStrictEqual(identities[1], {path: '/repo/detached', branch: '', isMain: false});
});

testCase('an empty porcelain text has no identities', () => {
  assert.deepStrictEqual(state.worktreeIdentities(''), []);
  assert.deepStrictEqual(state.worktreeIdentities(null), []);
});

testCase('a trailing blank block after the last record adds no identity', () => {
  // Real `git worktree list --porcelain` puts a blank line after every record,
  // so the text ends in a blank block; it must be skipped, not parsed.
  assert.deepStrictEqual(state.worktreeIdentities(mainAndSpec + '\n'), [
    {path: '/repo', branch: 'refs/heads/main', isMain: true},
    {path: '/repo/spec-1', branch: 'refs/heads/spec-1', isMain: false},
  ]);
});

testCase('the main worktree is the first entry', () => {
  assert.deepStrictEqual(
    state.mainWorktree(state.worktreeIdentities(mainAndSpec)),
    {path: '/repo', branch: 'refs/heads/main', isMain: true},
  );
  assert.strictEqual(state.mainWorktree([]), null);
  assert.strictEqual(state.mainWorktree(null), null);
});

// --- branch identity ------------------------------------------------------

testCase('a Spec branch is exactly spec-<n>', () => {
  assert.deepStrictEqual(state.branchIdentity('refs/heads/spec-1'), {kind: 'spec', spec: 1, ticket: null});
  assert.deepStrictEqual(state.branchIdentity('spec-42'), {kind: 'spec', spec: 42, ticket: null});
});

testCase('a Ticket branch is spec-<n>-t<m>', () => {
  assert.deepStrictEqual(state.branchIdentity('refs/heads/spec-1-t2'), {kind: 'ticket', spec: 1, ticket: 2});
});

testCase('a leading zero is not a pipeline branch', () => {
  assert.deepStrictEqual(state.branchIdentity('refs/heads/spec-01'), {kind: 'other', spec: null, ticket: null});
});

testCase('unrelated branch names are not pipeline branches', () => {
  assert.deepStrictEqual(state.branchIdentity('refs/heads/main'), {kind: 'other', spec: null, ticket: null});
  assert.deepStrictEqual(state.branchIdentity('refs/heads/feature/x'), {kind: 'other', spec: null, ticket: null});
  assert.deepStrictEqual(state.branchIdentity(''), {kind: 'other', spec: null, ticket: null});
});

// --- which Spec a branch belongs to --------------------------------------

testCase('a branch belongs to the Spec its name names', () => {
  assert.strictEqual(state.specBranchNumber('spec-1'), 1);
  assert.strictEqual(state.specBranchNumber('spec-1-t2'), 1);
  assert.strictEqual(state.specBranchNumber('refs/heads/spec-370-old'), 370);
});

testCase('a branch outside spec-<n> belongs to no Spec', () => {
  assert.strictEqual(state.specBranchNumber('spec-01'), null);
  assert.strictEqual(state.specBranchNumber('main'), null);
  assert.strictEqual(state.specBranchNumber('feature/x'), null);
  assert.strictEqual(state.specBranchNumber(''), null);
});

// --- the worktree holding a Spec branch ----------------------------------

testCase('the worktree holding a Spec branch is found by its exact branch', () => {
  const identities = state.worktreeIdentities(porcelain(
    'worktree /repo\nbranch refs/heads/main',
    'worktree /repo/spec-1\nbranch refs/heads/spec-1',
    'worktree /repo/spec-1-t2\nbranch refs/heads/spec-1-t2',
  ));
  assert.strictEqual(state.worktreeForSpec(identities, 1), '/repo/spec-1');
});

testCase('a Spec branch no worktree holds is not found', () => {
  const identities = state.worktreeIdentities(porcelain('worktree /repo\nbranch refs/heads/main'));
  assert.strictEqual(state.worktreeForSpec(identities, 1), null);
  assert.strictEqual(state.worktreeForSpec(null, 1), null);
});

testCase('a detached worktree never matches a Spec branch', () => {
  const identities = state.worktreeIdentities(porcelain('worktree /repo\nHEAD abc\ndetached'));
  assert.strictEqual(state.worktreeForSpec(identities, 1), null);
});

// --- Spec Run root names --------------------------------------------------
//
// A Run root is `<repo>-<spec>-<YYYYmmdd>-<HHMM>` (GLOSSARY.md "Spec Run
// root"); a sibling repository's Run root is kept out by identity, not by a
// prefix match (票 #246; 规格 #241).

testCase('a Run root name parses into repo, spec and timestamp', () => {
  assert.deepStrictEqual(state.runRootIdentity('repo-7-20261208-2317'),
    {repo: 'repo', spec: 7, timestamp: '20261208-2317'});
  assert.deepStrictEqual(state.runRootIdentity('implement-spec-split-241-20261208-2317'),
    {repo: 'implement-spec-split', spec: 241, timestamp: '20261208-2317'});
});

testCase('a multi-digit Spec number parses', () => {
  assert.deepStrictEqual(state.runRootIdentity('repo-370-20261208-2317'),
    {repo: 'repo', spec: 370, timestamp: '20261208-2317'});
});

testCase('a sibling repository prefix is not this repository\'s Run root', () => {
  // `foo-1-8-<ts>` is repo foo-1's spec 8, never repo foo's spec 1.
  assert.deepStrictEqual(state.runRootIdentity('foo-1-8-20261208-2317'),
    {repo: 'foo-1', spec: 8, timestamp: '20261208-2317'});
  assert.deepStrictEqual(state.runRootNames(['foo-1-8-20261208-2317'], 'foo', 1), []);
  assert.strictEqual(state.newestRunRoot(['foo-1-8-20261208-2317'], 'foo', 1), null);
  assert.deepStrictEqual(state.runRootNames(['foo-1-8-20261208-2317'], 'foo-1', 8),
    ['foo-1-8-20261208-2317']);
});

testCase('names that are not Run roots are not identities', () => {
  assert.strictEqual(state.runRootIdentity('repo-7'), null);
  assert.strictEqual(state.runRootIdentity('repo-7-notadate-2317'), null);
  assert.strictEqual(state.runRootIdentity('repo-x-20261208-2317'), null);
  assert.strictEqual(state.runRootIdentity('repo-7-2026120-2317'), null); // seven-digit date
  assert.strictEqual(state.runRootIdentity('repo-7-202612081-2317'), null); // nine-digit date
  assert.strictEqual(state.runRootIdentity('repo-07-20261208-2317'), null); // leading zero
  assert.strictEqual(state.runRootIdentity(''), null);
  assert.strictEqual(state.runRootIdentity(null), null);
});

testCase('Run roots for one repository and Spec sort by name, the newest last', () => {
  const names = [
    'repo-7-20261208-2317',
    'repo-7-20260101-0000',
    'repo-7-20261208-2300',
    'repo-70-20261231-2359',
  ];
  assert.deepStrictEqual(state.runRootNames(names, 'repo', 7), [
    'repo-7-20260101-0000',
    'repo-7-20261208-2300',
    'repo-7-20261208-2317',
  ]);
  assert.strictEqual(state.newestRunRoot(names, 'repo', 7), 'repo-7-20261208-2317');
});

testCase('an empty list has no Run root and no newest', () => {
  assert.deepStrictEqual(state.runRootNames([], 'repo', 7), []);
  assert.strictEqual(state.newestRunRoot([], 'repo', 7), null);
  assert.deepStrictEqual(state.runRootNames(null, 'repo', 7), []);
  assert.strictEqual(state.newestRunRoot(null, 'repo', 7), null);
});

testCase('a parsed Run root name round-trips through the name constructor', () => {
  const name = 'repo-241-20261208-2317';
  const identity = state.runRootIdentity(name);
  assert.strictEqual(state.runRootName(identity.repo, identity.spec, identity.timestamp), name);
});

// Whether a terminal Orca lists has a live agent in it (规格 #281 票 #282; US9 /
// US10): the predicate the sweep's Landed cleanup and pipeline-status share is
// `connected && !orphaned && agentIdentity`, and every part must matter on its
// own, or an attended session is killed (or a dead tab kept forever).
testCase('a terminal has a live agent only when connected, not orphaned and named', () => {
  // All three present: live.
  assert.strictEqual(state.isLiveAgentTerminal({connected: true, orphaned: false, agentIdentity: 'agent-1'}), true);
  // A disconnected terminal names an agent that is no longer there: not live.
  assert.strictEqual(state.isLiveAgentTerminal({connected: false, orphaned: false, agentIdentity: 'agent-1'}), false);
  // An orphaned terminal (its worktree is gone): not live, even when still
  // connected and still naming an agent.
  assert.strictEqual(state.isLiveAgentTerminal({connected: true, orphaned: true, agentIdentity: 'agent-1'}), false);
  // A terminal with no agentIdentity (a plain shell): not live.
  assert.strictEqual(state.isLiveAgentTerminal({connected: true, orphaned: false, agentIdentity: ''}), false);
  // No terminal at all: not live.
  assert.strictEqual(state.isLiveAgentTerminal(null), false);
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
      assert.strictEqual(typeof loaded.worktreeIdentities, 'function');
      assert.strictEqual(typeof loaded.branchIdentity, 'function');
      assert.strictEqual(typeof loaded.specBranchNumber, 'function');
      assert.strictEqual(typeof loaded.worktreeForSpec, 'function');
      assert.strictEqual(typeof loaded.mainWorktree, 'function');
      assert.strictEqual(typeof loaded.isLiveAgentTerminal, 'function');
      assert.strictEqual(typeof loaded.runRootIdentity, 'function');
      assert.strictEqual(typeof loaded.runRootNames, 'function');
      assert.strictEqual(typeof loaded.newestRunRoot, 'function');
      assert.strictEqual(typeof loaded.runRootName, 'function');
      assert.strictEqual(loaded.claimStatus('free').state, 'free');
      assert.strictEqual(loaded.worktreeIdentities(mainAndSpec)[1].path, '/repo/spec-1');
    } finally {
      cleanupLink();
    }
  });
}

console.log(`Summary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exitCode = 1;
