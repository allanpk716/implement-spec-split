'use strict';

// The Orca receipt decoder (票 #247; 规格 #242): the one place that turns the
// JSON of an Orca receipt into the stable internal shape its callers match on.
// This file holds the `orca orchestration check` mail batch (#247), the
// worker-show receipt (#249) and the worker-list page (#250), each its own
// function.
// Pure functions over the value a caller already read: no I/O, no gh, git or
// Orca, no other module. A caller loads it by the path relative to its own
// directory, the way board.sh loads board-render.js, so it also loads from the
// installed skill directory (a symlink to the checkout).
//
// checkMessages takes the parsed check receipt (the caller parses the file it
// saved, as stage-dispatch.sh already did) and returns one object per message,
// in the batch's order:
//
//   kind              what the receipt itself shows, never a caller's verdict
//   dispatchId        payload.dispatchId ?? message.dispatchId, a string
//   reportPath        payload.reportPath ?? payload.report_path, a string
//                     ("" when the message names none)
//   namesReportPath   whether the receipt names a report path as a string: the
//                     Design session's worker_done test reads this
//   outcome           payload.outcome, a string
//   messageId         message.id ?? message.messageId, a string
//   payload           the parsed payload ({} when absent, or when a string
//                     payload will not parse -- the callers' old behaviour)
//   payloadMalformed  true exactly when a string payload failed to parse
//   message           the message as Orca gave it, for printing it unchanged
//
// kind is one of four structural values:
//   worker_done      the message's type is `worker_done` (in the message or
//                    its payload)
//   dispatch_report  no type, but the payload holds both a dispatchId and an
//                    outcome: stage-dispatch reads this as a worker_done too
//   report           any other message that names a report path
//   mail             anything else
// The two worker_done criteria stay the callers' own: stage-dispatch matches
// worker_done or dispatch_report, and a Design session matches
// namesReportPath. This module only lays the structure out.
//
// A dispatchId at the message's top level is still read into the dispatchId
// field (for printing and for the callers' own matching), but it does not
// back the untyped fallback: the fixed-point record_worker_done required the
// dispatchId in the payload, and a message shaped otherwise is mail to
// handle, not a worker_done.

// A field Orca sent is its string form; a missing (or null) one is "".
const field = (value) => (value === undefined || value === null ? '' : String(value));

function normalizeMessage(message) {
  const source = message && typeof message === 'object' ? message : {};
  let payload = source.payload;
  let payloadMalformed = false;
  if (typeof payload === 'string') {
    try {
      payload = JSON.parse(payload);
    } catch (_) {
      payload = {};
      payloadMalformed = true;
    }
  }
  payload = payload ?? {};
  // The type, dispatch id and outcome are read as the raw values were: the
  // untyped fallback turns on their truthiness, not on their String() form,
  // and only the payload's dispatchId backs it (the dispatchId field below
  // still falls back to the message's top level for the callers to print).
  const type = source.type ?? payload.type;
  const dispatchIdRaw = payload.dispatchId ?? source.dispatchId;
  const named = payload.reportPath ?? payload.report_path;
  const namesReportPath = typeof named === 'string';
  let kind = 'mail';
  if (type === 'worker_done') kind = 'worker_done';
  else if (!type && payload.dispatchId && payload.outcome) kind = 'dispatch_report';
  else if (namesReportPath) kind = 'report';
  return {
    kind,
    dispatchId: String(dispatchIdRaw ?? ''),
    reportPath: String(named ?? ''),
    namesReportPath,
    outcome: String(payload.outcome ?? ''),
    messageId: String(source.id ?? source.messageId ?? ''),
    payload,
    payloadMalformed,
    message,
  };
}

// The messages of one check receipt. result.messages is the batch Orca returns;
// a top-level messages (an older or flatter receipt) is read when that is
// absent, exactly as the callers did.
function checkMessages(receipt) {
  const root = receipt && typeof receipt === 'object' ? receipt : {};
  const messages = root.result?.messages ?? root.messages ?? [];
  const normalized = [];
  for (const message of messages) normalized.push(normalizeMessage(message));
  return normalized;
}

// The check batch's timeout flag, the one piece of the batch shell the two
// waiting paths act on (stage-dispatch and a Design session): result.timedOut.
// Returns the boolean when the batch can be read, and null when it cannot --
// no receipt object at all, no result object, or a result that is not an
// object. The two are deliberately distinct: a caller must not read "could
// not read this batch" as "not timed out", which is how a receipt that is not
// there would silently turn a timeout into a wait again.
//
// A readable result that names no timedOut (or a non-boolean one) has not
// timed out: Orca's receipts that carry a worker_done name only result.messages,
// and the fixed-point wait read them as no timeout, going on to the
// another-dispatch / retry verdict. Only the shell being absent is null.
function checkTimedOut(receipt) {
  const root = receipt && typeof receipt === 'object' ? receipt : null;
  const result = root && root.result && typeof root.result === 'object' ? root.result : null;
  if (!result) return null;
  return result.timedOut === true;
}

// worker-show (票 #249): the one shape the release (stage-dispatch), the
// session close (close-self) and the keeper read. workerShow takes the parsed
// receipt the caller already got through lib-orca.sh's worker-show wrapper
// (concise, or --full) and returns the fields those callers act on:
//
//   state          result.state, the concise receipt's state ("" when absent)
//   stage          result.stage, the concise receipt's stage ("" when absent)
//   liveness       result.liveness ("" when absent)
//   terminal       result.terminal, the handle Orca names now ("" when absent,
//                  as for a terminal Orca has already released)
//   terminalState  result.terminalState ("" when absent)
//   providerModel  the model a full record's projection names, a string, or
//                  null when no model can be read
//
// The concise and the full receipt are not the same shape. The settled tests
// read the concise one, whose state and stage sit at result.state/result.stage.
// A full record -- the one the provider model comes from -- keeps state and
// stage under result.worker instead; those are deliberately not folded into
// state/stage, because the callers' settled verdicts are the concise
// receipt's, and this module must not hand them a new criterion. Only the
// provider is read from a full record (result.projection.provider.model, or
// the top-level projection.provider.model of an older or flatter receipt).
// The verdicts themselves (settled, live, exited, released) stay in the
// callers; this module only lays the fields out, as checkMessages does for mail.
function workerShow(receipt) {
  const root = receipt && typeof receipt === 'object' ? receipt : {};
  const result = root.result && typeof root.result === 'object' ? root.result : {};
  const projection = (holder) => (holder && typeof holder === 'object' ? holder.provider : undefined);
  const provider = projection(result.projection) ?? projection(root.projection);
  let providerModel = null;
  if (provider && typeof provider === 'object' && provider.model !== undefined && provider.model !== null) {
    providerModel = String(provider.model);
  }
  return {
    state: field(result.state),
    stage: field(result.stage),
    liveness: field(result.liveness),
    terminal: field(result.terminal),
    terminalState: field(result.terminalState),
    providerModel,
  };
}

// worker-list (票 #250): one page of `orca orchestration worker-list --json`,
// the shape both the session close (close-self) and the keeper walk. Workers
// take the parsed receipt the caller already read and returns the rows those
// callers match on, or null for a page that cannot be read at all:
//
//   workers      one row per worker, in the page's order, each with
//                  dispatchId     the dispatch, "" when the row names none
//                  terminal       the agent terminal, "" when absent
//                  terminalState  "" when absent; "released" is a worker
//                                 Orca has already let go
//                  workspace      the raw `<repo-id>::<path>` string, "" when
//                                 absent -- splitting it and canonicalising the
//                                 path are the keeper's own I/O and stay there
//                A row that is not an object is skipped, as the callers'
//                own loops skipped it; a row without a dispatchId stays, with
//                an empty id, for the callers to skip or read as they did.
//   nextCursor   result.nextCursor as Orca gave it (a string, or null on the
//                last page); how many pages to walk stays the caller's cap
//
// A receipt whose result is absent and whose result.workers is not an array is
// null: the callers each already treat an unreadable page that way (close-self
// closes the terminal as a plain one, the keeper calls the worker unverifiable).
// The verdicts themselves -- which terminal or worktree is the caller's, and
// whether a list was cut short -- stay in the callers.
function workerListPage(receipt) {
  const root = receipt && typeof receipt === 'object' ? receipt : {};
  const result = root.result && typeof root.result === 'object' ? root.result : null;
  if (!result || !Array.isArray(result.workers)) return null;
  const workers = [];
  for (const worker of result.workers) {
    if (!worker || typeof worker !== 'object') continue;
    workers.push({
      dispatchId: field(worker.dispatchId),
      terminal: field(worker.terminal),
      terminalState: field(worker.terminalState),
      workspace: field(worker.workspace),
    });
  }
  return {workers, nextCursor: result.nextCursor ?? null};
}

module.exports = {checkMessages, checkTimedOut, workerShow, workerListPage};
