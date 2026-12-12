#!/usr/bin/env bash
# Close the Orca terminal of the unattended Spec session that runs this script.
# A Spec session calls it as its last step, so that it does not leave an idle
# tab behind. It never removes the worktree this terminal runs in: Orca refuses
# such a removal (since 2026-12-05), and a landed Spec worktree is removed from
# outside by the keeper's sweep (Landed cleanup, ADR 0007).
#
# Progress tabs are not this script's business: progress-tab.sh is retired by
# 规格 #26 and is neither run nor closed here.
#
# Before its own terminal it releases the Ticket worktrees of this Spec that
# are left (规格 #26, US20: Tickets first, then the Spec), through
# scripts/stage-dispatch.sh release, which refuses anything but a worker whose
# worker_done is recorded, whose report is on disk and that Orca reports
# settled; this script adds that the Ticket branch must be merged into the
# Integration branch and the worktree clean, so nothing unlanded is removed.
# The sidecars are read from the Spec's run directory (--run-dir), outside
# every worktree, so removing the Spec worktree loses none of them. A Ticket
# worktree that stays (its worker is not done, or it holds unmerged work)
# keeps the Spec worktree it hangs under: removing a parent orphans its
# children in Orca (docs/orca-smoke-2026-11-27.md, C2).
#
# Safety: this script only ever closes the one terminal it runs in, and the
# terminals of the Ticket workers it releases. It never closes another
# terminal, never passes --all to orca, and never removes the main worktree.
#
# Usage:
#   close-self.sh [--run-dir <dir>] [--remove-worktree <path>] [--dry-run]
#
# --run-dir <dir> is the Spec's run directory, the one stage-dispatch.sh wrote
# its sidecars to; without it no Ticket worktree is released. Whether or not a
# Ticket worktree of the Spec is left (git worktree list decides that) changes
# only what is recorded: this terminal's own Spec worktree is never removed
# here, it is left for Landed cleanup either way.
#
# It finds its own terminal in one of two forms, and needs Orca, the program
# ISS_ORCA names (default `orca` on PATH; see lib-orca.sh):
#   - the tab form: ORCA_TAB_ID and ORCA_AGENT_PANE (<tabId>:<leafId>) name the
#     pane, and `orca terminal list` resolves it to a handle;
#   - the adopted form (规格 #26, US24: a session Orca dispatched or adopted
#     may carry neither variable): ORCA_TERMINAL_HANDLE, the handle every
#     terminal Orca opens inherits, is asked of Orca with `terminal show
#     --terminal`. The pane is tried first; a pane Orca no longer lists falls
#     through to the handle.
# Outside Orca (Orca missing, or neither form available) it prints "skip: not
# in Orca" and exits 0 without doing anything. A session that names a terminal
# (either form) which Orca does not have exits 1.
#
# Closing its own terminal: when that terminal is the agent terminal of an
# Orca dispatch -- worker-list names a worker whose terminal is this handle --
# the session is a worker, and `worker-release --dispatch` is how it ends: once
# the dispatch is settled (worker-show), Orca closes the terminal and archives
# the transcript. A dispatch not settled (no worker_done yet), a release Orca
# refuses, and a terminal Orca retains (one the caller opened itself) are
# closed with `terminal close --tab` instead, as is every terminal Orca does
# not list as a worker. This is the last thing the script does.
#
# --remove-worktree <path> names the worktree of a landing Run:
#   - when <path> is this terminal's own worktree, it is never removed here:
#     Orca refuses to remove the worktree a terminal runs in (since
#     2026-12-05). The clean / merged / Ticket-worktree checks still run as
#     diagnostics and are recorded, but the worktree is always left for the
#     keeper's Landed cleanup (ADR 0007); this script then closes this terminal
#     and exits 0;
#   - when <path> is another worktree of the same repository (for example the
#     session runs in a tab of the main worktree), only this terminal is closed
#     and `git worktree remove <path>` plus `git branch -d <branch>` are run
#     without --force; a failure only warns;
#   - otherwise the worktree is kept and only this terminal is closed.
#
# A landing close also cleans up the remote integration branch: origin/spec-<n>
# is deleted (non-force) only when this mechanism pushed it — one of the Spec's
# execution tickets carries a platform CI evidence comment — and its commits are
# already in origin/main. The execution tickets are the Spec's sub-issues (the
# same rule SKILL.md uses: a native sub-issue list wins), plus any numbers on the
# Spec body's `实现票：` line (a map Spec lists none there). Any read along the
# way — the body, the sub-issues, a Ticket's comments — keeps the branch and is
# recorded with its reason; it never interrupts the close. A historical leftover
# remote branch is never touched; a failed delete is reported, not swallowed
# (规格 #252, 票 #264).
#
# --dry-run prints every orca/git write command instead of running it. Read-only
# checks (orca terminal list / terminal show / worker-list / worker-show, git
# status, git merge-base) still run, and stage-dispatch.sh release is printed
# in its stead.
#
# Test hooks: CLOSE_SELF_STAGE_DISPATCH swaps the release script;
# CLOSE_SELF_WORKER_PAGES bounds the pages of worker-list walked while looking
# for this session's dispatch (default 10).
#
# Exit codes:
#   0  closed (or skipped because this is not an Orca session)
#   1  the terminal was not found or a command failed
#  64  bad usage

set -u

SCRIPT_NAME=${0##*/}
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
# shellcheck source=lib-orca.sh
source "$SCRIPT_DIR/lib-orca.sh"

# The script directory in the form a native node reads: the decoder module is
# loaded by this directory (Rule 3, lib-platform.sh), and under Git Bash a
# POSIX path handed to a non-MSYS program is not translated for it.
SCRIPT_DIR_NATIVE=$(platform_native_path "$SCRIPT_DIR")

usage() {
  cat <<EOF
usage: $SCRIPT_NAME [--run-dir <dir>] [--remove-worktree <path>] [--dry-run]

Close the Orca terminal this script runs in (ORCA_TAB_ID + ORCA_AGENT_PANE, or
ORCA_TERMINAL_HANDLE), first releasing the Ticket worktrees of the Spec whose
sidecars are in --run-dir (merged, clean, worker done: Tickets before the Spec).
A --remove-worktree path that is this terminal's own worktree is never removed
here: it is left for Landed cleanup (the keeper's sweep removes it from
outside). A path that is another worktree is removed with plain git (never
--force) and only this terminal is closed. --dry-run prints the commands
instead. Outside Orca this prints "skip: not in Orca" and exits 0.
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

RUN_DIR=
REMOVE=
DRY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --run-dir)
      [ $# -ge 2 ] || usage_error '--run-dir requires a directory'
      [ -z "$RUN_DIR" ] || usage_error '--run-dir may only be given once'
      RUN_DIR=$2
      shift 2
      ;;
    --remove-worktree)
      [ $# -ge 2 ] || usage_error '--remove-worktree requires a path'
      [ -z "$REMOVE" ] || usage_error '--remove-worktree may only be given once'
      REMOVE=$2
      shift 2
      ;;
    --dry-run)
      DRY=1
      shift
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

# The main worktree of the repository a path belongs to, and the n of a
# worktree whose branch is spec-<n>. Both are pure reads, shared by the Ticket
# release below and the land worktree check of ticket #191.
main_worktree_path() {
  git -C "$1" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | head -n 1
}

spec_number() { # worktree -> n when its branch is spec-<n>, else nothing
  local branch
  branch=$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null) || return 0
  printf '%s\n' "$branch" | sed -n 's/^spec-\([1-9][0-9]*\)$/\1/p'
}

# --- the close-self log (规格 #189, ticket #190) --------------------------------
# One record per exit branch, appended to <Spec Run root>/close-self.log before
# the terminal is closed, so what a closing session decided stays readable
# after the terminal (and, with a worktree removal, the session) is gone. An
# exit record's format is fixed: a timestamp, mode=landing|park, exit=<key>,
# reason=..., path=..., orca_wt=<the worktreePath Orca returned, verbatim>,
# path_norm=<the normalised --remove-worktree path> and rc=..., one record per
# line. A landing close records `exit=deferred_to_landed_cleanup` instead of a
# removal: this session never removes its own worktree (Orca refuses it since
# 2026-12-05), so it is left for the keeper's Landed cleanup (ADR 0007).
#
# The file holds these line shapes, and only the first is an exit record:
#   - exit records:        `mode=<landing|park> exit=<key> reason=... path=...`
#   - the close-method:    `close method=<worker-release|terminal-close> ...`
#   - the land check:      `mode=landing land=<leftover|removed|unknown> ...`
#   - the remote branch:   `remote_branch=<deleted|kept|failed> spec=<n> ...`
#   - the sweep's cleanup: `landed_cleanup=<check|kept|removed|...> spec=<n> ...`
# The reader (find-next/scripts/launch-wave.sh) anchors on `mode=` for the last
# mode line and on ` exit=<key> reason=` for the last exit, which keeps the
# close-method, land, remote-branch and sweep lines out of the reader's way:
# none of them carries an ` exit=` field. A `remote_branch=kept …` line does
# carry its own `reason=` (which read kept the branch), but not the exit
# record's ` exit=<key> reason=` pair; a `landed_cleanup=kept … reason=…` line
# (written later by scripts/sweep-worktrees.sh, 规格 #281 票 #282) is read by a
# helper of its own so it cannot move the exit anchor. This is a fixed internal
# contract: the exit-key closed set is not widened for these helper lines, they
# gain no ` exit=` field, and the reader's anchoring stays as it is.
#
# Nothing is written with --dry-run or without --run-dir; a log that cannot be
# written only warns once and never changes the exit code or the close. The log
# is diagnosis only: no decision below reads it.

MODE=park
[ -n "$REMOVE" ] && MODE=landing
CLOSE_LOG=

close_log_write() { # <text>: one timestamped line, appended; no check, no warn
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$CLOSE_LOG" 2>/dev/null
}

close_log() { # <text>: one timestamped line; warn once if it cannot be written
  [ -n "$CLOSE_LOG" ] || return 0
  if ! close_log_write "$1"; then
    CLOSE_LOG=
    warn "could not write the close-self log; continuing without it"
  fi
}

log_exit() { # exit_key reason path orca_wt path_norm rc
  close_log "mode=$MODE exit=$1 reason=$2 path=$3 orca_wt=$4 path_norm=$5 rc=$6"
}

close_log_init() {
  [ -n "$RUN_DIR" ] || return 0
  [ "$DRY" -eq 1 ] && return 0
  CLOSE_LOG=$RUN_DIR/close-self.log
  if ! { : >> "$CLOSE_LOG"; } 2>/dev/null; then
    CLOSE_LOG=
    warn "could not write the close-self log at $RUN_DIR/close-self.log; continuing without it"
  fi
}

close_log_init

# --- the temporary landing worktree (规格 #189, ticket #191) --------------------
# A Run that landed went through step 9.2/9.3: 9.2 creates the temporary
# worktree <repo parent>/<repo>-wt/land-<n> and 9.3 removes it. A close with
# --remove-worktree (mode=landing) is such a Run, so it checks once whether that
# worktree is still there and appends the result to the same log:
# land=leftover|removed|unknown, land_path=<where it is>, land_n=<n>, and a
# reason when it cannot be told. It only looks (-d on the path, `git worktree
# list` to find the main worktree): nothing is ever deleted. A parked close (no
# --remove-worktree) never went through 9.3 and writes no land line. <n> comes
# from the branch of the --remove-worktree path (spec-<n>); <repo parent>/<repo>
# from its main worktree. When either cannot be had the record says
# land=unknown rather than being skipped.
land_record() {
  local n main land
  main=$(main_worktree_path "$REMOVE")
  n=$(spec_number "$REMOVE")
  if [ -z "$main" ]; then
    close_log "mode=landing land=unknown land_path= land_n= reason=could not read the main worktree of $REMOVE"
    return 0
  fi
  if [ -z "$n" ]; then
    close_log "mode=landing land=unknown land_path= land_n= reason=branch of $REMOVE is not spec-<n>"
    return 0
  fi
  land=$(printf '%s/%s-wt/land-%s\n' "$(dirname -- "$main")" "$(basename -- "$main")" "$n")
  if [ -d "$land" ]; then
    close_log "mode=landing land=leftover land_path=$land land_n=$n"
  else
    close_log "mode=landing land=removed land_path=$land land_n=$n"
  fi
}

[ "$MODE" = landing ] && land_record

if ! command -v "$(orca_exe)" >/dev/null 2>&1; then
  log_exit no_terminal "Orca is not installed (skip: not in Orca)" "$REMOVE" "" "" 0
  printf 'skip: not in Orca\n'
  exit 0
fi

norm_path() {
  if [ -d "$1" ]; then
    (cd -P -- "$1" 2>/dev/null && pwd -P) || return 1
  else
    printf '%s\n' "$1"
  fi
}

worktree_clean() {
  local out
  out=$(git -C "$1" status --porcelain 2>/dev/null) || return 1
  [ -z "$out" ]
}

worktree_merged() {
  local ref
  if git -C "$1" rev-parse --verify --quiet origin/HEAD >/dev/null 2>&1; then
    ref=origin/HEAD
  else
    ref=origin/main
  fi
  git -C "$1" merge-base --is-ancestor HEAD "$ref" >/dev/null 2>&1
}

# --- the remote integration branch of a landed Spec (规格 #252, 票 #264) --------
# A landing close touches origin/spec-<n> only when this mechanism pushed it:
# one of the Spec's execution tickets must carry an evidence comment
# (`## 平台 CI 证据（执行票 #<m>）`, the shape scripts/platform-ci-evidence.sh
# writes). The execution tickets are found the way SKILL.md finds them: the
# Spec's native sub-issues (`gh api …/issues/<n>/sub_issues`) first, plus the
# numbers on the body's `实现票：` line (regex aligned with
# pipeline-status.sh's lineReferences). A map Spec has no `实现票：` line; its
# tickets are only sub-issues. The delete also needs `git merge-base
# --is-ancestor origin/spec-<n> origin/main`, and it is never forced: plain
# `git push origin --delete spec-<n>`. A branch that is absent is a silent
# no-op — there is nothing to keep, so no record is written. A branch that is
# present but not evidenced or not yet in main is kept and recorded (never a
# historical leftover), and so is one whose ticket set could not be read (body /
# sub-issues / a Ticket's comments) — the reason says which read failed. A
# failed delete warns and is recorded instead of being swallowed. The reads
# still run under --dry-run, which prints the delete.
remote_branch_cleanup() { # <spec worktree>
  local wt=$1 n ref out
  n=$(spec_number "$wt")
  [ -n "$n" ] || return 0
  ref=refs/remotes/origin/spec-$n
  git -C "$wt" rev-parse --verify --quiet "$ref" >/dev/null 2>&1 || return 0
  # Refresh the remote-tracking ref first: a stale origin/spec-<n> could hide a
  # commit that is not in main yet, and this delete must never lose one.
  if ! git -C "$wt" fetch --quiet origin "spec-$n" >/dev/null 2>&1; then
    close_log "remote_branch=kept spec=$n reason=fetch-failed"
    return 0
  fi
  if ! git -C "$wt" merge-base --is-ancestor "$ref" refs/remotes/origin/main >/dev/null 2>&1; then
    close_log "remote_branch=kept spec=$n reason=not-in-main"
    return 0
  fi
  evidence_comment_on_tickets "$wt" "$n"
  case $? in
    0) ;;
    2) close_log "remote_branch=kept spec=$n reason=body-unreadable"; return 0 ;;
    3) close_log "remote_branch=kept spec=$n reason=subissues-unreadable"; return 0 ;;
    4) close_log "remote_branch=kept spec=$n reason=comments-unreadable"; return 0 ;;
    *) close_log "remote_branch=kept spec=$n reason=no-evidence-comment"; return 0 ;;
  esac
  if [ "$DRY" -eq 1 ]; then
    printf 'dry-run: git -C %s push origin --delete spec-%s\n' "$wt" "$n"
    return 0
  fi
  if out=$( cd "$wt" && git push origin --delete "spec-$n" 2>&1 ); then
    close_log "remote_branch=deleted spec=$n"
    printf 'close-self: deleted origin/spec-%s (its commits are in origin/main)\n' "$n"
  else
    close_log "remote_branch=failed spec=$n reason=$(printf '%s' "$out" | tail -n 1 | tr '\n' ' ')"
    warn "could not delete origin/spec-$n: $(printf '%s' "$out" | tail -n 1)"
  fi
}

# 0 when one of the Spec's execution tickets carries this mechanism's evidence
# comment; 1 when the reads succeeded but nothing matched; 2/3/4 when the Spec
# body / its sub-issues / a Ticket's comments could not be read. The caller keeps
# the remote branch on any of these and records the reason: deleting less is the
# safe direction.
evidence_comment_on_tickets() { # <worktree> <spec n>
  local wt=$1 n=$2 body subs tickets m comments
  body=$( cd "$wt" && gh issue view "$n" --json body --jq .body 2>/dev/null ) || return 2
  subs=$( cd "$wt" && gh api --paginate "repos/{owner}/{repo}/issues/$n/sub_issues" --jq '.[].number' 2>/dev/null ) || return 3
  # The Spec's own sub-issues first, then the numbers on the body's `实现票：`
  # line (the line-anchored shape pipeline-status.sh reads; a map Spec has none).
  tickets=$( {
    printf '%s\n' "$subs"
    printf '%s\n' "$body" \
      | grep -E '^[[:space:]]*([-*][[:space:]]+)?(\*\*[[:space:]]*)?(实现票[[:space:]]*([:：]|为|是)|Implementation[[:space:]]+tickets?[[:space:]]*[:：])' \
      | grep -oE '#[0-9]+' | tr -d '#'
  } | grep -E '^[0-9]+$' | sort -u)
  [ -n "$tickets" ] || return 1
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    comments=$( cd "$wt" && gh issue view "$m" --json comments --jq '.comments[].body' 2>/dev/null ) || return 4
    if printf '%s\n' "$comments" | grep -Fq -- "## 平台 CI 证据（执行票 #${m}）"; then
      return 0
    fi
  done <<EOF
$tickets
EOF
  return 1
}

ERR_FILE=$(mktemp "${TMPDIR:-/tmp}/close-self.XXXXXX") || exit 1
trap 'rm -f -- "$ERR_FILE" 2>/dev/null' EXIT

# --- this session's terminal ---------------------------------------------------
# HANDLE and WT_PATH come from Orca here, on every run, and are used at once;
# they are never kept. NAMED says the session claims a terminal (either form):
# one that claims one and resolves to none is an error, one that claims none
# is simply not in Orca. The pane is tried first; a pane Orca no longer lists
# falls through to the inherited handle.

FOUND=
LOOKUP=
NAMED=0

if [ -n "${ORCA_TAB_ID:-}" ] || [ -n "${ORCA_AGENT_PANE:-}" ]; then
  NAMED=1
  case "${ORCA_AGENT_PANE:-}" in
    *:*)
      TAB_ID=${ORCA_AGENT_PANE%%:*}
      LEAF_ID=${ORCA_AGENT_PANE#*:}
      ;;
    *)
      TAB_ID=
      LEAF_ID=
      ;;
  esac
  if [ -n "${ORCA_TAB_ID:-}" ] && [ -n "$TAB_ID" ] && [ -n "$LEAF_ID" ]; then
    if FOUND=$(orca_terminal_by_pane "$TAB_ID" "$LEAF_ID" 2>"$ERR_FILE"); then
      LOOKUP='orca terminal list --json'
    else
      case $? in
        3) warn "orca terminal list failed: $(head -n 1 "$ERR_FILE" 2>/dev/null)" ;;
        2) warn "could not parse orca terminal list --json output" ;;
        *) warn "no Orca terminal matches tab $TAB_ID leaf $LEAF_ID" ;;
      esac
    fi
  else
    warn "ORCA_TAB_ID and ORCA_AGENT_PANE do not name a pane, got tab '${ORCA_TAB_ID:-}' pane '${ORCA_AGENT_PANE:-}'"
  fi
fi

if [ -z "$FOUND" ] && [ -n "${ORCA_TERMINAL_HANDLE:-}" ]; then
  NAMED=1
  if FOUND=$(orca_terminal_by_handle "$ORCA_TERMINAL_HANDLE" 2>"$ERR_FILE"); then
    LOOKUP="orca terminal show --terminal $ORCA_TERMINAL_HANDLE --json"
  else
    warn "orca terminal show found no terminal for the inherited handle $ORCA_TERMINAL_HANDLE: $(head -n 1 "$ERR_FILE" 2>/dev/null)"
  fi
fi

if [ -z "$FOUND" ]; then
  if [ "$NAMED" -eq 1 ]; then
    log_exit no_terminal "no Orca terminal matches this session" "$REMOVE" "" "" 1
    exit 1
  fi
  log_exit no_terminal "not in Orca (skip: not in Orca)" "$REMOVE" "" "" 0
  printf 'skip: not in Orca\n'
  exit 0
fi

IFS=$'\t' read -r HANDLE WT_PATH <<< "$FOUND"

if [ "$DRY" -eq 1 ]; then
  printf 'dry-run: %s\n' "$LOOKUP"
fi

REMOVE_NORM=
if [ -n "$REMOVE" ]; then
  REMOVE_NORM=$(norm_path "$REMOVE") || {
    warn "could not resolve the worktree path: $REMOVE"
    log_exit bad_path_arg "could not resolve the worktree path" "$REMOVE" "$WT_PATH" "" 1
    exit 1
  }
fi

# --- the Ticket worktrees of this Spec first -----------------------------------
# (规格 #26, US20) The sidecars stage-dispatch.sh left in the run directory
# name the Ticket worktrees that are still there. Each one goes through
# stage-dispatch.sh release, which refuses anything but a worker whose
# worker_done is recorded, whose report is on disk and that Orca reports
# settled, and then releases it, closes its terminal and removes the worktree
# with its branch; on top of that a Ticket branch must be merged into the
# Integration branch and the worktree clean, or it is kept: nothing unlanded
# is ever removed. A Ticket worktree that stays keeps the Spec worktree it
# hangs under, since removing a parent orphans its children in Orca
# (docs/orca-smoke-2026-11-27.md, C2).

STAGE_DISPATCH=${CLOSE_SELF_STAGE_DISPATCH:-$SCRIPT_DIR/stage-dispatch.sh}
SEEN=' '
WOULD_RELEASE=' '

# The Ticket worktrees git still registers under a Spec worktree: the ones on
# a branch spec-<n>-t<m>, one path per line.
ticket_worktrees_of() { # spec worktree
  local n
  n=$(spec_number "$1")
  [ -n "$n" ] || return 0
  git -C "$1" worktree list --porcelain 2>/dev/null |
    awk -v pattern="^branch refs/heads/spec-${n}-t[1-9][0-9]*\$" '
      /^worktree / { path = substr($0, 10); next }
      $0 ~ pattern { print path }
    '
}

# The Ticket dispatches left in the run directory: for every interactive
# sidecar whose worktree the dispatch made and that was not released,
# sidecar<US>worktree<US>branch<US>base branch (US is the unit separator, \x1f:
# branch and base may be empty, and a tab would let read fold them together
# and hand base's place to branch).
ticket_sidecars() {
  [ -n "$RUN_DIR" ] || return 0
  if [ ! -d "$RUN_DIR" ]; then
    warn "run directory not found: $RUN_DIR; no Ticket worktree is released through it"
    return 0
  fi
  node -e '
    const fs = require("fs"), path = require("path");
    const runDir = process.argv[1];
    let names = [];
    try { names = fs.readdirSync(runDir).sort(); } catch { process.exit(0); }
    for (const name of names) {
      if (!/^dispatch-.*\.json$/.test(name)) continue;
      let value;
      try { value = JSON.parse(fs.readFileSync(path.join(runDir, name), "utf8")); } catch { continue; }
      if (!value || value.form !== "interactive" || value.worktree_created !== true) continue;
      if (typeof value.worktree !== "string" || value.worktree === "" || value.released_at) continue;
      process.stdout.write([path.join(runDir, name), value.worktree,
        String(value.branch || ""), String(value.base_branch || "")].join("\x1f") + "\n");
    }
  ' "$RUN_DIR"
}

release_tickets() {
  local sidecar worktree branch base reason status
  while IFS=$'\x1f' read -r sidecar worktree branch base; do
    [ -n "$sidecar" ] || continue
    case "$SEEN" in *" $worktree "*) continue ;; esac
    SEEN="$SEEN$worktree "
    if [ ! -d "$worktree" ]; then
      printf 'close-self: Ticket worktree %s is already gone (%s)\n' "$worktree" "${sidecar##*/}"
      continue
    fi
    [ -n "$base" ] || base=${branch%-t*}
    reason=
    if ! worktree_clean "$worktree"; then
      reason="worktree $worktree has uncommitted or untracked changes"
    elif ! git -C "$worktree" merge-base --is-ancestor "$branch" "$base" >/dev/null 2>&1; then
      reason="branch $branch is not merged into $base"
    fi
    if [ -n "$reason" ]; then
      warn "keeping Ticket worktree $worktree: $reason"
      log_exit ticket_warn "$reason" "$worktree" "$WT_PATH" "$REMOVE_NORM" 0
      continue
    fi
    if [ "$DRY" -eq 1 ]; then
      WOULD_RELEASE="$WOULD_RELEASE$worktree "
      printf 'dry-run: stage-dispatch.sh release --sidecar %s (worker-release, terminal close, orca worktree rm --worktree path:%s --force --delete-branch)\n' \
        "$sidecar" "$worktree"
      continue
    fi
    "$STAGE_DISPATCH" release --sidecar "$sidecar" || {
      status=$?
      warn "keeping Ticket worktree $worktree: stage-dispatch.sh release exited $status"
      log_exit ticket_warn "stage-dispatch.sh release exited $status" "$worktree" "$WT_PATH" "$REMOVE_NORM" "$status"
    }
  done < <(ticket_sidecars)
}

release_tickets

# Whether a Spec worktree may go: no Ticket worktree of that Spec may be
# registered any more (one --dry-run would have released does not count).
keep_for_tickets() { # spec worktree -> 0 when it must be kept, and says why
  local path left=
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    case "$WOULD_RELEASE" in *" $path "*) continue ;; esac
    left="$left $path"
  done < <(ticket_worktrees_of "$1")
  [ -n "$left" ] || return 1
  warn "keeping Spec worktree $1: Ticket worktree(s) left, not merged, or a worker not done (${left# }); removing the parent would orphan them"
  return 0
}

# --- this session's own close ---------------------------------------------------
# A session Orca dispatched or adopted is a worker: its terminal is the agent
# terminal of a dispatch. That dispatch is found in worker-list, by its
# terminal being this session's handle; the list is walked page by page until
# it turns up or the list ends, at most CLOSE_SELF_WORKER_PAGES pages. An Orca
# that cannot answer, or a list cut short, leaves it empty, and the terminal is
# closed as a plain one, which works either way. A worker Orca has already
# released is not this session.

WORKER_PAGES=${CLOSE_SELF_WORKER_PAGES:-10}

self_dispatch() { # prints the dispatch whose agent terminal is this session's
  local cursor= page=0 list rows next line
  while :; do
    page=$((page + 1))
    list=$(orca_orchestration_worker_list ${cursor:+--cursor "$cursor"} 2>"$ERR_FILE") || {
      warn "orca orchestration worker-list failed: $(head -n 1 "$ERR_FILE" 2>/dev/null); closing this terminal as a plain one"
      return 0
    }
    rows=$(printf '%s' "$list" | HANDLE=$HANDLE node -e '
      const fs = require("fs"), path = require("path");
      const {workerListPage} = require(path.join(process.argv[1], "lib-orca-receipt.js"));
      let value;
      try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(2); }
      const page = workerListPage(value);
      if (!page) process.exit(2);
      const mine = page.workers.find((worker) =>
        worker.terminal === process.env.HANDLE && worker.terminalState !== "released");
      if (mine && mine.dispatchId) { process.stdout.write("dispatch\t" + mine.dispatchId + "\n"); process.exit(0); }
      process.stdout.write("cursor\t" + (page.nextCursor == null ? "" : String(page.nextCursor)) + "\n");
    ' "$SCRIPT_DIR_NATIVE") || {
      warn 'could not parse orca orchestration worker-list --json output; closing this terminal as a plain one'
      return 0
    }
    next=
    while IFS= read -r line; do
      case "$line" in
        dispatch$'\t'*) printf '%s' "${line#dispatch$'\t'}"; return 0 ;;
        cursor$'\t'*) next=${line#cursor$'\t'} ;;
      esac
    done <<< "$rows"
    [ -n "$next" ] || return 0
    [ "$page" -ge "$WORKER_PAGES" ] && return 0
    cursor=$next
  done
}

SELF_DISPATCH=$(self_dispatch)

# The settled test stage-dispatch.sh release makes too: Orca releases a worker
# only once it is settled. Prints 1 when Orca reports it so (stage or state
# settled, succeeded or failed), else 0.
dispatch_settled() { # dispatch -> prints 1 when Orca reports it settled
  orca_orchestration_worker_show "$1" 2>"$ERR_FILE" | node -e '
    const fs = require("fs"), path = require("path");
    const {workerShow} = require(path.join(process.argv[1], "lib-orca-receipt.js"));
    let value;
    try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(1); }
    const show = workerShow(value);
    const words = show.stage + " " + show.state + " " + show.liveness;
    process.stdout.write(/settled|succeeded|failed/.test(words) ? "1" : "0");
  ' "$SCRIPT_DIR_NATIVE" || printf 0
}

# The last thing this script does. A dispatch's agent terminal is released:
# with the dispatch settled, worker-release makes Orca close the terminal and
# archive the transcript. A dispatch not settled, a release Orca refuses, and
# a terminal Orca retains are closed with terminal close --tab instead, as is
# every terminal Orca does not list as a worker.
close_self() {
  local settled=1 receipt state
  if [ -n "$SELF_DISPATCH" ]; then
    settled=$(dispatch_settled "$SELF_DISPATCH")
    if [ "$settled" = 1 ]; then
      if [ "$DRY" -eq 1 ]; then
        printf 'dry-run: orca orchestration worker-release --dispatch %s --json\n' "$SELF_DISPATCH"
        return 0
      fi
      close_log "close method=worker-release dispatch=$SELF_DISPATCH settled=$settled"
      receipt=$(orca_orchestration_worker_release "$SELF_DISPATCH" 2>"$ERR_FILE") &&
        state=$(printf '%s' "$receipt" | node -e '
          const fs = require("fs");
          let value;
          try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(1); }
          process.stdout.write(String(((value && value.result) || {}).state || ""));
        ') && case "$state" in
          released|already_released) return 0 ;;
        esac
      warn "orca orchestration worker-release did not release $SELF_DISPATCH (state=${state:-none}: $(head -n 1 "$ERR_FILE" 2>/dev/null)); closing the terminal instead"
      close_log "close method=terminal-close dispatch=$SELF_DISPATCH settled=$settled reason=worker-release did not release (state=${state:-none})"
    else
      warn "dispatch $SELF_DISPATCH is not settled; closing the terminal, and Orca releases the dispatch once its terminal is gone"
      close_log "close method=terminal-close dispatch=$SELF_DISPATCH settled=$settled reason=dispatch not settled"
    fi
  else
    close_log "close method=terminal-close dispatch=none settled=na"
  fi
  if [ "$DRY" -eq 1 ]; then
    printf 'dry-run: orca terminal close --terminal %s --tab\n' "$HANDLE"
    return 0
  fi
  orca_terminal_close "$HANDLE"
}

if [ -z "$REMOVE" ]; then
  log_exit park "no --remove-worktree (parked)" "" "$WT_PATH" "" 0
  close_self || { warn "orca terminal close failed"; exit 1; }
  exit 0
fi

WT_NORM=
if [ -n "$WT_PATH" ]; then
  WT_NORM=$(norm_path "$WT_PATH") || WT_NORM=$WT_PATH
fi

if [ -n "$WT_NORM" ] && [ "$REMOVE_NORM" = "$WT_NORM" ]; then
  # The worktree belongs to this terminal.
  MAIN_WT=$(main_worktree_path "$REMOVE_NORM")
  if [ -n "$MAIN_WT" ]; then
    MAIN_NORM=$(norm_path "$MAIN_WT") || MAIN_NORM=$MAIN_WT
    if [ "$REMOVE_NORM" = "$MAIN_NORM" ]; then
      warn "$REMOVE_NORM is the main worktree; keeping it and only closing this terminal"
      log_exit main_checkout_guard "path is the main worktree" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0
      close_self || { warn "orca terminal close failed"; exit 1; }
      exit 0
    fi
  fi
  reason=
  if ! worktree_clean "$REMOVE_NORM"; then
    reason="worktree $REMOVE_NORM has uncommitted or untracked changes"
  elif ! worktree_merged "$REMOVE_NORM"; then
    reason="branch of $REMOVE_NORM is not merged into origin's default branch"
  fi
  if [ -n "$reason" ]; then
    warn "$reason; keeping the worktree and only closing this terminal"
    case "$reason" in
      *uncommitted*) log_exit dirty "$reason" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0 ;;
      *) log_exit not_merged "$reason" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0 ;;
    esac
    close_self || { warn "orca terminal close failed"; exit 1; }
    exit 0
  fi
  if keep_for_tickets "$REMOVE_NORM"; then
    log_exit ticket_worktree_left "Ticket worktree(s) left under it" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0
    close_self || { warn "orca terminal close failed"; exit 1; }
    exit 0
  fi
  remote_branch_cleanup "$REMOVE_NORM"
  # This worktree is never removed from here: Orca refuses to remove the
  # worktree its terminal runs in (since 2026-12-05). The checks above are
  # diagnostics only; the worktree is left for the keeper's sweep, which removes
  # a landed Spec from outside (Landed cleanup, ADR 0007). The exit is rc=0.
  printf 'close-self: leaving worktree %s for Landed cleanup (the keeper sweep removes it)\n' "$REMOVE_NORM"
  if [ "$DRY" -eq 1 ]; then
    printf 'dry-run: leave worktree %s for Landed cleanup (the keeper sweep removes it)\n' "$REMOVE_NORM"
    close_self
    exit 0
  fi
  log_exit deferred_to_landed_cleanup "left for Landed cleanup (the keeper sweep removes it from outside)" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0
  close_self || { warn "orca terminal close failed"; exit 1; }
  exit 0
fi

# The path is not this terminal's worktree: never remove the main worktree and
# never close a whole workspace. Remove just that worktree with plain git, then
# close this terminal.
if [ -n "$REMOVE_NORM" ] && [ -n "$WT_NORM" ] && [ "$REMOVE_NORM" != "$WT_NORM" ]; then
  MAIN_WT=$(main_worktree_path "$REMOVE_NORM")
  if [ -n "$MAIN_WT" ]; then
    MAIN_NORM=$(norm_path "$MAIN_WT") || MAIN_NORM=$MAIN_WT
    if [ "$REMOVE_NORM" = "$MAIN_NORM" ]; then
      warn "$REMOVE_NORM is the main worktree; keeping it and only closing this terminal"
      log_exit main_checkout_guard "path is the main worktree" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0
      close_self || { warn "orca terminal close failed"; exit 1; }
      exit 0
    fi
  fi
  BRANCH=$(git -C "$REMOVE_NORM" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
  if keep_for_tickets "$REMOVE_NORM"; then
    log_exit ticket_worktree_left "Ticket worktree(s) left under it" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0
    close_self || { warn "orca terminal close failed"; exit 1; }
    exit 0
  fi
  printf 'close-self: removing worktree %s with git and closing this terminal\n' "$REMOVE_NORM"
  if [ "$DRY" -eq 1 ]; then
    printf 'dry-run: git -C %s worktree remove %s\n' "$REMOVE_NORM" "$REMOVE_NORM"
    if [ -n "$BRANCH" ]; then
      printf 'dry-run: git -C %s branch -d %s\n' "${MAIN_WT:-$REMOVE_NORM}" "$BRANCH"
    fi
    close_self
    exit 0
  fi
  # Each git command records its own real exit code: a failing `git worktree
  # remove` (a dirty worktree, 128) is not flattened to 1, and the rc= field
  # keeps the first failure while a failing `git branch -d` adds its own real
  # code to the reason. Both codes stay readable in the one exit record.
  #
  # The removal is asked of git from the main worktree, not from inside the
  # worktree being removed: `git -C <dir>` makes <dir> git's own working
  # directory, and a process cannot delete the directory it stands in on
  # Windows -- the contents go and the top-level directory is left behind (票
  # #298). The main worktree knows every linked worktree of the same
  # repository; when it cannot be told (a bare repository, a git failure), git
  # runs from inside as before.
  rc=0
  branch_note=
  leftover_note=
  if [ -n "$MAIN_WT" ]; then
    git -C "$MAIN_WT" worktree remove "$REMOVE_NORM" || {
      rc=$?
      warn "git worktree remove $REMOVE_NORM failed; it may still exist"
    }
  else
    git -C "$REMOVE_NORM" worktree remove "$REMOVE_NORM" || {
      rc=$?
      warn "git worktree remove $REMOVE_NORM failed; it may still exist"
    }
  fi
  # git must not just say it removed the worktree: the directory has to be
  # gone. When it is still there after a success, say so -- as a warning, and
  # in the exit record -- and leave it: deleting it here would mean a recursive
  # remove of a worktree, exactly what 票 #298 forbids.
  if [ "$rc" -eq 0 ] && [ -e "$REMOVE_NORM" ]; then
    leftover_note="; directory still present after removal"
    warn "git worktree remove reported success but $REMOVE_NORM is still there; it is left in place (no recursive delete, 票 #298)"
  fi
  if [ -n "$BRANCH" ]; then
    git -C "${MAIN_WT:-$REMOVE_NORM}" branch -d "$BRANCH" || {
      branch_rc=$?
      branch_note="; branch -d rc=$branch_rc"
      [ "$rc" -ne 0 ] || rc=$branch_rc
      warn "git branch -d $BRANCH failed; the branch is kept"
    }
  fi
  log_exit plain_git_remove "removed with plain git (branch ${BRANCH:-none}${branch_note}${leftover_note})" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" "$rc"
  close_self || { warn "orca terminal close failed"; exit 1; }
  exit 0
fi

warn "could not compare $REMOVE_NORM with this terminal's worktree ($WT_NORM); only closing this terminal"
log_exit cannot_compare "could not compare with this terminal's worktree" "$REMOVE_NORM" "$WT_PATH" "$REMOVE_NORM" 0
close_self || { warn "orca terminal close failed"; exit 1; }
exit 0
