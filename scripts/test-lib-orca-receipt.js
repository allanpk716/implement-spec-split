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

testCase('a dispatchId at the message top level backs the untyped fallback', () => {
  const [mail] = receipt.checkMessages(fixture('check-message-dispatch-id.json'));
  assert.strictEqual(mail.kind, 'dispatch_report');
  assert.strictEqual(mail.dispatchId, 'ctx_top_level');
  assert.strictEqual(mail.outcome, 'failed');
  assert.strictEqual(mail.reportPath, 'report.md');
});

testCase('result.messages wins over top-level messages', () => {
  const root = fixture('check-top-level-messages.json');
  root.result = {messages: []};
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

console.log(`Summary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exitCode = 1;
