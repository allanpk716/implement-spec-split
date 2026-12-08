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
    } finally {
      cleanupLink();
    }
  });
}

console.log(`Summary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exitCode = 1;
