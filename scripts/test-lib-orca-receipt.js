'use strict';

// Direct tests for scripts/lib-orca-receipt.js (票 #247, 规格 #242): the pure
// decoder of an Orca receipt, starting with the `orca orchestration check`
// mail batch. One fixture directory holds one raw receipt per file, addressed
// by command family and scenario (scripts/testing/orca-fixtures/), and the
// suite calls the module on each: no Orca, no network, no gh/git. The module
// is pure, so these are its contract tests; the caller's own matching rule
// (stage-dispatch's worker_done, a Design session's report path) stays in the
// caller and is only expressed here through the fields each reads.

const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

const modulePath = path.join(__dirname, 'lib-orca-receipt.js');
const receipt = require(modulePath);
const FIXTURES = path.join(__dirname, 'testing', 'orca-fixtures');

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

// One raw receipt, as the fake Orca wrote it.
function fixture(name) {
  return JSON.parse(fs.readFileSync(path.join(FIXTURES, name), 'utf8'));
}

// --- the mail batch -------------------------------------------------------

testCase('a typed worker_done is kind worker_done with its dispatch fields', () => {
  const messages = receipt.checkMessages(fixture('check-typed-worker-done.json'));
  assert.strictEqual(messages.length, 1);
  const [mail] = messages;
  assert.strictEqual(mail.kind, 'worker_done');
  assert.strictEqual(mail.dispatchId, 'ctx_impl_41');
  assert.strictEqual(mail.reportPath, '/runs/implement-41/report.md');
  assert.strictEqual(mail.namesReportPath, true);
  assert.strictEqual(mail.outcome, 'succeeded');
  assert.strictEqual(mail.messageId, 'msg_typed_done');
  assert.strictEqual(mail.payloadMalformed, false);
  assert.strictEqual(mail.payload.dispatchId, 'ctx_impl_41');
  assert.strictEqual(mail.message.type, 'worker_done');
});

testCase('no type but a dispatchId and an outcome is kind dispatch_report', () => {
  const [mail] = receipt.checkMessages(fixture('check-untyped-worker-done.json'));
  assert.strictEqual(mail.kind, 'dispatch_report');
  assert.strictEqual(mail.dispatchId, 'ctx_impl_42');
  assert.strictEqual(mail.outcome, 'succeeded');
  assert.strictEqual(mail.reportPath, 'implement-42/report.md');
  assert.strictEqual(mail.namesReportPath, true);
  assert.strictEqual(mail.messageId, 'msg_untyped_done');
});

testCase('a message of another type that names a report path is kind report', () => {
  const [mail] = receipt.checkMessages(fixture('check-report-path.json'));
  assert.strictEqual(mail.kind, 'report');
  assert.strictEqual(mail.reportPath, '/runs/handoff.md');
  assert.strictEqual(mail.namesReportPath, true);
  assert.strictEqual(mail.dispatchId, '');
  assert.strictEqual(mail.outcome, '');
});

testCase('mail that is no worker_done and names no report path is kind mail', () => {
  const [mail] = receipt.checkMessages(fixture('check-other-mail.json'));
  assert.strictEqual(mail.kind, 'mail');
  assert.strictEqual(mail.dispatchId, 'ctx_other');
  assert.strictEqual(mail.reportPath, '');
  assert.strictEqual(mail.namesReportPath, false);
  assert.strictEqual(mail.outcome, '');
  assert.strictEqual(mail.messageId, 'msg_ask_1');
  assert.strictEqual(mail.message.type, 'ask');
});

testCase('a string payload that will not parse is {} and flagged, as the callers had it', () => {
  const [mail] = receipt.checkMessages(fixture('check-malformed-payload.json'));
  assert.strictEqual(mail.payloadMalformed, true);
  assert.deepStrictEqual(mail.payload, {});
  assert.strictEqual(mail.kind, 'mail');
  assert.strictEqual(mail.dispatchId, '');
  assert.strictEqual(mail.reportPath, '');
  assert.strictEqual(mail.outcome, '');
});

testCase('a message row that is not an object is kept as mail, the boundary the fixed point threw on', () => {
  // The fixed point's message.payload on a null row threw (node exited non-zero,
  // stage-dispatch's exit 6); the decoder swallows that boundary on purpose and
  // hands the row to the caller unchanged, so it reads as mail (exit 8).
  const [mail] = receipt.checkMessages({result: {messages: [null]}});
  assert.strictEqual(mail.kind, 'mail');
  assert.strictEqual(mail.message, null);
  assert.strictEqual(mail.dispatchId, '');
  assert.strictEqual(mail.reportPath, '');
});

testCase('an empty batch is no messages', () => {
  assert.deepStrictEqual(receipt.checkMessages(fixture('check-empty-batch.json')), []);
});

// --- the shapes Orca has been seen to send --------------------------------

testCase('top-level messages are read when result.messages is absent', () => {
  const [mail] = receipt.checkMessages(fixture('check-top-level-messages.json'));
  assert.strictEqual(mail.kind, 'worker_done');
  assert.strictEqual(mail.dispatchId, 'ctx_top');
  assert.strictEqual(mail.reportPath, 'report.md');
  assert.strictEqual(mail.namesReportPath, true);
  assert.strictEqual(mail.messageId, 'msg_top');
  assert.strictEqual(mail.payloadMalformed, false);
  assert.strictEqual(mail.payload.report_path, 'report.md');
});

testCase('a string payload that parses is read: type, id and fields come through', () => {
  const [mail] = receipt.checkMessages(fixture('check-payload-type.json'));
  assert.strictEqual(mail.kind, 'worker_done');
  assert.strictEqual(mail.dispatchId, 'ctx_payload_type');
  assert.strictEqual(mail.outcome, 'succeeded');
  assert.strictEqual(mail.reportPath, 'report.md');
});

testCase('a dispatchId at the message top level does not back the untyped fallback', () => {
  const [mail] = receipt.checkMessages(fixture('check-message-dispatch-id.json'));
  // The payload names no dispatchId, so the untyped fallback does not fire;
  // the message does name a report path, which is what it reads as.
  assert.strictEqual(mail.kind, 'report');
  // The field still falls back to the top-level id for the callers to print.
  assert.strictEqual(mail.dispatchId, 'ctx_top_level');
  assert.strictEqual(mail.outcome, 'failed');
  assert.strictEqual(mail.reportPath, 'report.md');
});

testCase('result.messages wins over top-level messages', () => {
  const root = fixture('check-result-messages-win.json');
  assert.strictEqual(root.messages.length, 1);
  assert.deepStrictEqual(receipt.checkMessages(root), []);
});

testCase('a mixed batch keeps the order and kinds of its messages', () => {
  const messages = receipt.checkMessages(fixture('check-mixed-batch.json'));
  assert.deepStrictEqual(messages.map((mail) => mail.kind), ['worker_done', 'mail']);
  assert.strictEqual(messages[0].messageId, 'msg_done');
  assert.strictEqual(messages[1].messageId, 'msg_ask');
});

testCase('no receipt at all is no messages', () => {
  assert.deepStrictEqual(receipt.checkMessages(null), []);
  assert.deepStrictEqual(receipt.checkMessages({}), []);
});

// --- the batch's timeout flag (审查 Spec 2) -------------------------------
// result.timedOut is the one piece of the batch shell the two waiting paths
// read. The decoder keeps "not timed out" (false) apart from "no receipt at
// all" (null), as the fixed point did: the fixed-point expression threw only
// on a null receipt (stage-dispatch exits 6 on that), and read a receipt
// object with no result object -- or a primitive root -- as "not timed out"
// (exit 7 only on a readable batch with no timeout).

testCase('a timed-out batch reads as timed out', () => {
  assert.strictEqual(receipt.checkTimedOut(fixture('check-timed-out.json')), true);
});

testCase('a readable batch that names no timeout reads as not timed out', () => {
  assert.strictEqual(receipt.checkTimedOut(fixture('check-typed-worker-done.json')), false);
  assert.strictEqual(receipt.checkTimedOut({result: {timedOut: false, messages: []}}), false);
});

testCase('a receipt object with no result object reads as not timed out', () => {
  assert.strictEqual(receipt.checkTimedOut({}), false);
  assert.strictEqual(receipt.checkTimedOut({ok: true}), false);
  assert.strictEqual(receipt.checkTimedOut({result: null}), false);
  assert.strictEqual(receipt.checkTimedOut({result: 'not an object'}), false);
});

testCase('only a null receipt is unreadable; a primitive root is not timed out', () => {
  assert.strictEqual(receipt.checkTimedOut(null), null);
  assert.strictEqual(receipt.checkTimedOut(undefined), null);
  assert.strictEqual(receipt.checkTimedOut('not a receipt'), false);
  assert.strictEqual(receipt.checkTimedOut(7), false);
  assert.strictEqual(receipt.checkTimedOut(true), false);
});

testCase('the module requires no other module and reads no environment', () => {
  const source = fs.readFileSync(modulePath, 'utf8');
  assert.strictEqual(/\brequire\s*\(/.test(source), false, 'the module must not load any other module');
  assert.strictEqual(/\bprocess\s*\.\s*env\b/.test(source), false, 'the module must not read the environment');
  assert.strictEqual(/\bchild_process\b/.test(source), false, 'the module must not start a process');
});

// The installed skill directory is a link to the checkout; the module must
// load by the path relative to the calling script, as board.sh loads
// board-render.js (票 #247 acceptance). Windows uses a junction -- what the
// installer makes, no privilege needed -- and elsewhere a `dir` symlink, so the
// fixture asks for the same link form test-lib-state.js's fixture does. When
// the link cannot be made, Windows prints a line starting with SKIP (test-all.sh
// keeps those in the open) and skips this case; elsewhere it records FAIL,
// because a symlink must work there (scripts/lib-platform.sh:35-37, 票 #112).
const symlinkType = process.platform === 'win32' ? 'junction' : 'dir';
const linkRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'lib-orca-receipt-link-'));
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
      const loaded = require(path.join(linkDir, 'lib-orca-receipt.js'));
      assert.strictEqual(typeof loaded.checkMessages, 'function');
      const [mail] = loaded.checkMessages(fixture('check-typed-worker-done.json'));
      assert.strictEqual(mail.kind, 'worker_done');
    } finally {
      cleanupLink();
    }
  });
}

// --- the Design session's reading of a batch (票 #248) --------------------
//
// A Design session calls a message its worker_done when the receipt names a
// report path; which path is its handoff is the caller's own exact-match test.
// These cases pin the field the caller reads (namesReportPath) and the path,
// for the shapes a Design session's wait has seen: its handoff, a wrong
// handoff, an escalation or question that names none, a string payload that
// will not parse, and a mixed batch.

testCase('a report path names a path even when it is not this wait\'s handoff', () => {
  const [mail] = receipt.checkMessages(fixture('check-design-wrong-report.json'));
  assert.strictEqual(mail.namesReportPath, true);
  assert.strictEqual(mail.reportPath, '/runs/other/handoff.md');
});

testCase('the snake_case report_path names a report path too', () => {
  const [mail] = receipt.checkMessages(fixture('check-design-report-path-snake.json'));
  assert.strictEqual(mail.namesReportPath, true);
  assert.strictEqual(mail.reportPath, '/runs/design/handoff.md');
  assert.strictEqual(mail.message.payload.report_path, '/runs/design/handoff.md');
});

testCase('an escalation that names no report path is no worker_done', () => {
  const [mail] = receipt.checkMessages(fixture('check-design-escalation-no-report.json'));
  assert.strictEqual(mail.namesReportPath, false);
  assert.strictEqual(mail.reportPath, '');
  assert.strictEqual(mail.kind, 'mail');
});

testCase('a question that names no report path is no worker_done', () => {
  const [mail] = receipt.checkMessages(fixture('check-design-question-no-report.json'));
  assert.strictEqual(mail.namesReportPath, false);
  assert.strictEqual(mail.reportPath, '');
  assert.strictEqual(mail.kind, 'mail');
});

testCase('a string payload that will not parse names no report path, as before', () => {
  const [mail] = receipt.checkMessages(fixture('check-design-malformed-payload.json'));
  assert.strictEqual(mail.payloadMalformed, true);
  assert.deepStrictEqual(mail.payload, {});
  assert.strictEqual(mail.namesReportPath, false);
  assert.strictEqual(mail.reportPath, '');
});

testCase('a mixed Design session batch keeps each verdict apart', () => {
  const messages = receipt.checkMessages(fixture('check-design-mixed-batch.json'));
  assert.deepStrictEqual(messages.map((mail) => mail.namesReportPath), [true, false, false]);
  assert.deepStrictEqual(messages.map((mail) => mail.payloadMalformed), [false, false, true]);
  assert.deepStrictEqual(messages.map((mail) => mail.reportPath), ['/runs/design/handoff.md', '', '']);
});

testCase('the message is passed through as Orca gave it, for printing unchanged', () => {
  const root = fixture('check-design-escalation-no-report.json');
  const [mail] = receipt.checkMessages(root);
  assert.strictEqual(mail.message, root.result.messages[0]);
  assert.strictEqual(JSON.stringify(mail.message), JSON.stringify(root.result.messages[0]));
});

// --- worker-show receipts (票 #249) ---------------------------------------
// The fields the release (stage-dispatch), the session close (close-self) and
// the keeper read, laid out by the one decoder. A concise record carries its
// state and stage at result.state and result.stage; a full record -- the one
// the provider model comes from -- keeps them under result.worker instead, and
// this module does not fold those into state and stage: the callers' settled
// tests only ever consume the concise receipt and must keep doing so. The
// verdicts themselves (settled, live, exited, released) stay in the callers;
// these cases pin only the fields they read.

testCase('a settled receipt carries the state, stage and terminal the callers read', () => {
  const show = receipt.workerShow(fixture('worker-show-settled.json'));
  assert.strictEqual(show.state, 'succeeded');
  assert.strictEqual(show.stage, 'settled');
  assert.strictEqual(show.liveness, 'exited');
  assert.strictEqual(show.terminal, 'term_settled');
  assert.strictEqual(show.terminalState, 'retained');
  assert.strictEqual(show.providerModel, null);
});

testCase('settled, succeeded and failed receipts all read as settled', () => {
  for (const name of ['worker-show-settled.json', 'worker-show-succeeded.json', 'worker-show-failed.json']) {
    const show = receipt.workerShow(fixture(name));
    assert.ok(/settled|succeeded|failed/.test(`${show.stage} ${show.state}`), `${name} reads as settled`);
  }
  const live = receipt.workerShow(fixture('worker-show-live.json'));
  assert.strictEqual(/settled|succeeded|failed/.test(`${live.stage} ${live.state}`), false);
});

testCase('live, exited and an unverifiable worker are told apart by liveness', () => {
  assert.strictEqual(receipt.workerShow(fixture('worker-show-live.json')).liveness, 'live');
  const exited = receipt.workerShow(fixture('worker-show-exited.json'));
  assert.strictEqual(exited.liveness, 'exited');
  assert.strictEqual(exited.terminal, 'term_exited');
  const unknown = receipt.workerShow(fixture('worker-show-unverifiable.json'));
  assert.strictEqual(unknown.liveness, 'unknown');
  assert.strictEqual(unknown.terminal, '');
  assert.strictEqual(unknown.terminalState, '');
});

testCase('a released terminal is an empty handle with terminalState released', () => {
  const show = receipt.workerShow(fixture('worker-show-released-terminal.json'));
  assert.strictEqual(show.terminal, '');
  assert.strictEqual(show.terminalState, 'released');
});

testCase('a receipt naming no terminal and no state falls back to empty strings', () => {
  const show = receipt.workerShow(fixture('worker-show-no-terminal-no-state.json'));
  assert.strictEqual(show.state, '');
  assert.strictEqual(show.stage, 'dispatched');
  assert.strictEqual(show.terminal, '');
  assert.strictEqual(show.terminalState, '');
});

testCase('a full record names the provider model; its worker state is not the concise state', () => {
  const raw = fixture('worker-show-full-provider.json');
  const show = receipt.workerShow(raw);
  assert.strictEqual(show.providerModel, 'claude-opus-4-8');
  // The full record keeps state and stage under result.worker: they are not
  // folded into the concise fields the settled tests read.
  assert.strictEqual(raw.result.worker.state, 'succeeded');
  assert.strictEqual(show.state, '');
  assert.strictEqual(show.stage, '');
});

testCase('a full record with no provider reads no model', () => {
  assert.strictEqual(receipt.workerShow(fixture('worker-show-full-no-provider.json')).providerModel, null);
});

testCase('a top-level projection backs the provider model when result names none', () => {
  assert.strictEqual(
    receipt.workerShow(fixture('worker-show-full-top-level-provider.json')).providerModel,
    'glm-5.4',
  );
});

testCase('no receipt at all is empty fields and no model', () => {
  const empty = {state: '', stage: '', liveness: '', terminal: '', terminalState: '', providerModel: null};
  assert.deepStrictEqual(receipt.workerShow(null), empty);
  assert.deepStrictEqual(receipt.workerShow({}), empty);
});

// --- worker-list pages (票 #250) ------------------------------------------
// One page of `orca orchestration worker-list --json`, laid out as the worker
// rows the two callers match on (dispatchId, terminal, terminalState,
// workspace) plus the cursor of the next page. Deciding which worker a page
// holds -- close-self matches this terminal, keeper matches a real worktree
// path -- and how many pages to walk stay in the callers; these cases pin only
// the shape the decoder hands them.

testCase('a page with a next cursor keeps its rows and the cursor', () => {
  const page = receipt.workerListPage(fixture('worker-list-page-with-next-cursor.json'));
  assert.ok(page, 'a page with a workers array parses');
  assert.strictEqual(page.nextCursor, 'c2');
  assert.deepStrictEqual(page.workers.map((worker) => worker.dispatchId), ['ctx_page1_a', 'ctx_page1_b']);
  assert.deepStrictEqual(page.workers[0], {
    dispatchId: 'ctx_page1_a',
    terminal: 'term_ctx_page1_a',
    terminalState: 'active',
    workspace: 'repo_test::/worktrees/spec-242-t250',
  });
  assert.strictEqual(page.workers[1].terminalState, 'retained');
});

testCase('the last page names no next cursor', () => {
  const page = receipt.workerListPage(fixture('worker-list-last-page.json'));
  assert.strictEqual(page.nextCursor, null);
  assert.strictEqual(page.workers.length, 1);
  assert.strictEqual(page.workers[0].dispatchId, 'ctx_last');
  assert.strictEqual(page.workers[0].terminal, 'term_ctx_last');
});

testCase('a page with no workers is an empty list and no cursor', () => {
  const page = receipt.workerListPage(fixture('worker-list-empty.json'));
  assert.deepStrictEqual(page.workers, []);
  assert.strictEqual(page.nextCursor, null);
});

testCase('a row with no dispatchId is kept and reads as an empty id', () => {
  const page = receipt.workerListPage(fixture('worker-list-missing-dispatch-id.json'));
  assert.strictEqual(page.workers.length, 2);
  const [missing, present] = page.workers;
  assert.strictEqual(missing.dispatchId, '');
  // The rest of the row still comes through, so a caller can tell it apart.
  assert.strictEqual(missing.terminal, 'term_no_dispatch');
  assert.strictEqual(missing.terminalState, 'retained');
  assert.strictEqual(missing.workspace, 'repo_test::/worktrees/spec-242-t250');
  assert.strictEqual(present.dispatchId, 'ctx_has_id');
});

testCase('a row that is not an object is skipped', () => {
  const page = receipt.workerListPage(fixture('worker-list-row-not-object.json'));
  assert.strictEqual(page.workers.length, 1);
  assert.strictEqual(page.workers[0].dispatchId, 'ctx_ok');
  assert.strictEqual(page.workers[0].terminalState, '');
  assert.strictEqual(page.workers[0].workspace, '');
});

testCase('a page whose workers is no array cannot be parsed', () => {
  assert.strictEqual(receipt.workerListPage(fixture('worker-list-unparseable.json')), null);
});

testCase('no receipt, no result or no workers at all cannot be parsed', () => {
  assert.strictEqual(receipt.workerListPage(null), null);
  assert.strictEqual(receipt.workerListPage({}), null);
  assert.strictEqual(receipt.workerListPage({result: null}), null);
  assert.strictEqual(receipt.workerListPage({result: {nextCursor: 'c2'}}), null);
});

console.log(`Summary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exitCode = 1;
