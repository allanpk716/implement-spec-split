#!/usr/bin/env bash
# Merge one Ticket branch into its Spec's Integration branch (GLOSSARY.md) and
# run the test command, all inside the Integration branch's worktree. A Spec
# session runs this in step 5 instead of a merger role: only a conflict or a
# colliding counter needs a worker, and SKILL.md dispatches that one, never
# this script. Step 9.1 (main into the Integration branch) runs it too, with
# --no-ticket-worktree.
#
# Usage:
#   merge-ticket.sh --worktree <integration worktree> --integration <branch>
#                   --ticket <branch> --test '<command>'
#                   [--counter <path>]... [--close-ticket <n>]... [--no-ticket-worktree]
#                   [--report <path> | --sidecar <path>]
#   merge-ticket.sh --worktree <integration worktree> --integration spec-<n>
#                   --ticket origin/<main branch> --test '<command>'
#                   --no-ticket-worktree
#   merge-ticket.sh --close-only --worktree <integration worktree>
#                   --integration spec-<n> --close-ticket <n>...
#                   --evidence-sha <sha> [--report <path> | --sidecar <path>]
#
# --worktree is the worktree that has the Integration branch checked out; the
# merge and the test command both run there, and the script never checks out
# another branch in it. --integration is that branch by name. --ticket is the
# Ticket branch by name, a local branch such as spec-<n>-t<m>; with
# --no-ticket-worktree it may be anything git resolves here (a remote-tracking
# ref such as origin/main, a tag, a commit). --test is the repository's test
# command exactly as its documentation gives it (for example `bash
# scripts/test-x.sh && bash scripts/test-y.sh`); the script does not guess one.
# It runs through `bash -c` in the worktree after the merge, with stdin closed,
# and its stdout and stderr are passed through unchanged. --counter names a
# shared counter file the built-in list does not know (repeatable; the union
# with the built-ins is judged by the version-file rule below). --no-ticket-
# worktree skips the two checks about the Ticket branch's own worktree (that
# some worktree has it checked out, and that that worktree is clean): step 9.1
# merges a ref nobody has checked out. It is never inferred from --ticket.
#
# --close-ticket <n> (repeatable) names an issue to close once the merge and
# the test command have both passed: exit 0 means merged and the tests passed,
# and each named issue is then either closed with `gh issue close <n>
# --comment` (the comment naming the merger, the Ticket branch and the merge
# commit) or, when the worker's report says the owner still has acceptance to
# do by hand, skipped on purpose and named on stderr. On every other exit
# nothing touches an issue, so a merge or a test run that failed leaves the
# Ticket open and the work still to do stays visible (票 #78: four Tickets
# merged and left open emptied a Spec's frontier, and it nearly landed with 4
# of its 9 Tickets). The script needs gh on PATH for it. A close that fails is
# tried once more, 5 seconds later: gh fails for a moment now and then (a
# dropped connection, a 5xx), and a Ticket left open is what this option is
# for. A Ticket it still could not close is named on stderr and the exit code
# stays 0, since the merge and the test run did pass: close that one by hand.
# The report decides that skip through its fixed item 6 (待主人做的验收): when
# that item is anything but 无, the merger still merges and runs the tests, but
# calls no `gh issue close` at all and exits 0. It prints one line on stderr
# and one on stdout whether or not a --close-ticket was named (item 6 is the
# owner's either way), and the session opens a ready-for-human follow-up
# Ticket and closes the original after. Item 5
# (未执行的放宽项) never triggers this; a report without item 6 counts as 无,
# and so does passing no report at all.
#
# Platform CI (票 #263, 规格 #252). An enabled Spec closes no Ticket as it
# merges: after the tests pass the merger reads the Spec body itself (`gh issue
# view <spec> --json body --jq .body`) and, when the body carries a standalone
# line `平台 CI：Windows`, defers every --close-ticket: one machine-readable line
# per Ticket on stdout — `merge-ticket: platform_ci=deferred spec=<n> ticket=<m>
# reason=enabled` — and exit 0, no `gh issue close`. A body it cannot read, or an
# --integration that is not spec-<n>, defers too with reason=body-unreadable /
# reason=no-spec-number (without `spec=` in the last case): the session reruns
# the evidence command and goes by its exit code, never closes on a guess. A
# readable body without that line closes exactly as before. A session that
# forgets a flag cannot make the merger close an enabled Spec's Ticket early,
# since the merger reads the body and not the session.
#
# --close-only closes a Ticket the platform CI evidence command has judged green,
# through the same path: it merges and tests nothing, but verifies the Ticket's
# merge is on the integration branch (the same first-parent record frontier.sh
# reads for "已合入": `spec-<n>-t<m>` in `git log --first-parent --merges
# --format=%s spec-<n>`), then runs the item 6 guard and the close with the same
# comment, one retry and failure naming. --evidence-sha <sha>, from the evidence
# command's `status=green … sha=<sha>` line, is required: that commit must be on
# the integration branch and the Ticket's merge must be inside it, so a stale
# evidence run refuses. Missing --evidence-sha is bad usage (exit 64, nothing
# closed), as are the merge-path flags --ticket / --test / --no-ticket-worktree,
# which close-only does not use. A Ticket that is not on the integration branch
# (or not in the evidence commit) refuses the whole call (exit 1, nothing
# closed), so the evidence cannot be read as belonging to a Ticket that never
# merged. It takes --close-ticket (repeatable), --worktree, --integration
# spec-<n>, --evidence-sha, and --report / --sidecar.
#
# --report <path> names the worker's report directly; --sidecar <path> names
# that worker's dispatch sidecar and the merger reads the report path off its
# worker_done.report_path (stage-dispatch.sh writes the sidecar as pretty-
# printed JSON, one key per line). Give one or the other: both together is bad
# usage. A report or sidecar that cannot be read is bad usage too, caught
# before anything is merged: the merger does not guess and does not take an
# unreadable report for 无.
#
# Gate (all checked before anything is merged; any miss exits 2 and merges
# nothing): the worktree is the top level of a git worktree and has
# --integration checked out; both branches exist; the Ticket branch has at
# least one commit the Integration branch does not have; some worktree has the
# Ticket branch checked out and it is clean (unless --no-ticket-worktree); the
# Integration worktree is clean too. "Clean" is an empty
# `git status --porcelain`, so untracked files count. Lean-started
# implementation workers load no hooks, so their prompt rules are backed by
# this gate and by review, not by a hook. One miss is not a gate failure: a
# Ticket branch that is already part of the Integration branch (a Recovery run
# of step 5, or a worker that merged its own branch) has landed, and that
# exits 5, apart from 2 (the implementation is not done). With
# --no-ticket-worktree there is a single exit for "nothing to merge", 5,
# whether the ref sits behind a merge commit (main was merged before) or on
# the Integration branch's first-parent line (main has not moved since the
# Spec branched); the tree did not change, so the test command does not run.
#
# Shared counters come after every other check and before the merge. Two
# kinds collide without git noticing, and each is judged on its own:
#   numbered directory: a directory holding two or more entries named
#     `<digits>-...` or `<digits>_...` at the Integration tip (ADRs,
#     migrations). When both sides added an entry with the same number in
#     that directory -- different names, same prefix -- they collide. A file
#     under such an entry (one directory per number) counts as that number.
#   version file: VERSION, version.py, version.go, _version.py, plus every
#     --counter path. It collides when the Ticket side's own commits (the
#     non-merge commits the Integration branch does not have) touched it, the
#     Integration side's changes since the base include it, and the two tips
#     hold the same content (the whole file compared, no version parsed).
# CHANGELOG files and manifests such as pyproject.toml are not built in: the
# first needs its entries parsed, the second changes for dependencies too.
# A numbered directory is measured as what each side added since the base, not
# as what it touched; a version file as what the two tips hold. The base is
# the first commit on the Ticket tip's first-parent chain that the Integration
# branch already has (the Integration tip at dispatch time; a merge-back does
# not move it, a rebase does), or the merge-base of the two tips when there is
# none. For a numbered directory the Integration side is the net diff from
# there to its tip, the Ticket side the net diff from
# merge-base(Integration tip, Ticket tip) to the Ticket tip, so the check is
# whether the merged result would hold the same number twice. Both clear once
# the Ticket side re-bumps: the old entry is gone from its net additions, and
# its version file no longer holds the Integration tip's content.
#
# The merge is `git merge --no-ff --no-edit`: every Ticket lands as a merge
# commit whatever the two branches look like. On a conflict the conflicted
# paths are listed on stderr, `git merge --abort` puts the worktree back to
# the state before the merge, the test command does not run, and the exit code
# is 3. When the merge succeeds but the test command fails, the merge commit
# stays (a fix role builds on it) and the exit code is 4.
#
# Exit codes:
#   0  merged and the test command passed; each --close-ticket issue is either
#      closed, or named on stderr because gh could not close it (close that one
#      by hand), or skipped on purpose because the worker's report (item 6,
#      待主人做的验收) is not 无: then nothing is closed and stderr and stdout
#      each carry one line on how to go on (the session opens a ready-for-human
#      follow-up Ticket and closes the original after); for an enabled Spec the
#      merger closes nothing and prints one `merge-ticket: platform_ci=deferred
#      spec=<n> ticket=<m> reason=<enabled|body-unreadable|no-spec-number>` line
#      per Ticket instead. Under --close-only, 0 means each named Ticket was on
#      the integration branch and is now either closed, or skipped on purpose
#      for item 6.
#   1  a git command failed for none of the reasons below (stderr says which;
#      the worktree is clean unless stderr says the abort failed); under
#      --close-only, the evidence commit is not on the integration branch, or a
#      named Ticket is not on the integration branch, and nothing was closed
#   2  gate not met: nothing merged, tests not run, stderr says which check
#   3  merge conflict: worktree restored, conflicted paths on stderr
#   4  merged, but the test command failed (its output on stdout/stderr)
#   5  nothing to merge: the Ticket branch is already part of the Integration
#      branch (the ticket has landed; with --no-ticket-worktree also a ref
#      that brings no new commit), nothing merged, tests not run, stderr says
#      so (the caller goes on, no re-dispatch)
#   6  shared counters collide: nothing merged, tests not run, worktree
#      untouched; stderr lists each colliding counter with both sides' commits
#      (`<counter>\t<side>\t<commit> <subject>\t<paths>`, one line per side; a
#      tab in a subject comes out as a space, and the paths field is empty for
#      a version file) for the Brief of the worker that re-bumps the Ticket
#      side. Under --no-ticket-worktree (step 9.1) the ref is read only and the
#      first line names the integration branch as the side to re-bump instead;
#      the lines keep their `integration` / `ticket` labels either way. Rerun
#      after the re-bump; a rerun that still exits 6 means the re-bump did not
#      clear it; the round cap is the caller's (SKILL.md steps 5 / 9.1)
#  64  bad usage

set -u

SCRIPT_NAME=${0##*/}
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
# The sidecar's worker_done.report_path is read through the JSON library, the
# same reader stage-dispatch.sh uses.
# shellcheck source=lib-json.sh
. "$HERE/lib-json.sh"
# The "已合入" read is the one frontier.sh shares (the first-parent merge
# subjects, 票 #264 审查 Standards 3).
# shellcheck source=lib-git.sh
. "$HERE/lib-git.sh"
# shellcheck source=lib-platform.sh
. "$HERE/lib-platform.sh"
# The state model is required by this script's node code, a non-MSYS program:
# it reads the directory in native form (Rule 3, lib-platform.sh).
HERE_NATIVE=$(platform_native_path "$HERE")

usage() {
  cat <<EOF
usage: $SCRIPT_NAME --worktree <integration worktree> --integration <branch>
                   --ticket <branch> --test '<command>'
                   [--counter <path>]... [--close-ticket <n>]... [--no-ticket-worktree]
                   [--report <path> | --sidecar <path>]

       $SCRIPT_NAME --close-only --worktree <integration worktree>
                   --integration spec-<n> --close-ticket <n>...
                   --evidence-sha <sha> [--report <path> | --sidecar <path>]

Merge the Ticket branch into the Integration branch in its worktree (a merge
commit, --no-ff), then run the test command there through bash -c. Nothing is
merged unless the Ticket branch has new commits, both worktrees are clean and
no shared counter collides (both sides adding the same number of a numbered
directory, or leaving a version file with the same content): that exits 6 and
lists them. A Ticket branch already part of the
Integration branch exits 5 (nothing to merge); a conflict aborts the merge and
leaves the worktree as it was. --no-ticket-worktree lets --ticket be a ref
nobody has checked out (step 9.1: origin/<main branch>) and skips the Ticket
worktree checks; --counter adds a version-like file to the built-ins;
--close-ticket closes an issue once the merge and the test command have both
passed (exit 0 only; repeatable).

An enabled Spec (a standalone `平台 CI：Windows` line in its body) defers every
close after the tests pass: it prints a machine-readable
`merge-ticket: platform_ci=deferred spec=<n> ticket=<m> reason=<enabled|
body-unreadable|no-spec-number>` line per Ticket and exits 0 without closing;
--close-only then closes a Ticket the evidence command judged green, verifying
first that the Ticket's merge is on the integration branch and that it is
inside --evidence-sha <sha>, the commit the evidence command's `status=green …
sha=<sha>` line named (required; missing it is bad usage). A not-enabled Spec
closes as before. --report / --sidecar point at the worker's report, or at the
dispatch sidecar that names it: when the report's item 6 (待主人做的验收) is
not 无, exit 0 closes none of them and prints one line on stderr and stdout (the
session opens a ready-for-human follow-up Ticket and closes the original after).
EOF
}

usage_error() {
  printf '%s: %s\n' "$SCRIPT_NAME" "$1" >&2
  usage >&2
  exit 64
}

warn() {
  printf '%s: %s\n' "$SCRIPT_NAME" "$1" >&2
}

gate_fail() {
  warn "$1"
  warn "gate not met: nothing merged, tests not run"
  exit 2
}

# The Spec number of an integration branch, read through the state model's
# branchIdentity (票 #245; 规格 #241: a branch's classification lives in one
# place). Exactly `spec-<n>` -- the form both callers require, the old sed
# matched nothing else -- yields n; anything else yields nothing. An unreadable
# module (node not on PATH, or lib-state.js failed to load) yields nothing too,
# and each caller handles that empty value as it always has: the platform-CI
# check defers the close with reason=no-spec-number rather than guess, and
# --close-only refuses the call as bad usage (exit 64, nothing closed). When
# node exits nonzero the helper says so on stderr, so an environment failure is
# not read as a bad branch name; stdout still carries only the number or
# nothing, and the deferral line, the reason set and the exit codes do not
# change. Reading the input stays `printf '%s'` with no trailing newline:
# branchIdentity anchors its `spec-<n>` match on the end of the string, so a
# newline would read as no match (the old sed read line by line and did not
# care).
spec_number_from_branch() { # branch -> spec number, or nothing
  local out rc
  out=$(printf '%s' "$1" | ISS_LIB_STATE="$HERE_NATIVE/lib-state.js" node -e '
    const {branchIdentity} = require(process.env.ISS_LIB_STATE);
    let ref = "";
    try { ref = require("fs").readFileSync(0, "utf8"); } catch (_) {}
    const identity = branchIdentity(ref);
    if (identity.kind === "spec") process.stdout.write(String(identity.spec));
  ' 2>/dev/null)
  rc=$?
  if [ "$rc" -ne 0 ]; then
    warn "node exited $rc reading the Spec number through lib-state.js"
  fi
  printf '%s' "$out"
}

WORKTREE=
INTEGRATION=
TICKET=
TEST_CMD=
EXTRA_COUNTERS=
CLOSE_TICKETS=
REPORT=
SIDECAR=
NO_TICKET_WORKTREE=
CLOSE_ONLY=
EVIDENCE_SHA=
NL=$'\n'

while [ $# -gt 0 ]; do
  case "$1" in
    --worktree)
      [ $# -ge 2 ] || usage_error '--worktree requires a path'
      [ -z "$WORKTREE" ] || usage_error '--worktree may only be given once'
      WORKTREE=$2
      shift 2
      ;;
    --integration)
      [ $# -ge 2 ] || usage_error '--integration requires a branch name'
      [ -z "$INTEGRATION" ] || usage_error '--integration may only be given once'
      INTEGRATION=$2
      shift 2
      ;;
    --ticket)
      [ $# -ge 2 ] || usage_error '--ticket requires a branch name'
      [ -z "$TICKET" ] || usage_error '--ticket may only be given once'
      TICKET=$2
      shift 2
      ;;
    --test)
      [ $# -ge 2 ] || usage_error '--test requires a command'
      [ -z "$TEST_CMD" ] || usage_error '--test may only be given once'
      TEST_CMD=$2
      shift 2
      ;;
    --counter)
      [ $# -ge 2 ] || usage_error '--counter requires a path'
      [ -n "$2" ] || usage_error '--counter requires a path'
      # Repeatable: newline-separated, read back one path per line.
      EXTRA_COUNTERS=${EXTRA_COUNTERS:+$EXTRA_COUNTERS$NL}$2
      shift 2
      ;;
    --close-ticket)
      [ $# -ge 2 ] || usage_error '--close-ticket requires an issue number'
      case $2 in
        '' | *[!0-9]*) usage_error '--close-ticket requires an issue number' ;;
      esac
      [ "$2" -gt 0 ] || usage_error '--close-ticket requires an issue number'
      # Repeatable: newline-separated, read back one number per line. Without
      # leading zeros, so 07 and 7 are one Ticket.
      CLOSE_TICKETS=${CLOSE_TICKETS:+$CLOSE_TICKETS$NL}$((10#$2))
      shift 2
      ;;
    --report)
      [ $# -ge 2 ] || usage_error '--report requires a path'
      [ -n "$2" ] || usage_error '--report requires a path'
      [ -z "$REPORT" ] || usage_error '--report may only be given once'
      [ -z "$SIDECAR" ] || usage_error '--report and --sidecar may not be given together'
      REPORT=$2
      shift 2
      ;;
    --sidecar)
      [ $# -ge 2 ] || usage_error '--sidecar requires a path'
      [ -n "$2" ] || usage_error '--sidecar requires a path'
      [ -z "$SIDECAR" ] || usage_error '--sidecar may only be given once'
      [ -z "$REPORT" ] || usage_error '--report and --sidecar may not be given together'
      SIDECAR=$2
      shift 2
      ;;
    --no-ticket-worktree)
      NO_TICKET_WORKTREE=1
      shift
      ;;
    --close-only)
      CLOSE_ONLY=1
      shift
      ;;
    --evidence-sha)
      [ $# -ge 2 ] || usage_error '--evidence-sha requires a commit'
      [ -n "$2" ] || usage_error '--evidence-sha requires a commit'
      [ -z "$EVIDENCE_SHA" ] || usage_error '--evidence-sha may only be given once'
      EVIDENCE_SHA=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage_error "unknown argument: $1"
      ;;
  esac
done

[ -n "$WORKTREE" ] || usage_error '--worktree is required'
[ -n "$INTEGRATION" ] || usage_error '--integration is required'
if [ -n "$CLOSE_ONLY" ]; then
  [ -n "$CLOSE_TICKETS" ] || usage_error '--close-only requires --close-ticket <n>'
  # --evidence-sha is required: the close-only check is meant to prove the
  # evidence commit contains the Ticket's merge, and without it a stale green
  # run would still close the Ticket on a guess (票 #263 审查 Spec (a)5).
  [ -n "$EVIDENCE_SHA" ] || usage_error '--close-only requires --evidence-sha <sha>'
  # Symmetric with --evidence-sha being close-only: the merge-path flags are not
  # silently ignored on the close-only path either (票 #264 审查 次要).
  [ -z "$TICKET" ] || usage_error '--ticket is not used with --close-only'
  [ -z "$TEST_CMD" ] || usage_error '--test is not used with --close-only'
  [ -z "$NO_TICKET_WORKTREE" ] || usage_error '--no-ticket-worktree is not used with --close-only'
else
  [ -n "$TICKET" ] || usage_error '--ticket is required'
  [ -n "$TEST_CMD" ] || usage_error '--test is required'
  [ -z "$EVIDENCE_SHA" ] || usage_error '--evidence-sha is only for --close-only'
fi

# --- report entry --------------------------------------------------------------
# The worker's report, or the dispatch sidecar that names it. Everything here
# only reads; --sidecar's target and the report file are resolved before the
# gate, so a bad report entry exits 64 before anything is merged and before gh
# is ever called. The sidecar's worker_done.report_path is read through
# json_get (scripts/lib-json.sh), the same reader stage-dispatch.sh uses; the
# top-level report_path some sidecars carry is not this field.

# Prints the text of report item 6 (待主人做的验收): the label ("6.
# **待主人做的验收**：") taken off its line, and every following line up to the
# next top-level numbered item or heading. Exits 0 when the report has that
# item, 1 when it does not (an older five-item report counts as 无); an item
# that is there but empty exits 0 and prints nothing. One reader answers both
# questions, so a report never carries item 6 for one and not for the other.
report_acceptance() { # report_file
  # Read the item in node, not awk. The native gawk of Git Bash for Windows
  # mangles the multibyte label 「待主人做的验收」 inside a regex: `sub(/^待…/)`
  # left part of the label on the value (and byte/char offset math cut it a
  # character off before that), so a `无` item read as pending acceptance and
  # the Ticket was never closed (票 #266). Node reads the file as UTF-8 and the
  # label is stripped on the ASCII `**` markers only, so no multibyte position
  # math is involved. merge-ticket already requires node on both the merge and
  # --close-only paths (spec_number_from_branch, --sidecar), and the file is
  # passed in native form because a non-MSYS node cannot open a `/…` MSYS path.
  node -e '
    const fs = require("fs");
    const text = fs.readFileSync(process.argv[1], "utf8");
    let found = false;
    const out = [];
    for (const line of text.split(/\r?\n/)) {
      if (found) {
        if (/^[0-9]+\. /.test(line) || /^#/.test(line)) break;
        out.push(line);
        continue;
      }
      if (/^6\. /.test(line) && line.indexOf("待主人做的验收") >= 0) {
        found = true;
        let value = line.replace(/^6\. /, "");
        value = value.replace(/^[ \t]*\*\*/, "");
        const close = value.indexOf("**");
        if (close >= 0) {
          value = value.slice(close + 2);
        } else {
          value = value.replace(/^待主人做的验收/, "");
        }
        value = value.replace(/^[ \t]*[:：]?[ \t]*/, "");
        if (value !== "") out.push(value);
        continue;
      }
    }
    if (!found) process.exit(1);
    if (out.length) process.stdout.write(out.join("\n"));
  ' "$(platform_native_path "$1")"
}

# --- closing a Ticket (shared by the merge path and --close-only) ---------------
# Defined here, before either path, so the merge path and the --close-only path
# close through the same comment, the same one retry and the same failure naming.

# Closes issue <n> with the comment of the header and reports it on stdout. A
# close that fails is tried once more, 5 seconds later: gh fails for a moment
# now and then, and a Ticket left open is the thing --close-ticket exists to
# prevent. gh's own message of each failure is already on stderr. Returns 1,
# naming the hand action, when gh could not close it the second time either:
# the exit stays 0 all the same, and closing it by hand is all that is left.
close_ticket() { # n
  local n body failures
  n=$1
  body="由 scripts/merge-ticket.sh 关闭：票分支 \`${TICKET}\` 已合入 \`${INTEGRATION}\`（${AFTER:0:7}），测试命令通过。"
  failures=0
  until ( cd -P -- "$WORKTREE" && gh issue close "$n" --comment "$body" --reason completed ); do
    failures=$((failures + 1))
    if [ "$failures" -ge 2 ]; then
      warn "could not close #$n: close it by hand (gh issue close $n); the merge $AFTER stands"
      return 1
    fi
    warn "could not close #$n on the first try; trying once more after 5 seconds"
    sleep 5
  done
  if [ "$failures" -eq 0 ]; then
    printf 'merge-ticket: closed #%s\n' "$n"
  else
    printf 'merge-ticket: closed #%s (on the second try)\n' "$n"
  fi
}

# Strips the trailing sentence marks (。 . ！ ？ ；) from $1 and prints the rest.
# The item-6 check runs it both before and after taking off a 「」 or “” quote
# pair, so a mark inside the quotes (「无。」, “无。”) counts as 无 too.
strip_trailing_marks() { # text
  local text=$1
  while :; do
    case $text in
      *。) text=${text%。} ;;
      *.) text=${text%.} ;;
      *！) text=${text%！} ;;
      *？) text=${text%？} ;;
      *；) text=${text%；} ;;
      *) break ;;
    esac
  done
  printf '%s' "$text"
}

# Reads report item 6 (待主人做的验收) through report_acceptance and sets HITL and
# HITL_NOTE: HITL=1 when the owner still has acceptance to do by hand (anything
# but 无, including an empty item and a missing report item), 0 otherwise. Item
# 5 (未执行的放宽项) never triggers it; a report without item 6 counts as 无, and
# so does passing no report at all.
HITL=0
HITL_NOTE=
evaluate_acceptance() {
  local body found compact core
  HITL=0
  HITL_NOTE=
  [ -n "$REPORT_FILE" ] || return 0
  body=$(report_acceptance "$REPORT_FILE")
  found=$?
  [ "$found" -eq 0 ] || return 0
  compact=$(printf '%s' "$body" | tr -d '[:space:]')
  if [ -z "$compact" ]; then
    HITL=1
    HITL_NOTE="（worker 未填第 6 项，见报告 ${REPORT_FILE}）"
    return 0
  fi
  core=$(strip_trailing_marks "$compact")
  # Strip a surrounding quote pair (「」 or “”) after the trailing marks, then
  # the marks again: only 无 in those shapes counts as none; any other text, a
  # blank item included, is acceptance the owner must do.
  case $core in
    「*」) core=${core#「}; core=${core%」} ;;
    “*”) core=${core#“}; core=${core%”} ;;
  esac
  core=$(strip_trailing_marks "$core")
  [ "$core" = "无" ] || HITL=1
}

# Says how to go on when item 6 leaves acceptance to the owner: the session opens
# a ready-for-human follow-up Ticket and closes the original after. One line on
# stderr and one on stdout, the same both paths print.
emit_hitl_note() {
  local note="开 ready-for-human 跟进票后由会话关原票${HITL_NOTE}"
  warn "$note"
  printf 'merge-ticket: %s\n' "$note"
}

REPORT_FILE=
if [ -n "$SIDECAR" ]; then
  [ -f "$SIDECAR" ] && [ -r "$SIDECAR" ] || usage_error "--sidecar cannot be read: $SIDECAR"
  command -v node >/dev/null 2>&1 ||
    usage_error "--sidecar is read through node, which was not found on PATH"
  REPORT_FILE=$(json_get "$SIDECAR" worker_done.report_path) || REPORT_FILE=
  [ -n "$REPORT_FILE" ] || usage_error "--sidecar has no worker_done.report_path: $SIDECAR"
  [ -f "$REPORT_FILE" ] && [ -r "$REPORT_FILE" ] ||
    usage_error "--report named by the sidecar cannot be read: $REPORT_FILE"
elif [ -n "$REPORT" ]; then
  [ -f "$REPORT" ] && [ -r "$REPORT" ] || usage_error "--report cannot be read: $REPORT"
  REPORT_FILE=$REPORT
fi

# --- close-only (票 #263; 规格 #252) -------------------------------------------
# After the platform CI evidence command has judged the Ticket green, the session
# closes it through this path instead of a bare `gh issue close`: the merge and
# the test command already passed, so nothing is merged or run here, but the
# close reuses the comment, the one retry and the failure naming of the merge
# path, and the report's item 6 (待主人做的验收) guard still holds. The Ticket
# must already be on the integration branch -- the same first-parent merge record
# frontier.sh reads for "已合入", `spec-<n>-t<m>` in `git log --first-parent
# --merges --format=%s spec-<n>` -- otherwise this refuses and closes nothing.
# --evidence-sha <sha>, the commit the evidence command ran on (its
# `status=green … sha=<sha>` line), pins the check further: that commit must be
# on the integration branch, and the Ticket's merge must be in it, so a stale
# evidence commit (the branch moved after that run) refuses too.
close_only_gate_fail() {
  warn "$1"
  warn "nothing closed"
  exit 2
}

if [ -n "$CLOSE_ONLY" ]; then
  [ -d "$WORKTREE" ] || close_only_gate_fail "worktree $WORKTREE does not exist"
  WORKTREE=$(cd -P -- "$WORKTREE" && pwd -P) || close_only_gate_fail "could not resolve the worktree path $WORKTREE"
  top=$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null) ||
    close_only_gate_fail "$WORKTREE is not a git worktree"
  top=$(cd -P -- "$top" && pwd -P)
  [ "$top" = "$WORKTREE" ] ||
    close_only_gate_fail "$WORKTREE is not the top level of its git worktree ($top is)"
  current=$(git -C "$WORKTREE" symbolic-ref --quiet --short HEAD 2>/dev/null) ||
    close_only_gate_fail "$WORKTREE has a detached HEAD, not the integration branch $INTEGRATION"
  [ "$current" = "$INTEGRATION" ] ||
    close_only_gate_fail "$WORKTREE is on branch '$current', not the integration branch $INTEGRATION"

  integration_n=$(spec_number_from_branch "$INTEGRATION")
  [ -n "$integration_n" ] ||
    usage_error "--close-only needs --integration to be spec-<n>: $INTEGRATION"

  # The evidence commit must itself be on the integration branch.
  git -C "$WORKTREE" merge-base --is-ancestor "$EVIDENCE_SHA" "refs/heads/$INTEGRATION" 2>/dev/null ||
    { warn "evidence commit $EVIDENCE_SHA is not on $INTEGRATION: the evidence does not correspond to this branch, nothing closed"; exit 1; }

  # Verify every Ticket is on the integration branch's first-parent merge record
  # (and inside the evidence commit) before anything is closed; one that is not
  # refuses the whole call.
  merged_record=$(git_merged_tickets "$WORKTREE" "$INTEGRATION" "$integration_n")
  verified=
  missing=0
  while IFS= read -r number; do
    [ -n "$number" ] || continue
    branch="spec-$integration_n-t$number"
    merge_sha=$(printf '%s\n' "$merged_record" | awk -v n="$number" '$1 == n { print $2; exit }')
    if [ -z "$merge_sha" ]; then
      warn "ticket #$number ($branch) is not in the first-parent merge history of $INTEGRATION: the evidence cannot correspond to a merged ticket, nothing closed"
      missing=1
      continue
    fi
    if ! git -C "$WORKTREE" merge-base --is-ancestor "$merge_sha" "$EVIDENCE_SHA" 2>/dev/null; then
      warn "ticket #$number merge $merge_sha is not in the evidence commit $EVIDENCE_SHA: the evidence predates the merge, nothing closed"
      missing=1
      continue
    fi
    verified="${verified:+$verified$NL}$number $merge_sha"
  done <<EOF
$(printf '%s\n' "$CLOSE_TICKETS" | awk 'NF && !seen[$0]++')
EOF
  [ "$missing" -eq 0 ] || exit 1

  evaluate_acceptance
  if [ "$HITL" -eq 1 ]; then
    emit_hitl_note
    exit 0
  fi
  while read -r number merge_sha; do
    [ -n "$number" ] || continue
    AFTER=$merge_sha
    TICKET=spec-$integration_n-t$number
    close_ticket "$number"
  done <<EOF
$verified
EOF
  exit 0
fi

# --- shared counters -----------------------------------------------------------
# Helpers of the gate that runs after every other check and before the merge.
# Each one only reads; none touches a worktree or a ref.

# An entry of a numbered directory is named <digits> followed by - or _. The
# awk helpers below all match against this one pattern (their `re` variable).
NUMBERED_RE='^[0-9]+[-_]'

# The base: the first commit on <ticket_ref>'s first-parent chain that the
# Integration branch already has. The last commit of that chain the Integration
# branch lacks is followed by it (ancestors of ancestors, so everything below
# it is on the Integration branch too). Prints nothing when there is none.
first_parent_base() { # ticket_ref integration_ref
  local last
  last=$(git -C "$WORKTREE" rev-list --first-parent "$1" "^$2" 2>/dev/null | tail -n 1)
  [ -n "$last" ] || return 1
  git -C "$WORKTREE" rev-parse --verify --quiet "$last^1" 2>/dev/null
}

# How many entries of <dir> at <tip> are named <digits>-... or <digits>_...
# (a directory needs two to count as numbered). "." is the top level.
numbered_entry_count() { # dir tip
  local list
  if [ "$1" = . ]; then
    list=$(git -C "$WORKTREE" ls-tree --name-only "$2" 2>/dev/null) || return 1
  else
    list=$(git -C "$WORKTREE" ls-tree --name-only "$2" -- "$1/" 2>/dev/null) || return 1
  fi
  printf '%s\n' "$list" | awk -v re="$NUMBERED_RE" '{ n = split($0, c, "/"); if (c[n] ~ re) count++ } END { print count + 0 }'
}

# Prints `<side>\t<dir>\t<digits>\t<path>` for every path added from..to that
# is an entry of a numbered directory, or a file under such an entry (one
# directory per number, as migrations do).
numbered_additions() { # side from to
  git -C "$WORKTREE" diff --name-only --diff-filter=A --no-renames "$2" "$3" 2>/dev/null |
    awk -F/ -v side="$1" -v re="$NUMBERED_RE" '
      function digits(s) { match(s, re); return substr(s, 1, RLENGTH - 1) }
      function emit(path, depth, entry, c, d, k) {
        split(path, c, "/")
        d = "."
        if (depth >= 1) { d = c[1]; for (k = 2; k <= depth; k++) d = d "/" c[k] }
        printf "%s\t%s\t%s\t%s\n", side, d, digits(entry), path
      }
      {
        if ($NF ~ re) { emit($0, NF - 1, $NF); next }
        if (NF >= 2 && $(NF - 1) ~ re) emit($0, NF - 2, $(NF - 1))
      }'
}

# Prints one line per directory and number both sides added an entry for:
# `<dir>\t<digits>\t<integration paths>\t<ticket paths>` (paths comma-separated).
numbered_pairs() { # base integration_tip merge_base ticket_tip
  {
    numbered_additions integration "$1" "$2"
    numbered_additions ticket "$3" "$4"
  } | awk -F'\t' '
    function joined(a, b) { return a == "" ? b : a ", " b }
    $1 == "integration" { k = $2 SUBSEP $3; i[k] = 1; ip[k] = joined(ip[k], $4); next }
    $1 == "ticket" { k = $2 SUBSEP $3; t[k] = 1; tp[k] = joined(tp[k], $4) }
    END {
      for (k in i)
        if (k in t) { split(k, d, SUBSEP); printf "%s\t%s\t%s\t%s\n", d[1], d[2], ip[k], tp[k] }
    }' | sort
}

# The newest commit of <side> that touched <path>, `<hash> <subject>`, for the
# lines of a collision: the Integration side from the base to its tip (with
# no `--no-merges`: a conflict-resolving merge can be the commit that touched
# the path; a plain landing merge is TREESAME to its Ticket parent and git
# names the Ticket's own commit instead), the Ticket side from the Integration
# tip to the Ticket tip (its own commits only). A tab in the subject becomes a
# space, so the line keeps its four fields (git already joins a multi-line
# subject with spaces). Prints nothing when no commit of that side did.
side_commit() { # side from to path
  if [ "$1" = ticket ]; then
    git -C "$WORKTREE" log --no-merges -1 --format='%h %s' "$2..$3" -- "$4" 2>/dev/null | tr '\t' ' '
  else
    git -C "$WORKTREE" log -1 --format='%h %s' "$2..$3" -- "$4" 2>/dev/null | tr '\t' ' '
  fi
}

# The lines of a collision in numbered directories: every pair whose directory
# is numbered at the Integration tip, each side with the newest commit that
# touched one of its entries.
numbered_hits() { # base integration_tip merge_base ticket_tip
  numbered_pairs "$@" | while IFS=$'\t' read -r dir digits integration_paths ticket_paths; do
    [ "$(numbered_entry_count "$dir" "$2")" -ge 2 ] 2>/dev/null || continue
    printf 'numbered-dir %s %s\tintegration\t%s\t%s\n' "$dir" "$digits" \
      "$(side_commit integration "$1" "$2" "${integration_paths%%, *}")" "$integration_paths"
    printf 'numbered-dir %s %s\tticket\t%s\t%s\n' "$dir" "$digits" \
      "$(side_commit ticket "$2" "$4" "${ticket_paths%%, *}")" "$ticket_paths"
  done
}

# Is <path> a version counter both sides moved to the same content? The three
# conditions of the header, cheapest and most often false first.
version_hit() { # path base integration_tip ticket_tip
  local n integration_side integration_blob ticket_blob
  n=$(git -C "$WORKTREE" rev-list --no-merges --count "$3..$4" -- "$1" 2>/dev/null)
  case $n in '' | *[!0-9]*) return 1 ;; esac
  [ "$n" -ge 1 ] || return 1
  integration_side=$(git -C "$WORKTREE" diff --name-only --no-renames "$2" "$3" -- "$1" 2>/dev/null)
  [ -n "$integration_side" ] || return 1
  integration_blob=$(git -C "$WORKTREE" rev-parse --verify --quiet "$3:$1" 2>/dev/null) || return 1
  ticket_blob=$(git -C "$WORKTREE" rev-parse --verify --quiet "$4:$1" 2>/dev/null) || return 1
  [ "$integration_blob" = "$ticket_blob" ]
}

# The lines of a collision in version files, one path per line of <version_files>.
version_hits() { # base integration_tip ticket_tip version_files
  printf '%s\n' "$4" | while IFS= read -r path; do
    version_hit "$path" "$1" "$2" "$3" || continue
    printf 'version %s\tintegration\t%s\t\n' "$path" "$(side_commit integration "$1" "$2" "$path")"
    printf 'version %s\tticket\t%s\t\n' "$path" "$(side_commit ticket "$2" "$3" "$path")"
  done
}

# --- gate ---------------------------------------------------------------------

[ -d "$WORKTREE" ] || gate_fail "worktree $WORKTREE does not exist"
WORKTREE=$(cd -P -- "$WORKTREE" && pwd -P) || gate_fail "could not resolve the worktree path $WORKTREE"
# The top level only: a subdirectory would pass every check below and then run
# the test command from the wrong directory.
top=$(git -C "$WORKTREE" rev-parse --show-toplevel 2>/dev/null) ||
  gate_fail "$WORKTREE is not a git worktree"
top=$(cd -P -- "$top" && pwd -P)
[ "$top" = "$WORKTREE" ] ||
  gate_fail "$WORKTREE is not the top level of its git worktree ($top is)"

current=$(git -C "$WORKTREE" symbolic-ref --quiet --short HEAD 2>/dev/null) ||
  gate_fail "$WORKTREE has a detached HEAD, not the integration branch $INTEGRATION"
[ "$current" = "$INTEGRATION" ] ||
  gate_fail "$WORKTREE is on branch '$current', not the integration branch $INTEGRATION"

# --ticket is a local branch first; only with --no-ticket-worktree does any
# other ref git resolves here count (step 9.1's origin/<main branch>).
TICKET_REF=refs/heads/$TICKET
if ! git -C "$WORKTREE" rev-parse --verify --quiet "$TICKET_REF" >/dev/null; then
  [ -n "$NO_TICKET_WORKTREE" ] || gate_fail "ticket branch $TICKET does not exist"
  TICKET_REF=$(git -C "$WORKTREE" rev-parse --verify --quiet --symbolic-full-name "$TICKET" 2>/dev/null) || TICKET_REF=
  if [ -z "$TICKET_REF" ]; then
    # Not a named ref: a commit, which rev-parse gives back as its sha.
    TICKET_REF=$(git -C "$WORKTREE" rev-parse --verify --quiet "$TICKET" 2>/dev/null) || TICKET_REF=
  fi
  [ -n "$TICKET_REF" ] || gate_fail "ticket ref $TICKET does not exist"
fi

new_commits=$(git -C "$WORKTREE" rev-list --count "refs/heads/$INTEGRATION..$TICKET_REF" 2>/dev/null) ||
  new_commits=0
if [ "$new_commits" -lt 1 ]; then
  if [ -n "$NO_TICKET_WORKTREE" ]; then
    # One exit for "nothing to merge" either way; see the header.
    warn "ticket ref $TICKET is already part of $INTEGRATION: nothing to merge"
    warn "the tree did not change and no tests were run; go on, do not merge it again"
    exit 5
  fi
  # No new commit. Two things look alike here: a ticket that has landed (its
  # branch sits behind a merge commit on the Integration branch -- a Recovery
  # run of step 5, or a worker that merged its own branch) and one whose
  # implementation is not done (a branch just created off the Integration
  # branch, or with nothing of its own). Every landing is a --no-ff merge, so
  # a landed branch is on no first-parent line of the Integration branch; a
  # branch just created sits on it. The first is not a failure of the ticket:
  # exit 5, and the caller releases the Ticket worktree and goes on instead of
  # dispatching the ticket again. The second stays a gate failure, exit 2.
  tip=$(git -C "$WORKTREE" rev-parse --verify --quiet "$TICKET_REF") || tip=
  first_parents=$(git -C "$WORKTREE" rev-list --first-parent "refs/heads/$INTEGRATION" 2>/dev/null) || first_parents=
  if [ -n "$tip" ] && [ -n "$first_parents" ] && ! printf '%s\n' "$first_parents" | grep -qx "$tip"; then
    warn "ticket branch $TICKET is already part of $INTEGRATION (behind a merge commit): the ticket has landed, nothing to merge"
    warn "release the Ticket worktree and go on; do not dispatch the ticket again"
    exit 5
  fi
  gate_fail "ticket branch $TICKET has no commits that $INTEGRATION does not have"
fi

if [ -z "$NO_TICKET_WORKTREE" ]; then
  # The worktree that has the Ticket branch checked out (the main worktree
  # counts; a branch is checked out in at most one worktree).
  TICKET_WORKTREE=$(git -C "$WORKTREE" worktree list --porcelain 2>/dev/null |
    awk -v ref="refs/heads/$TICKET" '
      /^worktree / { path = substr($0, 10) }
      $1 == "branch" && $2 == ref { print path }')
  [ -n "$TICKET_WORKTREE" ] ||
    gate_fail "no worktree has the ticket branch $TICKET checked out"

  dirty=$(git -C "$TICKET_WORKTREE" status --porcelain 2>/dev/null) ||
    gate_fail "could not read the status of the ticket worktree $TICKET_WORKTREE"
  [ -z "$dirty" ] || gate_fail "ticket worktree $TICKET_WORKTREE has uncommitted or untracked changes"
fi

dirty=$(git -C "$WORKTREE" status --porcelain 2>/dev/null) ||
  gate_fail "could not read the status of the integration worktree $WORKTREE"
[ -z "$dirty" ] || gate_fail "integration worktree $WORKTREE has uncommitted or untracked changes"

# --- gate: shared counters ------------------------------------------------------

INTEGRATION_TIP=$(git -C "$WORKTREE" rev-parse --verify --quiet "refs/heads/$INTEGRATION") ||
  gate_fail "could not read the tip of $INTEGRATION"
TICKET_TIP=$(git -C "$WORKTREE" rev-parse --verify --quiet "$TICKET_REF") ||
  gate_fail "could not read the tip of $TICKET"
counter_base=$(first_parent_base "$TICKET_REF" "refs/heads/$INTEGRATION") || counter_base=
# Computed once: the merge-base is the Ticket side's own base below, and the
# fallback for the Integration side's when there is no first-parent base.
counter_merge_base=$(git -C "$WORKTREE" merge-base "$INTEGRATION_TIP" "$TICKET_TIP" 2>/dev/null) || counter_merge_base=
if [ -z "$counter_base" ]; then
  # No commit of the Ticket's first-parent chain is on the Integration branch
  # (rebased onto something else, or unrelated histories): the merge-base is
  # the best remaining guess at the fork point.
  counter_base=$counter_merge_base
fi
if [ -n "$counter_base" ]; then
  if [ -n "$counter_merge_base" ]; then
    version_files=$(printf '%s\n' VERSION version.py version.go _version.py ${EXTRA_COUNTERS:+"$EXTRA_COUNTERS"} |
      awk 'NF && !seen[$0]++')
    counter_hits=$(numbered_hits "$counter_base" "$INTEGRATION_TIP" "$counter_merge_base" "$TICKET_TIP"
      version_hits "$counter_base" "$INTEGRATION_TIP" "$TICKET_TIP" "$version_files")
    if [ -n "$counter_hits" ]; then
      if [ -n "$NO_TICKET_WORKTREE" ]; then
        # Step 9.1: --ticket names main, which is read only, so the re-bump
        # goes on the integration branch. The lines below keep their side
        # labels: they are the machine format the header gives.
        warn "shared counters collide: re-bump them on the integration branch ($INTEGRATION; the ref $TICKET is read only), then run again; nothing merged, tests not run"
      else
        warn "shared counters collide: re-bump them on the ticket side ($TICKET), then run again; nothing merged, tests not run"
      fi
      printf '%s\n' "$counter_hits" >&2
      exit 6
    fi
  fi
fi

BEFORE=$(git -C "$WORKTREE" rev-parse HEAD)

# --- merge --------------------------------------------------------------------

if ! git -C "$WORKTREE" merge --no-ff --no-edit "$TICKET"; then
  outcome=1
  if git -C "$WORKTREE" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
    # The merge stopped halfway: conflicts, or a hook or signing failed at the
    # commit. Either way the merge is undone, so the caller starts from the
    # Integration branch as it was.
    conflicts=$(git -C "$WORKTREE" diff --name-only --diff-filter=U)
    if [ -n "$conflicts" ]; then
      warn "conflict merging $TICKET into $INTEGRATION; conflicted files:"
      printf '%s\n' "$conflicts" >&2
      outcome=3
    else
      warn "git merge stopped without conflicted files (a hook or commit signing failed?)"
    fi
    git -C "$WORKTREE" merge --abort ||
      { warn "git merge --abort failed; $WORKTREE may be left half merged"; exit 1; }
  else
    warn "git merge failed for a reason other than a conflict; nothing was merged"
  fi
  now=$(git -C "$WORKTREE" rev-parse HEAD)
  dirty=$(git -C "$WORKTREE" status --porcelain 2>/dev/null)
  if [ "$now" != "$BEFORE" ] || [ -n "$dirty" ]; then
    warn "$WORKTREE is not back to the state before the merge (HEAD $now); resolve by hand"
    exit 1
  fi
  if [ "$outcome" -eq 3 ]; then
    warn "merge aborted; $WORKTREE is back to the state before the merge"
  fi
  exit "$outcome"
fi
AFTER=$(git -C "$WORKTREE" rev-parse HEAD)
printf 'merge-ticket: merged %s into %s (%s)\n' "$TICKET" "$INTEGRATION" "$AFTER"

# --- tests --------------------------------------------------------------------

printf 'merge-ticket: running tests in %s: %s\n' "$WORKTREE" "$TEST_CMD"
( cd -P -- "$WORKTREE" && bash -c "$TEST_CMD" ) < /dev/null
test_rc=$?
if [ "$test_rc" -ne 0 ]; then
  warn "tests failed (exit $test_rc) after merging $TICKET into $INTEGRATION; the merge commit $AFTER stays"
  exit 4
fi
printf 'merge-ticket: tests passed\n'

# --- platform CI deferral (票 #263; 规格 #252) ---------------------------------
# An enabled Spec (a standalone line `平台 CI：Windows` in its body) closes no
# Ticket as it merges: the platform CI evidence command must judge the Ticket
# green first, and the session then calls this script again with --close-only.
# The merger reads the Spec body itself, so a session that forgets a flag cannot
# close an enabled Spec's Ticket early. A body that cannot be read, or an
# --integration that is not spec-<n>, defers too and says why: the session reruns
# the evidence command and goes by its exit code, never closes on a guess. With
# no --close-ticket there is no close to defer, so gh is not asked.
if [ -n "$CLOSE_TICKETS" ]; then
  defer_reason=
  spec_n=$(spec_number_from_branch "$INTEGRATION")
  if [ -z "$spec_n" ]; then
    defer_reason=no-spec-number
  elif spec_body=$( cd -P -- "$WORKTREE" && gh issue view "$spec_n" --json body --jq .body 2>/dev/null ); then
    if printf '%s\n' "$spec_body" | tr -d '\r' | grep -Fxq -- '平台 CI：Windows'; then
      defer_reason=enabled
    fi
  else
    defer_reason=body-unreadable
  fi
  if [ -n "$defer_reason" ]; then
    printf '%s\n' "$CLOSE_TICKETS" | awk 'NF && !seen[$0]++' |
      while IFS= read -r number; do
        [ -n "$number" ] || continue
        if [ -z "$spec_n" ]; then
          printf 'merge-ticket: platform_ci=deferred ticket=%s reason=%s\n' "$number" "$defer_reason"
        else
          printf 'merge-ticket: platform_ci=deferred spec=%s ticket=%s reason=%s\n' "$spec_n" "$number" "$defer_reason"
        fi
      done
    exit 0
  fi
fi

# --- tickets -------------------------------------------------------------------
# Only on this path: on every other exit nothing touches an issue (the header
# says why). gh runs in the integration worktree, so it resolves the repository
# from the same remote the session does. What is left for the session never
# changes the exit code: the merge and the test run did pass. A report whose
# item 6 (待主人做的验收) is not 无 skips every close below: the merger says so
# on stderr and stdout and exits 0 without calling gh.
evaluate_acceptance
if [ "$HITL" -eq 1 ]; then
  emit_hitl_note
  exit 0
fi

[ -z "$CLOSE_TICKETS" ] || printf '%s\n' "$CLOSE_TICKETS" |
  awk 'NF && !seen[$0]++' |
  while IFS= read -r number; do
    # A Ticket gh could not close does not stop the Tickets after it.
    close_ticket "$number"
  done
exit 0
