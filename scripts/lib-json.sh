#!/usr/bin/env bash
# JSON reading library: the one way stage-dispatch.sh reads a value out of the
# sidecar, and merge-ticket.sh reads the report path out of a worker's sidecar
# (票 #151). Orca's receipts are not read here: they go through the receipt
# decoder, scripts/lib-orca-receipt.js.
#
# Source it and call json_get. The sidecar is read and written through node, so
# quotes, backticks and newlines in any value need no shell escaping; one reader
# shared by both scripts keeps that true for the two callers that read the same
# worker_done.report_path. It needs node on PATH
# when called — checking for node stays with the caller — and nothing here runs
# a tool while it is sourced.

# json_get FILE PATH [PATH...]: prints the first PATH the JSON has, as a string
# (an object or array as JSON); exits 1 when none is there, 2 when FILE is not
# JSON.
json_get() {
  node -e '
    const fs = require("fs");
    let root;
    try { root = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch { process.exit(2); }
    for (const path of process.argv.slice(2)) {
      let value = root;
      for (const key of path.split(".")) {
        if (value === null || value === undefined) break;
        value = value[key];
      }
      if (value !== undefined && value !== null) {
        process.stdout.write(typeof value === "string" ? value : JSON.stringify(value));
        process.exit(0);
      }
    }
    process.exit(1);
  ' "$@"
}
