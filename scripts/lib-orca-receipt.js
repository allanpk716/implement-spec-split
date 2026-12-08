'use strict';

// The Orca receipt decoder (票 #247; 规格 #242): the one place that turns the
// JSON of an Orca receipt into the stable internal shape its callers match on.
// This file starts with the `orca orchestration check` mail batch; worker-show
// and worker-list are later tickets (#249, #250) and add their own functions.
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
//   dispatch_report  no type, but dispatchId and outcome are both present:
//                    stage-dispatch reads this as a worker_done too
//   report           any other message that names a report path
//   mail             anything else
// The two worker_done criteria stay the callers' own: stage-dispatch matches
// worker_done or dispatch_report, and a Design session matches
// namesReportPath. This module only lays the structure out.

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
  // untyped fallback turns on their truthiness, not on their String() form.
  const type = source.type ?? payload.type;
  const dispatchIdRaw = payload.dispatchId ?? source.dispatchId;
  const named = payload.reportPath ?? payload.report_path;
  const namesReportPath = typeof named === 'string';
  let kind = 'mail';
  if (type === 'worker_done') kind = 'worker_done';
  else if (!type && dispatchIdRaw && payload.outcome) kind = 'dispatch_report';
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

module.exports = {checkMessages};
