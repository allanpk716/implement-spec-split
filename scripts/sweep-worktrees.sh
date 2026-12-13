#!/usr/bin/env bash
# Sweep the abandoned Spec and Ticket worktrees of this machine's registered
# repositories (规格 #26, US17; ADR 0004).
#
# Orca keeps the branch of a worktree it removes unless told otherwise, and
# removing a parent worktree leaves its children behind as orphans, so worktrees
# and branches pile up. This script finds what nobody needs any more and, unless
# --dry-run is given, removes it with its branch (`orca worktree rm --force
# --delete-branch`). The keeper calls it once a round; it is a script of this
# repository and runs on its own, so the keeper's fate does not affect it.
#
# A worktree is swept only when every one of these holds:
#   1. it belongs to a registered repository: one with a Launch state
#      (~/.cache/implement-spec-split/launch/<owner>__<name>.json) whose
#      auto_land is not false, located through Orca's repo registry (falling
#      back to ~/orca/<name> and ~/orca/workspaces/<name>);
#   2. its branch is a Spec branch spec-<n> or a Ticket branch spec-<n>-t<m>;
#      anything else (a feature branch, a detached worktree) is not this
#      pipeline's and is skipped;
#   3. it is neither the main worktree nor the worktree this command runs in;
#   4. its Spec is not parked: the newest Spec Run root of the Spec
#      (<runs>/<name>-<n>-<YYYYmmdd>-<HHMM>/run.json) does not say phase
#      parked (the worktree keeps the unlanded work for Recovery);
#   5. its Spec is not claimed: `claim.sh status <n>` prints free (active and
#      interrupted both keep it);
#   6. no live worker is in it: the workers worker-list lists for its workspace
#      are asked of worker-show one by one, and every one exited (none at all
#      is fine). A live worker keeps it; so does anything Orca cannot vouch for
#      -- a worker whose liveness is neither live nor exited (the one exception
#      is the settled external-terminal accounting row worker_verdict
#      recognises by its terminal handle), a worker-show that fails, a list
#      Orca cannot answer or that cannot be read, a list cut short at
#      SWEEP_PAGES, and a list scoped to the Run bound to the calling terminal
#      (scope.source bound: it says nothing about the other Runs) -- since
#      "no live worker" is a claim about every worker. That last one has
#      a second witness, though (GitHub #100): `orca worktree ps --json` is
#      bound to no Run and lists every worktree Orca knows with its open
#      agents. A candidate it lists with a live agent is kept: one working, or
#      one idle (JSON "done") or exited whose worktree still has a live
#      terminal -- Orca keeps a done row after the terminal closed
#      (liveTerminalCount 0, hasAttachedPty false), and that agent is gone.
#      One it does not list, on a host its page says it covered, has no live
#      worker and is judged like one worker-list listed nobody for. A ps that
#      fails, cannot be read, is cut short at its row limit (--limit asks for
#      1000 rows so that it is not) or names no host scope keeps everything
#      like a list Orca cannot answer; so does, for that candidate, a host the
#      page left out ("ps 未覆盖 <host>（覆盖范围：...）": an empty answer for a
#      host is not evidence that it has no workers);
#   7. it is clean (no uncommitted or untracked change) and its branch is an
#      ancestor of origin's default branch (origin/HEAD, else origin/main, else
#      main), or the branch is already gone: nothing unlanded is ever removed.
#
# Landed cleanup (规格 #281 票 #282; ADR 0007, GLOSSARY): for a pure Spec branch
# (exactly spec-<n>, not a Ticket branch spec-<n>-t<m>) whose claim reads
# interrupted, the sweep first asks whether the Spec has landed, before rule 5
# keeps it for its claim. The exit qualifies only when all of these hold: Spec
# issue #<n> is closed (`gh issue view`, a nonzero gh or an unreadable state
# keeps it), its branch is an ancestor of origin's default branch (the same
# ancestry rule as rule 7: a squash or rebase landing is not an ancestor and
# keeps it), `git status --porcelain` succeeds and is empty, the claim is not
# active, Orca vouches there is no live worker (the same witness as rule 6; an
# Orca that cannot answer keeps it, except for a settled external-terminal
# accounting row whose terminal handle the terminal list can classify), and no
# terminal of it or of its Ticket worktrees has a live agent (the shared predicate
# `connected && !orphaned && agentIdentity`, lib-state.js
# isLiveAgentTerminal). A qualifying Spec is removed in order: each of its
# Ticket worktrees (branch spec-<n>-t<m>, found in git's worktree list, not in
# the candidate order; any one that is not clean, not merged, is the main
# worktree or the worktree this command runs in (rule 3), or has an agent the
# witness cannot rule out, keeps the whole Spec) is removed first, then the
# Spec worktree's terminals with no live agent are closed, then the Spec
# worktree is removed with its branch (`orca worktree rm --force
# --delete-branch`). A step that fails stops that Spec and is logged; the next
# round retries. Every other case falls through to rules 1-7 unchanged, so a
# Ticket branch, a parked Spec, an active claim and a Spec that is not this
# pipeline's are untouched; the remote branch is never deleted. A parked Spec
# never reaches the exit: its issue is open, and the general parked rule keeps
# it before gh is asked. A Spec parked and then merged and its issue closed by
# hand is outside this: its newest run.json still says parked, so the parked
# rule keeps it before gh is asked and it needs one manual cleanup (审查 r3
# 取舍 3 A). --dry-run lists the would-be removal of the Spec worktree and of
# each Ticket worktree that goes with it, and writes nothing.
# Each step is appended to the Spec Run's close-self.log when its Run root is
# known (timestamped landed_cleanup=... lines, carrying no `mode=` or
# ` exit=` anchor, which are close-self's; an external tool's stderr is
# stripped of them before it is appended). The `check` lines are buffered and
# appended only when the exit is confirmed and about to remove; a round that
# keeps a Spec writes only its `kept` line, deduped when the same Spec is kept
# for the same reason again, so the last line stays the decision; the
# candidate's final line still goes to stdout like every other worktree's, and
# each Ticket worktree removal is one `removed` line of its own.
#
# The candidates are the worktrees git lists for the repository plus the ones
# Orca lists for it (by repoId), joined on the real path. A Ticket worktree
# Orca lists with parentWorktreeId null is an orphan (its Spec worktree is
# gone) and is named as one; an Orca entry whose directory no longer exists is
# a left-over registration and is removed the same way. Without a repo id (the
# repository was not found in Orca's repo list) only the Orca entries whose
# path git already lists count: the list is then every repository's, and
# another repository's worktree is never a candidate. The Orca list is an
# addition: without it the git worktrees are judged all the same.
#
# Usage:
#   sweep-worktrees.sh [--dry-run] [--repo <owner/name>]
#
#   --dry-run  list what would be removed and why everything else is kept;
#              remove nothing
#   --repo     only this repository, given as owner/name
#
# Output, one line per worktree, tab-separated: repository, action, path,
# reason. Actions: would-remove (--dry-run), removed, keep, skip (not a Spec
# or Ticket branch, or a repository that is not registered or has auto_land
# false), failed. The last line per repository is a summary: repository,
# summary, -, the counts.
#
# Environment:
#   SWEEP_CLAIM             claim.sh (default the one next to this script)
#   SWEEP_LAUNCH_STATE_DIR  Launch state directory (default
#                          $ISS_LAUNCH_STATE_DIR, else
#                          ~/.cache/implement-spec-split/launch)
#   SWEEP_RUNS_DIR          the parent of the Spec Run roots (default
#                          $ISS_STATE_DIR/runs, else
#                          ~/.cache/implement-spec-split/runs)
#   SWEEP_PAGES             pages of the worker list walked at most (default 10)
#   SWEEP_GH                the gh executable the Landed cleanup exit reads a
#                          Spec's issue state with (default `gh`)
#   ISS_ORCA                the Orca executable (default `orca`), read by
#                          scripts/lib-orca.sh; every Orca call goes through it
#
# Exit codes: 0 round finished (also when nothing was swept, and when a worker
# could not be vouched for: only that worktree was kept; each worktree is
# judged on its own), 64 usage error, 1 the worker list could not be trusted
# for some repository -- or, for a list scoped to the calling terminal's Run,
# the ps that speaks for it could not (nothing of it was removed) --, claim.sh
# could not answer for a candidate (only that candidate was kept), or a
# removal failed.

set -u

SCRIPT_NAME=${0##*/}
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
# shellcheck source=lib-orca.sh
source "$SCRIPT_DIR/lib-orca.sh"

# The script directory in the form a native node reads: the decoder module is
# loaded by this directory (Rule 3, lib-platform.sh), and under Git Bash a
# POSIX path handed to a non-MSYS program is not translated for it.
SCRIPT_DIR_NATIVE=$(platform_native_path "$SCRIPT_DIR")

CLAIM=${SWEEP_CLAIM:-$SCRIPT_DIR/claim.sh}
GIT=${SWEEP_GIT:-git}
GH=${SWEEP_GH:-gh}
LAUNCH_STATE_DIR=${SWEEP_LAUNCH_STATE_DIR:-${ISS_LAUNCH_STATE_DIR:-$HOME/.cache/implement-spec-split/launch}}
RUNS_ROOT=${SWEEP_RUNS_DIR:-${ISS_STATE_DIR:-$HOME/.cache/implement-spec-split}/runs}
PAGES=${SWEEP_PAGES:-10}

usage() {
  cat <<EOF
usage: $SCRIPT_NAME [--dry-run] [--repo <owner/name>]

Sweep the abandoned Spec and Ticket worktrees (branches spec-<n> and
spec-<n>-t<m>) of the registered repositories (Launch state with auto_land):
those with no live worker, no claim, a Spec that is not parked, a clean tree
and a branch merged into origin's default branch are removed with their branch
(orphans and left-over Orca registrations included). A Spec whose own claim is
interrupted but whose Spec issue is closed and whose branch has landed is
removed by Landed cleanup: its Ticket worktrees first, then its idle terminals,
then the Spec worktree with its branch. The main worktree and the worktree this
runs in are never removed. --dry-run lists instead of removing, the Ticket
worktrees included.

  --dry-run  list what would be removed and why the rest is kept
  --repo     only this repository (owner/name)

Environment: SWEEP_CLAIM, SWEEP_LAUNCH_STATE_DIR, SWEEP_RUNS_DIR, SWEEP_PAGES
(10), SWEEP_GH (default gh), ISS_ORCA (the Orca executable, see lib-orca.sh).
Output: one tab-separated line per worktree (repository, action, path, reason)
and a summary line per repository.
EOF
}

usage_error() {
  printf '%s: %s\n' "$SCRIPT_NAME" "$1" >&2
  usage >&2
  exit 64
}

DRY=0
ONLY_REPO=

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)
      DRY=1
      shift
      ;;
    --repo)
      [ $# -ge 2 ] || usage_error '--repo requires <owner/name>'
      ONLY_REPO=$2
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

case "${ONLY_REPO:-}" in
  '') ;;
  */*) ;;
  *) usage_error "--repo must be <owner/name>, got '$ONLY_REPO'" ;;
esac
case "$PAGES" in
  ''|*[!0-9]*|0) usage_error "SWEEP_PAGES must be a positive integer, got '$PAGES'" ;;
esac

for tool in node "$GIT" "$(orca_exe)"; do
  command -v "$tool" >/dev/null 2>&1 ||
    { printf '%s: %s is required but was not found on PATH\n' "$SCRIPT_NAME" "$tool" >&2; exit 1; }
done
[ -f "$CLAIM" ] ||
  { printf '%s: claim.sh not found: %s\n' "$SCRIPT_NAME" "$CLAIM" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/sweep.XXXXXX") || {
  printf '%s: could not create a temporary directory\n' "$SCRIPT_NAME" >&2
  exit 1
}
trap 'rm -f "$WORK"/* 2>/dev/null; rmdir "$WORK" 2>/dev/null' EXIT

# The worktree this command runs in, if any: never a candidate for removal.
HERE_WT=$("$GIT" rev-parse --show-toplevel 2>/dev/null || true)
# The same path in the spelling node resolves (lib-fs.js realPath), which is what
# the Ticket worktree table below is keyed on: git prints /c/... under Git Bash
# while node's realpath gives C:\..., so the rule-3 guard has to compare like
# with like or a sweep run by hand from inside a Ticket worktree would remove it
# (审查 r4 Standards 1). The realpath comes back in node's native spelling and
# every table it is compared against is the shell's MSYS one, so the boundary
# converts once more (票 #302 平台 CI fix r1). Falls back to git's spelling when
# it cannot resolve.
HERE_REAL=$(
  [ -n "${HERE_WT:-}" ] &&
    ISS_LIB_FS="$SCRIPT_DIR_NATIVE/lib-fs.js" HERE_WT="$(platform_native_path "$HERE_WT")" node -e '
      process.stdout.write(require(process.env.ISS_LIB_FS).realPath(process.env.HERE_WT));
    ' 2>/dev/null ||
    printf '%s' "${HERE_WT:-}"
)
HERE_REAL=$(platform_msys_path "${HERE_REAL:-}")

# --- node helpers ------------------------------------------------------------

# The registered repositories (Launch state files), with whether they land
# unattended; only those are swept.
list_repos() { # prints repo<US>auto_land
  LAUNCH_STATE_DIR=$LAUNCH_STATE_DIR ONLY_REPO=${ONLY_REPO:-} \
  ISS_LIB_STATE="$SCRIPT_DIR_NATIVE/lib-state.js" node -e '
    const fs = require("fs"), path = require("path");
    const stateModel = require(process.env.ISS_LIB_STATE);
    const dir = process.env.LAUNCH_STATE_DIR;
    const want = (process.env.ONLY_REPO || "").toLowerCase();
    const rows = [];
    let files = [];
    try { files = fs.readdirSync(dir); } catch (_) {}
    for (const name of files.sort()) {
      const match = name.match(/^([^_]+)__(.+)\.json$/);
      if (!match) continue;
      const repo = match[1] + "/" + match[2];
      if (want && repo.toLowerCase() !== want) continue;
      let value = null;
      try { value = JSON.parse(fs.readFileSync(path.join(dir, name), "utf8")); } catch (_) {}
      rows.push([repo, stateModel.isAutoLandAllowed(value) ? "1" : "0"].join("\x1f"));
    }
    process.stdout.write(rows.join("\n") + (rows.length ? "\n" : ""));
  '
}

# The Orca repo registry maps owner/name to the local checkout; prints
# path<TAB>Orca repo id, or nothing. Every registry entry matching the repo is
# printed and the existence judgment happens here in the shell (票 #291): the
# registered path arrives either in the native spelling a native orca.exe
# prints (C:/...) or in the MSYS spelling this shell spells (/c/...), and
# node's fs resolves an MSYS path against the current drive, where it never
# exists -- every repo then read as 找不到本地 checkout. The shell's [ -d ] reads
# both spellings; the first existing one wins, the old first-existing-entry
# order preserved.
repo_path() { # repo -> path<TAB>repo id
  local found= candidate= id=
  while IFS=$'\t' read -r candidate id; do
    if [ -n "$candidate" ] && [ -d "$candidate" ]; then
      found=$candidate$'\t'$id
      break
    fi
  done < <(REPO_WANT=$1 node -e '
    const fs = require("fs");
    const want = process.env.REPO_WANT.toLowerCase();
    let value = null;
    try { value = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch (_) {}
    const repos = value && value.result && Array.isArray(value.result.repos) ? value.result.repos : [];
    for (const repo of repos) {
      const key = String((repo.gitRemoteIdentity && repo.gitRemoteIdentity.canonicalKey) || "")
        .toLowerCase().replace(/^github\.com\//, "");
      if (key !== want) continue;
      const candidate = String(repo.path || "");
      if (candidate) process.stdout.write(candidate + "\t" + String(repo.id || "") + "\n");
    }
  ' "$WORK/orca-repos.json")
  printf '%s' "$found"
}

origin_slug() { # path -> owner/name of origin, or nothing
  "$GIT" -C "$1" remote get-url origin 2>/dev/null |
    sed -E 's#\.git$##; s#^.*[:/]([^/:]+/[^/]+)$#\1#' | tr '[:upper:]' '[:lower:]'
}

# The candidates of one repository: git's worktrees plus Orca's entries for it,
# joined on the real path. One row per worktree: path<US>branch<US>isMain
# <US>orphan<US>exists<US>inOrca<US>here<US>host<US>spec<US>kind (US is the unit
# separator, \x1f: a detached worktree has an empty branch column, which a tab
# would collapse and so shift every flag one column left). host is the execution
# host Orca's list gives the worktree; a git worktree Orca does not list takes
# the host of the repository's checkout (its main worktree), since it sits on
# the same machine -- empty only when the checkout itself is not listed. spec is
# the branch's Spec number, empty when the branch is not this pipeline. A Ticket
# branch Orca lists with no parent is an orphan. Orca's list is filtered by the
# repository's id; when Orca's repo list did not give one (the checkout was
# found through ~/orca) the list is every repository's, and an entry counts
# only when git already lists its path -- the path is then the evidence that it
# is this repository's -- so a left-over registration git does not know is out
# of reach.
candidates() { # repo id
  REPO_ID=${1:-} HERE_WT="${HERE_WT:+$(platform_native_path "$HERE_WT")}" ISS_LIB_STATE="$SCRIPT_DIR_NATIVE/lib-state.js" ISS_LIB_FS="$SCRIPT_DIR_NATIVE/lib-fs.js" node -e '
    const fs = require("fs");
    const {worktreeIdentities, branchIdentity} = require(process.env.ISS_LIB_STATE);
    const {realPath} = require(process.env.ISS_LIB_FS);
    const hostOf = (item) => String(item.hostId || (item.identity && item.identity.executionHostId) || "");
    const rows = new Map();
    const add = (path, branch, flags) => {
      if (!path) return;
      const key = realPath(path);
      const row = rows.get(key) || {path: key, branch: "", isMain: 0, orphan: 0, exists: 0, inOrca: 0, host: ""};
      if (branch) row.branch = branch;
      for (const name of flags) row[name] = 1;
      row.exists = fs.existsSync(key) ? 1 : 0;
      rows.set(key, row);
    };
    let porcelain = "";
    try { porcelain = fs.readFileSync(process.argv[1], "utf8"); } catch (_) {}
    for (const worktree of worktreeIdentities(porcelain)) {
      add(worktree.path, worktree.branch, worktree.isMain ? ["isMain"] : []);
    }
    let value = null;
    try { value = JSON.parse(fs.readFileSync(process.argv[2], "utf8")); } catch (_) {}
    const list = value && value.result && Array.isArray(value.result.worktrees) ? value.result.worktrees : [];
    const repoId = process.env.REPO_ID || "";
    for (const item of list) {
      if (!item || !item.path) continue;
      // Without a repo id the list covers every repository: an entry counts
      // only when git already lists its path (the path is the evidence).
      if (repoId ? String(item.repoId || "") !== repoId : !rows.has(realPath(item.path))) continue;
      const branch = String(item.branch || "");
      const identity = branchIdentity(branch);
      const flags = ["inOrca"];
      if (item.isMainWorktree === true) flags.push("isMain");
      if (identity.kind === "ticket" && item.parentWorktreeId == null) flags.push("orphan");
      add(item.path, branch, flags);
      const row = rows.get(realPath(item.path));
      if (row && !row.host) row.host = hostOf(item);
    }
    // A git worktree Orca never registered sits on the machine of the checkout.
    let anchor = "";
    for (const row of rows.values()) if (row.isMain && row.host) anchor = row.host;
    const here = process.env.HERE_WT ? realPath(process.env.HERE_WT) : "";
    for (const row of rows.values()) {
      const marks = [row.isMain, row.orphan, row.exists, row.inOrca, here && row.path === here ? 1 : 0];
      // The Spec number of the branch (empty when the branch is not this
      // pipeline) and its kind (spec, ticket or other), classified once by
      // branchIdentity; the candidate loop reads them instead of parsing the
      // ref, so a Ticket branch is never mistaken for its Spec.
      const identity = branchIdentity(row.branch);
      const spec = identity.kind === "other" ? "" : String(identity.spec);
      process.stdout.write([row.path, row.branch, ...marks, row.host || anchor, spec, identity.kind].join("\x1f") + "\n");
    }
  ' "$WORK/worktrees.txt" "$WORK/orca-worktrees.json"
}

# Every worker Orca lists, page by page, as realpath<TAB>dispatchId rows kept
# in WORKERS; SCOPE is what the list said it covers. The page is normalized by
# the one decoder (workerListPage); result.scope.source is not part of the
# page that module lays out, so sweep reads it from the raw receipt itself.
# Exits 1 when Orca fails, 2 when a page cannot be read, 3 when the list was
# cut short at SWEEP_PAGES.
walk_workers() {
  local cursor= page=0 list rows line next w
  WORKERS=
  SCOPE=
  while :; do
    page=$((page + 1))
    list=$(orca_orchestration_worker_list ${cursor:+--cursor "$cursor"} 2>"$WORK/worker-list.err") || return 1
    rows=$(printf '%s' "$list" | ISS_LIB_FS="$SCRIPT_DIR_NATIVE/lib-fs.js" node -e '
      const fs = require("fs"), path = require("path");
      const {workerListPage} = require(path.join(process.argv[1], "lib-orca-receipt.js"));
      const {realPath} = require(process.env.ISS_LIB_FS);
      let value;
      try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(2); }
      const page = workerListPage(value);
      if (!page) process.exit(2);
      // scope.source stays with the caller: the decoder page contract does not
      // carry it, and only the sweep scope witness reads it.
      const scope = value.result && value.result.scope && value.result.scope.source;
      const out = ["scope\t" + String(scope || "")];
      for (const worker of page.workers) {
        if (!worker.dispatchId) continue;
        const workspace = worker.workspace;
        const cut = workspace.indexOf("::");
        out.push(realPath(cut >= 0 ? workspace.slice(cut + 2) : workspace) + "\t" + worker.dispatchId);
      }
      out.push("cursor\t" + (page.nextCursor == null ? "" : String(page.nextCursor)));
      process.stdout.write(out.join("\n") + "\n");
    ' "$SCRIPT_DIR_NATIVE") || return 2
    next=
    while IFS= read -r line; do
      case "$line" in
        cursor$'\t'*) next=${line#cursor$'\t'} ;;
        scope$'\t'*) SCOPE=${line#scope$'\t'} ;;
        *)
          # A worker row's first column is node's realPath (native spelling);
          # the shell compares it with candidate rows in the MSYS spelling, so
          # the boundary converts (票 #291).
          w=${line%%$'\t'*}
          WORKERS="${WORKERS}$(platform_msys_path "$w")"$'\t'"${line#*$'\t'}"$'\n' ;;
      esac
    done <<< "$rows"
    [ -n "$next" ] || return 0
    [ "$page" -ge "$PAGES" ] && return 3
    cursor=$next
  done
}

# What the workers of one worktree are, each asked of worker-show (never of
# the list): none | exited | live<TAB>dispatch | unverifiable<TAB>evidence.
# The receipt is read through the one decoder (workerShow), which lays out
# liveness, state, stage, terminal and terminalState; Orca's liveness is still
# the verdict, with one addition (票 #289): a worker Orca settled and then left
# behind as an external terminal's accounting row -- liveness unverifiable,
# stage settled, state succeeded or failed (the two states worker-release
# itself calls settled), terminalState retained -- is judged by the terminal
# handle the row still names. The handle is looked up in the whole terminal
# index, not only in the worker's own worktree: a live agent terminal keeps
# the worktree; an absent or idle handle means the terminal is gone and the
# worker is exited. A terminal list Orca cannot answer, a row without a handle,
# or any other unverifiable shape stays unverifiable.
worker_verdict() { # worktree realpath
  local want=$1 dispatches dispatch show liveness state stage terminal terminal_state
  local terminal_kind evidence= verdict=exited
  dispatches=$(printf '%s\n' "$WORKERS" | awk -F'\t' -v w="$want" '$1 == w { print $2 }')
  [ -n "$dispatches" ] || { printf 'none'; return 0; }
  for dispatch in $dispatches; do
    show=$(orca_orchestration_worker_show "$dispatch" 2>"$WORK/worker-show.err" | node -e '
      const fs = require("fs"), path = require("path");
      const {workerShow} = require(path.join(process.argv[1], "lib-orca-receipt.js"));
      let value;
      try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(1); }
      const row = workerShow(value);
      process.stdout.write([row.liveness, row.state, row.stage, row.terminal, row.terminalState].join("\t"));
    ' "$SCRIPT_DIR_NATIVE") || show=
    IFS=$'\t' read -r liveness state stage terminal terminal_state <<< "$show"
    case "$liveness" in
      live) printf 'live\t%s' "$dispatch"; return 0 ;;
      exited) ;;
      *)
        if [ "$liveness" = unverifiable ] && [ "$stage" = settled ] &&
           { [ "$state" = succeeded ] || [ "$state" = failed ]; } &&
           [ "$terminal_state" = retained ] && [ -n "$terminal" ] &&
           terminal_index_once; then
          terminal_kind=$(awk -F'\t' -v h="$terminal" '$2 == h { print $3; exit }' "$WORK/terminals.tsv")
          case "$terminal_kind" in
            live) printf 'live\t%s' "$dispatch"; return 0 ;;
            *) ;; # gone or idle: the worker is exited
          esac
        else
          verdict=unverifiable; evidence="$evidence $dispatch liveness=${liveness:-unknown}"
        fi
        ;;
    esac
  done
  if [ "$verdict" = exited ]; then printf 'exited'; else printf 'unverifiable\t%s' "${evidence# }"; fi
}

# `orca worktree ps --json`, indexed -- the witness for a worker-list scoped to
# the calling terminal's Run, since ps is bound to no Run and lists every
# worktree Orca knows with its open agents. WORK/ps.tsv gets one row per
# worktree, realpath<TAB>live agents ("<type> <state> (<terminal>)",
# comma-separated); a candidate's host is the one its candidate row carries
# (candidates()), not read off this index. Liveness is judged the same way for
# every agent state (GitHub #100 r3): a worktree with a live terminal
# (liveTerminalCount > 0 or hasAttachedPty true) keeps every agent it lists
# live, exited and done included -- the agent's process may be gone while a
# human's shell sits in the worktree. Without a live terminal an exited agent
# is not live, and neither is a done one (JSON for the idle agent at its
# prompt: Orca keeps a done row after the terminal closed, liveTerminalCount 0
# and hasAttachedPty false, and that agent is gone); a done row whose worktree
# does not say (either field missing) counts as live, and any other state
# counts as live. On success prints the hosts the page covered
# (result.hostScope.hostIds, comma-separated) and exits
# 0; otherwise prints why the page is no evidence and exits 1 when Orca fails,
# 2 when its output is not ps JSON (no worktrees list), 3 when the page was cut
# short at its row limit (truncated: a worktree missing from a cut page proves
# nothing), 4 when it names no host scope (a candidate on a host the page left
# out cannot be told from one it covered).
ps_index() {
  local rc ppath paga
  orca_worktree_ps > "$WORK/ps.json" 2>"$WORK/ps.err" || {
    printf 'orca worktree ps 失败：%s' "$(head -n 1 "$WORK/ps.err" 2>/dev/null)"
    return 1
  }
  ISS_LIB_FS="$SCRIPT_DIR_NATIVE/lib-fs.js" node -e '
    const fs = require("fs");
    const {realPath} = require(process.env.ISS_LIB_FS);
    const source = process.argv[1], rows = process.argv[2];
    let value;
    try { value = JSON.parse(fs.readFileSync(source, "utf8")); } catch { process.stdout.write("orca worktree ps 的输出无法解析"); process.exit(2); }
    const result = value && value.result;
    if (!result || !Array.isArray(result.worktrees)) { process.stdout.write("orca worktree ps 的输出无法解析"); process.exit(2); }
    if (result.truncated === true) { process.stdout.write("orca worktree ps 输出被截断（truncated），覆盖范围不可信"); process.exit(3); }
    const scope = result.hostScope;
    if (!scope || !Array.isArray(scope.hostIds)) { process.stdout.write("ps 输出缺 hostScope 字段，无法确认覆盖范围，整仓不删"); process.exit(4); }
    // A live terminal in the worktree -- either field saying so -- keeps every
    // agent in it live, whatever Orca says of the state of the agent: its
    // process may have exited while the shell of a person stays (checked
    // before the state, for exited too: the r2 predicate let exited through
    // first).
    const hasLiveTerminal = (w) => (typeof w.liveTerminalCount === "number" && w.liveTerminalCount > 0) || w.hasAttachedPty === true;
    // No live terminal left in the worktree: both fields must say so. A done
    // row without them is read as live (the conservative side).
    const noLiveTerminal = (w) => typeof w.liveTerminalCount === "number" && w.liveTerminalCount <= 0 && w.hasAttachedPty === false;
    const live = (agent, w) => {
      const state = String((agent && agent.state) || "");
      if (hasLiveTerminal(w)) return true;
      if (state === "exited") return false;
      if (state === "done") return !noLiveTerminal(w);
      return true;
    };
    const lines = [];
    for (const worktree of result.worktrees) {
      if (!worktree || !worktree.path) continue;
      const open = (Array.isArray(worktree.agents) ? worktree.agents : [])
        .filter((agent) => agent && live(agent, worktree))
        .map((agent) => String(agent.agentType || "agent") + " " + String(agent.state || "unknown") +
          (agent.address ? " (" + agent.address + ")" : ""));
      lines.push([realPath(worktree.path), open.join(", ")].join("\t"));
    }
    fs.writeFileSync(rows, lines.join("\n") + (lines.length ? "\n" : ""));
    process.stdout.write(scope.hostIds.map(String).join(","));
  ' "$WORK/ps.json" "$WORK/ps.tsv"
  rc=$?
  # The rows are node realPaths (native spelling); the shell reads them with
  # candidate rows and Ticket rows in the MSYS spelling, so the boundary
  # converts (票 #302 平台 CI fix r1). The node's own exit code (1 Orca failed,
  # 2 unparseable, 3 truncated, 4 no hostScope) is the verdict, so it is kept.
  if [ "$rc" -eq 0 ] && [ -s "$WORK/ps.tsv" ]; then
    : > "$WORK/ps.msys.tsv"
    while IFS=$'\t' read -r ppath paga; do
      printf '%s\t%s\n' "$(platform_msys_path "$ppath")" "$paga" >> "$WORK/ps.msys.tsv"
    done < "$WORK/ps.tsv"
    mv "$WORK/ps.msys.tsv" "$WORK/ps.tsv"
  fi
  return "$rc"
}

# What the ps index says of one worktree: none | ps-live<TAB>agents |
# uncovered<TAB>reason. A worktree in the index is judged by its live agents
# (none = no live one). One that is not in it has no live worker only on a host
# the page covered; its host is the one the candidate row carries (Orca's entry,
# else the checkout's). A host the page left out, or one that cannot be named
# at all, is not evidence: the worktree is kept, the host and the page's
# coverage are named.
ps_verdict() { # worktree realpath, its host
  local want=$1 row
  row=$(awk -F'\t' -v w="$want" '$1 == w { print "listed\t" $2; exit }' "$WORK/ps.tsv")
  if [ -n "$row" ]; then
    if [ -n "${row#listed$'\t'}" ]; then printf 'ps-live\t%s' "${row#listed$'\t'}"; else printf 'none'; fi
    return 0
  fi
  if [ -z "${2:-}" ]; then
    printf 'uncovered\tps 未覆盖 本机（Orca 的工作区列表里没有该仓库的 checkout，无法得知它的 host；覆盖范围：%s），无法确认 worker 状态，不删' "${PS_HOSTS:-无}"
    return 0
  fi
  case ",${PS_HOSTS}," in
    *",$2,"*) printf 'none' ;;
    *) printf 'uncovered\tps 未覆盖 %s（覆盖范围：%s），无法确认 worker 状态，不删' "$2" "${PS_HOSTS:-无}" ;;
  esac
}

# The newest Spec Run root of a repository and Spec, or nothing. Which Run root
# is the newest is lib-state.js's rule (票 #246); reading a file under it stays
# with the caller. parked() and the Landed cleanup log both need the root.
run_root_for() { # repo name, spec -> path of the newest Run root, or nothing
  RUNS_ROOT="${RUNS_ROOT:+$(platform_native_path "$RUNS_ROOT")}" ISS_LIB_STATE="$SCRIPT_DIR_NATIVE/lib-state.js" node -e '
    const fs = require("fs"), path = require("path");
    const {newestRunRoot} = require(process.env.ISS_LIB_STATE);
    let names = [];
    try {
      names = fs.readdirSync(process.env.RUNS_ROOT, {withFileTypes: true})
        .filter((entry) => entry.isDirectory()).map((entry) => entry.name);
    } catch (_) {}
    const newest = newestRunRoot(names, process.argv[1], process.argv[2]);
    if (newest) process.stdout.write(path.join(process.env.RUNS_ROOT, newest));
  ' "$1" "$2"
}

# Whether the Spec is parked, read from its newest Spec Run root.
parked() { # repo name, spec -> 0 when parked
  local root
  root=$(run_root_for "$1" "$2")
  [ -n "$root" ] || return 1
  RUN_FILE="$root/run.json" node -e '
    const fs = require("fs");
    try {
      const value = JSON.parse(fs.readFileSync(process.env.RUN_FILE, "utf8"));
      process.exit(value.phase === "parked" ? 0 : 1);
    } catch (_) { process.exit(1); }
  '
}

worktree_clean() { # path -> 0 when git status --porcelain is empty
  local out
  out=$("$GIT" -C "$1" status --porcelain 2>/dev/null) || return 1
  [ -z "$out" ]
}

# origin's default branch, the first of these that exists.
origin_main_ref() { # repo -> origin/HEAD | origin/main | main
  local ref
  for ref in origin/HEAD origin/main main; do
    if "$GIT" -C "$1" rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1; then
      printf '%s' "$ref"
      return 0
    fi
  done
  return 1
}

# A branch is merged when it is an ancestor of origin's default branch, or
# when it is already gone (nothing is left to lose, and --delete-branch is a
# no-op).
branch_merged() { # repo branch-ref
  local base
  base=$(origin_main_ref "$1") || return 1
  "$GIT" -C "$1" rev-parse --verify --quiet "$2^{commit}" >/dev/null 2>&1 || return 0
  "$GIT" -C "$1" merge-base --is-ancestor "$2" "$base" >/dev/null 2>&1
}

# The state of a Spec issue, as gh reports it: closed | open | (empty on a
# failure). A nonzero gh, unreadable output or no state all leave it empty, and
# the Landed cleanup exit treats an empty state as "cannot confirm landed" and
# keeps the Spec. The repo is owner/name. A failure exits with gh's own status
# (1, 4, 127 ...) so the kept line carries the real rc (发现 5).
gh_issue_state() { # repo, spec -> closed|open, gh's exit status when it cannot answer
  local out rc
  out=$("$GH" issue view "$2" --repo "$1" --json state 2>"$WORK/gh.err"); rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  printf '%s' "$out" | node -e '
    const fs = require("fs");
    let value;
    try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(1); }
    const state = String((value && value.state) || "").toLowerCase();
    if (state !== "closed" && state !== "open") process.exit(1);
    process.stdout.write(state);
  '
}

# The Ticket worktrees git still registers under a Spec: the ones on a branch
# exactly spec-<n>-t<m>, one real-path<TAB>branch-ref<TAB>isMain line per line.
# Read from git's worktree list rather than from the candidate order so every
# Ticket of the Spec is seen; the worktree identity and the branch
# classification come from lib-state.js (worktreeIdentities, branchIdentity),
# never from a regex here (MAINTAINING 第 83 条: the module is the one place
# both live). The path is fs.realpathSync's -- the same spelling the candidate
# rows, the worker list and the terminal index are keyed on (审查 r3 Standards
# 1) -- and isMain marks the repository's main worktree, so rule 3 (never the
# main worktree) can hold for a Ticket worktree too (审查 r3 Standards 2).
ticket_worktrees_list() { # spec worktree, spec -> path<TAB>refs/heads/spec-<n>-t<m><TAB>isMain
  local rc rows tpath tref tmain
  "$GIT" -C "$1" worktree list --porcelain > "$WORK/tickets.txt" 2>"$WORK/tickets.err"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  rows=$(SPEC_N=$2 ISS_LIB_STATE="$SCRIPT_DIR_NATIVE/lib-state.js" ISS_LIB_FS="$SCRIPT_DIR_NATIVE/lib-fs.js" node -e '
    const fs = require("fs");
    const {worktreeIdentities, branchIdentity} = require(process.env.ISS_LIB_STATE);
    const {realPath} = require(process.env.ISS_LIB_FS);
    const want = Number(process.env.SPEC_N);
    let text = "";
    try { text = fs.readFileSync(process.argv[1], "utf8"); } catch (_) {}
    const out = [];
    for (const worktree of worktreeIdentities(text)) {
      const identity = branchIdentity(worktree.branch);
      if (identity.kind === "ticket" && identity.spec === want) {
        out.push([realPath(worktree.path), worktree.branch, worktree.isMain ? "1" : "0"].join("\t"));
      }
    }
    process.stdout.write(out.join("\n") + (out.length ? "\n" : ""));
  ' "$WORK/tickets.txt") || return $?
  # The rows are node realPaths (native spelling); every consumer from here on
  # is this shell -- the verdict tables, candidates.tsv, the orca selector, the
  # emitted lines and the close-self log -- in the MSYS spelling, so the
  # boundary converts (票 #302 平台 CI fix r1).
  while IFS=$'\t' read -r tpath tref tmain; do
    [ -n "$tpath" ] || continue
    printf '%s\t%s\t%s\n' "$(platform_msys_path "$tpath")" "$tref" "$tmain"
  done <<< "$rows"
}

# `orca terminal list --json`, indexed once before anything is removed:
# WORK/terminals.tsv gets one row per terminal, realpath<TAB>handle<TAB>live|idle.
# Whether a terminal is a live agent's is lib-state.js's rule
# (isLiveAgentTerminal, 取舍 1 B), the same one pipeline-status reads; every
# other terminal is idle and may be closed. A list that fails or cannot be
# parsed exits 1 / 2 so the caller keeps the Spec. The index and its result
# code are cached for the whole round (票 #289): worker_verdict may read it for
# a settled retained external-terminal row, and the Landed cleanup terminal
# check reuses the same answer instead of asking Orca once per dispatch.
terminal_index() {
  local list rc tw th tk
  list=$(orca_terminal_list 2>"$WORK/terminal.err"); rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  printf '%s' "$list" | ISS_LIB_STATE="$SCRIPT_DIR_NATIVE/lib-state.js" ISS_LIB_FS="$SCRIPT_DIR_NATIVE/lib-fs.js" node -e '
    const fs = require("fs");
    const {isLiveAgentTerminal} = require(process.env.ISS_LIB_STATE);
    const {realPath} = require(process.env.ISS_LIB_FS);
    let value;
    try { value = JSON.parse(fs.readFileSync(0, "utf8")); } catch { process.exit(2); }
    const terminals = value && value.result && Array.isArray(value.result.terminals)
      ? value.result.terminals : null;
    if (!terminals) process.exit(2);
    const lines = [];
    for (const terminal of terminals) {
      if (!terminal || !terminal.handle) continue;
      lines.push([realPath(String(terminal.worktreePath || "")), String(terminal.handle),
        isLiveAgentTerminal(terminal) ? "live" : "idle"].join("\t"));
    }
    fs.writeFileSync(process.argv[1], lines.join("\n") + (lines.length ? "\n" : ""));
  ' "$WORK/terminals.tsv"
  rc=$?
  # node's own code is the verdict (2 unparseable or no result.terminals; a
  # failing list is caught above): without this capture a parse failure fell
  # through the empty-if below and returned 0, and the Landed cleanup and
  # worker_verdict both read that as "no live terminal" -- fail-open where the
  # contract at the top says keep (审查 3 硬违规 1 / Spec c3). The shape is
  # ps_index's: capture, return, convert only on success.
  [ "$rc" -eq 0 ] || return "$rc"
  # The rows are node realPaths (native spelling); the shell reads them with
  # candidate rows in the MSYS spelling, so the boundary converts (票 #291).
  if [ -s "$WORK/terminals.tsv" ]; then
    : > "$WORK/terminals.msys.tsv"
    while IFS=$'\t' read -r tw th tk; do
      printf '%s\t%s\t%s\n' "$(platform_msys_path "$tw")" "$th" "$tk" >> "$WORK/terminals.msys.tsv"
    done < "$WORK/terminals.tsv"
    mv "$WORK/terminals.msys.tsv" "$WORK/terminals.tsv"
  fi
}

# The one terminal read of a round, success or failure alike: the first caller
# runs terminal_index and records its exit code in WORK/terminals.rc; every
# later caller gets that code back, so a dispatch's verdict and the
# removal-time terminal check see the same list and a failed read is not
# retried until the next round. The file, not a shell variable, is the cache:
# worker_verdict runs inside a command substitution, so a variable set there
# would not survive to the caller that later needs the same answer.
terminal_index_once() {
  local rc
  if [ -f "$WORK/terminals.rc" ]; then
    rc=$(head -n 1 "$WORK/terminals.rc")
    return "$rc"
  fi
  terminal_index
  rc=$?
  printf '%s\n' "$rc" > "$WORK/terminals.rc"
  return "$rc"
}

# The handles of one worktree's terminals of one kind (live|idle), one per line.
terminals_of() { # worktree realpath, live|idle
  [ -f "$WORK/terminals.tsv" ] || return 0
  awk -F'\t' -v w="$1" -v k="$2" '$1 == w && $3 == k { print $2 }' "$WORK/terminals.tsv"
}

# The host a candidate row carries for a worktree, by its real path: a Ticket
# worktree is judged by its own host, never the Spec worktree's (发现 6). Empty
# when the worktree is not a candidate row -- then a ps witness reads it as
# uncovered and keeps it, never looser than the general rule.
candidate_host() { # realpath -> host column of its candidate row, or empty
  [ -f "$WORK/candidates.tsv" ] || return 0
  # The rows are unit-separator separated (a tab would collapse an empty
  # branch column); awk on macOS does not read \x1f as that byte, so the split
  # is done the way the file was written.
  # MSYS2_ENV_CONV_EXCL: the want path is the MSYS spelling the rows are keyed
  # on, and MSYS rewrites path-looking env values handed to a native node (the
  # test-doctor needles, 票 #302 平台 CI fix r1) -- rewritten, it matched no
  # row, so a ps witness read every Ticket worktree's host as unknown and the
  # Landed cleanup's kept line said 本机 instead of naming the Ticket's own
  # host (票 #302 平台 CI fix r2). Off MSYS the variable is inert.
  MSYS2_ENV_CONV_EXCL='CANDIDATE_WANT' CANDIDATE_WANT=$1 node -e '
    const fs = require("fs");
    let text = "";
    try { text = fs.readFileSync(process.argv[1], "utf8"); } catch (_) {}
    for (const line of text.split("\n")) {
      const cols = line.split("\x1f");
      if (cols[0] === process.env.CANDIDATE_WANT) {
        process.stdout.write(cols[7] || "");
        break;
      }
    }
  ' "$WORK/candidates.tsv"
}

# The first line of an external tool's error file, made safe to append to the
# close-self log: its newlines and tabs become spaces, and the log's own anchors
# (`mode=` and ` exit=`) are neutralised, so a tool's message can never read as
# a close-self or land record and never moves the reader's last-mode anchor. Cut
# short so one line stays one line.
err_line() { # error file -> one safe line
  head -n 1 "${1:-}" 2>/dev/null | tr '\n\r\t' '   ' |
    sed -e 's/mode=/mode_/g' -e 's/ exit=/ exit_/g' | cut -c1-200
}

# Append one Landed cleanup step to the Spec Run's close-self.log, when the Run
# root is known and this is not --dry-run. Each line carries a timestamp (the
# sweep's own lines had none) and no `mode=` or ` exit=` anchor (close-self's
# own fixed records), so launch-wave and close-self keep reading their log the
# same way.
landed_log() { # run root, line
  [ "$DRY" -eq 0 ] || return 0
  [ -n "${1:-}" ] || return 0
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" >> "$1/close-self.log"
}

# The buffered `check` lines, appended together when the exit is confirmed and
# about to remove: a round that keeps the Spec writes only its deduped `kept`
# line, so the log neither grows with a check line per round nor loses "the
# last line is the decision" (发现 2).
landed_log_many() { # run root, newline-joined lines
  [ "$DRY" -eq 0 ] || return 0
  [ -n "${1:-}" ] || return 0
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && landed_log "$1" "$line"
  done <<< "${2:-}"
}

# A `landed_cleanup=kept` line, appended unless the log's last kept line
# already names the same Spec with the same reason: a round that keeps a Spec
# again for the same reason adds nothing (a parked Spec never reaches here).
landed_log_kept() { # run root, spec, reason, extra fields
  local root=$1 spec=$2 reason=$3 extra=${4:-} last
  [ "$DRY" -eq 0 ] || return 0
  [ -n "${root:-}" ] || return 0
  last=$(grep -- 'landed_cleanup=kept ' "$root/close-self.log" 2>/dev/null | tail -n 1)
  case "$last" in
    *"landed_cleanup=kept spec=$spec reason=$reason "*|*"landed_cleanup=kept spec=$spec reason=$reason") return 0 ;;
  esac
  landed_log "$root" "landed_cleanup=kept spec=$spec reason=$reason$extra"
}

# The witness's verdict for one worktree: worker_verdict when the worker list
# speaks for every Run (witness=list), ps_verdict when ps had to speak for it
# (witness=ps). One helper so the Landed cleanup exit and the general rules
# judge by the same evidence, never by two hand-copied dispatch shapes.
verdict_of() { # witness, worktree realpath, host
  if [ "$1" = ps ]; then
    ps_verdict "$2" "${3:-}"
  else
    worker_verdict "$2"
  fi
}

# What a verdict means, in one place (审查 r3 Standards 4): pass (no live worker
# -- none or exited), live (a live worker, by the list or by ps), uncovered (a
# host ps left out) or unverifiable (Orca cannot vouch). The three call sites
# differ only in their reason text and the judgement flag; the classification
# lives here so a new verdict is added once, not three times.
verdict_kind() { # verdict -> pass | live | uncovered | unverifiable
  case "$1" in
    none|exited) printf 'pass' ;;
    live$'\t'*|ps-live$'\t'*) printf 'live' ;;
    uncovered$'\t'*) printf 'uncovered' ;;
    *) printf 'unverifiable' ;;
  esac
}

# Whether this round's Landed cleanup took a Spec: its number is recorded as the
# cleanup commits, and its Ticket worktrees' candidate rows (built before that
# removal) are skipped rather than reported a second time.
spec_landed() { # spec -> 0 when this round removed its Spec
  [ -f "$WORK/landed.specs" ] || return 1
  grep -Fxq -- "$1" "$WORK/landed.specs"
}

# --- one repository -----------------------------------------------------------

emit() { # repo action path reason
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"
}

# The Landed cleanup exit (规格 #281 票 #282; ADR 0007, GLOSSARY). It runs for
# a pure Spec branch whose claim reads interrupted, before the general "has a
# claim -> keep" rule, and only when every check holds: the Spec issue is
# closed, the branch is an ancestor of origin's default branch, the worktree is
# clean, the claim is not active, and Orca reports no live agent in the Spec
# worktree or (取舍 1 B) in any of its Ticket worktrees -- a live agent's
# terminal keeps the whole Spec; every other terminal is idle. It then removes
# the Ticket worktrees first (each clean, merged and agent-free, else the whole
# Spec stays), closes the Spec worktree's idle terminals, and removes the Spec
# worktree with its branch. A failed precondition returns 1 with LANDED_REASON
# set and LANDED_JUDGEMENT=1 when the evidence could not be told (an uncovered
# host), so the caller falls through to the general rules (which keep it for
# the interrupted claim). A step that fails emits `failed` and returns 0
# (handled), so the worktree is never reported twice. --dry-run only lists the
# would-be removal (the Ticket worktrees too) and writes nothing.
#
# The `check` lines are buffered and appended together only once the exit is
# confirmed and about to remove: a kept Spec leaves just its deduped `kept` line
# in close-self.log, so the log does not grow a check line per round (发现 2).
#
# The counts are handed back explicitly, never by bumping the caller's locals
# from inside: LANDED_RESULT is would-remove|removed|failed (empty for a kept
# precondition failure), and LANDED_WOULD / LANDED_REMOVED / LANDED_FAILED say
# how many rows this exit emitted for the caller to count.
landed_cleanup() { # repo main-path spec-worktree branch host spec name witness
  local repo=$1 main_path=$2 wt=$3 branch=$4 host=$5 spec=$6 name=$7 witness=$8
  local root out rc state tickets tlist= tpath tref tisMain verdict handles handle why verdict_text why_ticket
  local checks=
  LANDED_REASON=
  LANDED_RESULT=
  LANDED_WOULD=0
  LANDED_REMOVED=0
  LANDED_FAILED=0
  LANDED_JUDGEMENT=0
  root=$(run_root_for "$name" "$spec")

  state=$(gh_issue_state "$repo" "$spec"); rc=$?
  if [ "$rc" -ne 0 ]; then
    LANDED_REASON=issue-state-unreadable
    landed_log_kept "$root" "$spec" issue-state-unreadable " rc=$rc stderr=$(err_line "$WORK/gh.err")"
    return 1
  fi
  if [ "$state" != closed ]; then
    LANDED_REASON=issue-open
    landed_log_kept "$root" "$spec" issue-open " state=$state"
    return 1
  fi
  checks="landed_cleanup=check spec=$spec step=issue_state state=closed rc=0"

  # Every Ticket worktree of the Spec must be clean and merged; any one that is
  # not keeps the whole Spec (nothing unlanded is ever removed). Rule 3 holds
  # here too (审查 r3 Standards 2): the repository's main worktree and the
  # worktree this sweep runs in are never removed, even when one happens to sit
  # on a Ticket branch (the main checkout checked out onto spec-<n>-t<m>, or the
  # sweep run by hand from inside a Ticket worktree) -- the whole Spec is kept.
  tickets=$(ticket_worktrees_list "$wt" "$spec"); rc=$?
  if [ "$rc" -ne 0 ]; then
    LANDED_REASON=ticket-list-failed
    landed_log_kept "$root" "$spec" ticket-list-failed " rc=$rc stderr=$(err_line "$WORK/tickets.err")"
    return 1
  fi
  while IFS=$'\t' read -r tpath tref tisMain; do
    [ -n "$tpath" ] || continue
    if [ "$tisMain" = 1 ]; then
      LANDED_REASON=ticket-worktree-main
      landed_log_kept "$root" "$spec" ticket-worktree-main " path=$tpath"
      return 1
    fi
    if [ -n "${HERE_REAL:-}" ] && [ "$tpath" = "$HERE_REAL" ]; then
      LANDED_REASON=ticket-worktree-here
      landed_log_kept "$root" "$spec" ticket-worktree-here " path=$tpath"
      return 1
    fi
    out=$("$GIT" -C "$tpath" status --porcelain 2>"$WORK/ticket-clean.err"); rc=$?
    if [ "$rc" -ne 0 ]; then
      LANDED_REASON=ticket-status-failed
      landed_log_kept "$root" "$spec" ticket-status-failed " path=$tpath rc=$rc stderr=$(err_line "$WORK/ticket-clean.err")"
      return 1
    fi
    if [ -n "$out" ]; then
      LANDED_REASON=ticket-dirty
      landed_log_kept "$root" "$spec" ticket-dirty " path=$tpath"
      return 1
    fi
    if ! branch_merged "$main_path" "$tref"; then
      LANDED_REASON=ticket-unmerged
      landed_log_kept "$root" "$spec" ticket-unmerged " path=$tpath"
      return 1
    fi
    checks="${checks}"$'\n'"landed_cleanup=check spec=$spec step=ticket path=$tpath clean=1 merged=1"
    tlist="${tlist}${tpath}"$'\n'
  done <<< "$tickets"

  # The Spec worktree itself: a failing git status is not the same as a dirty
  # tree, and both keep it (the failure is named with its rc and stderr).
  out=$("$GIT" -C "$wt" status --porcelain 2>"$WORK/spec-clean.err"); rc=$?
  if [ "$rc" -ne 0 ]; then
    LANDED_REASON=worktree-status-failed
    landed_log_kept "$root" "$spec" worktree-status-failed " rc=$rc stderr=$(err_line "$WORK/spec-clean.err")"
    return 1
  fi
  if [ -n "$out" ]; then
    LANDED_REASON=worktree-dirty
    landed_log_kept "$root" "$spec" worktree-dirty
    return 1
  fi
  if ! branch_merged "$main_path" "$branch"; then
    LANDED_REASON=branch-unmerged
    landed_log_kept "$root" "$spec" branch-unmerged
    return 1
  fi
  checks="${checks}"$'\n'"landed_cleanup=check spec=$spec step=worktree clean=1 rc=0"
  checks="${checks}"$'\n'"landed_cleanup=check spec=$spec step=branch merged=1"

  # No live agent, by the same witness the general rules use. A verdict that is
  # not none/exited keeps the Spec, and its reason says what the witness really
  # said: a live worker (agent-live), an uncovered host (uncovered, also a
  # judgement failure), or an Orca that cannot vouch for it (unverifiable).
  verdict=$(verdict_of "$witness" "$wt" "$host")
  case "$(verdict_kind "$verdict")" in
    pass) ;;
    live) LANDED_REASON=agent-live ;;
    uncovered) LANDED_REASON=uncovered; LANDED_JUDGEMENT=1 ;;
    *) LANDED_REASON=unverifiable ;;
  esac
  if [ -n "$LANDED_REASON" ]; then
    verdict_text=$(printf '%s' "$verdict" | tr '\t\n' '  ')
    landed_log_kept "$root" "$spec" "$LANDED_REASON" " verdict=$verdict_text"
    return 1
  fi
  checks="${checks}"$'\n'"landed_cleanup=check spec=$spec step=agents verdict=none"

  # No live agent in a Ticket worktree either: each passes the same witness the
  # Spec worktree just did (取舍 2 A: the exit is never looser than the general
  # rule), judged by its own host, never the Spec worktree's (发现 6). A verdict
  # that is not none/exited keeps the whole Spec, named for what the witness
  # said.
  while IFS= read -r tpath; do
    [ -n "$tpath" ] || continue
    verdict=$(verdict_of "$witness" "$tpath" "$(candidate_host "$tpath")")
    case "$(verdict_kind "$verdict")" in
      pass) ;;
      live) LANDED_REASON=ticket-agent-live ;;
      uncovered) LANDED_REASON=ticket-uncovered; LANDED_JUDGEMENT=1 ;;
      *) LANDED_REASON=ticket-unverifiable ;;
    esac
    if [ -n "$LANDED_REASON" ]; then
      verdict_text=$(printf '%s' "$verdict" | tr '\t\n' '  ')
      landed_log_kept "$root" "$spec" "$LANDED_REASON" " path=$tpath verdict=$verdict_text"
      return 1
    fi
  done <<< "$tlist"

  # The terminal list is read before anything is removed, through the round's
  # cached index (worker_verdict may already have read it): a live agent's
  # terminal (the shared isLiveAgentTerminal predicate -- connected, not
  # orphaned, carrying an agentIdentity) in the Spec worktree or in one of its
  # Ticket worktrees keeps the whole Spec, so an attended session is never
  # killed after its Run landed (规格 #281 US9/US10, 取舍 1 B). Every other
  # terminal is idle and is closed before the removal; an Orca that cannot
  # answer leaves everything untouched.
  terminal_index_once; rc=$?
  if [ "$rc" -ne 0 ]; then
    LANDED_REASON=terminal-list-failed
    landed_log_kept "$root" "$spec" terminal-list-failed " rc=$rc stderr=$(err_line "$WORK/terminal.err")"
    return 1
  fi
  if [ -n "$(terminals_of "$wt" live)" ]; then
    LANDED_REASON=agent-live
    landed_log_kept "$root" "$spec" agent-live " verdict=terminal live"
    return 1
  fi
  while IFS= read -r tpath; do
    [ -n "$tpath" ] || continue
    if [ -n "$(terminals_of "$tpath" live)" ]; then
      LANDED_REASON=ticket-agent-live
      landed_log_kept "$root" "$spec" ticket-agent-live " path=$tpath verdict=terminal live"
      return 1
    fi
  done <<< "$tlist"

  why="Landed cleanup：规格 issue #${spec} 已关闭、票工作区先删、工作区干净且已并入默认分支、无活跃 agent"
  if [ "$DRY" -eq 1 ]; then
    emit "$repo" would-remove "$wt" "$why"
    why_ticket="Landed cleanup：随规格工作区 ${wt} 一并删除的票工作区"
    while IFS= read -r tpath; do
      [ -n "$tpath" ] || continue
      emit "$repo" would-remove "$tpath" "$why_ticket"
      LANDED_WOULD=$((LANDED_WOULD + 1))
    done <<< "$tlist"
    LANDED_WOULD=$((LANDED_WOULD + 1))
    printf '%s\n' "$spec" >> "$WORK/landed.specs"
    LANDED_RESULT=would-remove
    return 0
  fi

  # The exit is confirmed: append the buffered check lines now, then remove.
  landed_log_many "$root" "$checks"
  handles=$(terminals_of "$wt" idle)
  # From here the Spec's Ticket worktrees start going; record the Spec so their
  # candidate rows (built before this removal) are skipped, whatever their order.
  printf '%s\n' "$spec" >> "$WORK/landed.specs"

  # 1. Ticket worktrees first. Each removal is one `removed` line too (取舍 3
  # A), so the sweep and the keeper log it like any other removal and the count
  # matches what --dry-run previews.
  while IFS= read -r tpath; do
    [ -n "$tpath" ] || continue
    if orca_worktree_rm "$tpath" >"$WORK/ticket-rm.out" 2>"$WORK/ticket-rm.err"; then
      landed_log "$root" "landed_cleanup=ticket_removed spec=$spec path=$tpath rc=0"
      emit "$repo" removed "$tpath" "Landed cleanup：随规格工作区 ${wt} 一并删除的票工作区"
      LANDED_REMOVED=$((LANDED_REMOVED + 1))
    else
      rc=$?
      landed_log "$root" "landed_cleanup=ticket_failed spec=$spec path=$tpath rc=$rc stderr=$(err_line "$WORK/ticket-rm.err")"
      emit "$repo" failed "$wt" "Landed cleanup：票工作区 ${tpath} 删除失败（rc=${rc}）：$(err_line "$WORK/ticket-rm.err")"
      LANDED_RESULT=failed
      LANDED_FAILED=1
      return 0
    fi
  done <<< "$tlist"

  # 2. Close the Spec worktree's idle terminals (no live agent in them).
  while IFS= read -r handle; do
    [ -n "$handle" ] || continue
    if orca_terminal_close "$handle" >"$WORK/terminal-close.out" 2>"$WORK/terminal-close.err"; then
      landed_log "$root" "landed_cleanup=terminal_closed spec=$spec handle=$handle rc=0"
    else
      rc=$?
      landed_log "$root" "landed_cleanup=terminal_failed spec=$spec handle=$handle rc=$rc stderr=$(err_line "$WORK/terminal-close.err")"
      emit "$repo" failed "$wt" "Landed cleanup：关闭空闲终端 ${handle} 失败（rc=${rc}）：$(err_line "$WORK/terminal-close.err")"
      LANDED_RESULT=failed
      LANDED_FAILED=1
      return 0
    fi
  done <<< "$handles"

  # 3. The Spec worktree itself, with its branch.
  if orca_worktree_rm "$wt" >"$WORK/rm.out" 2>"$WORK/rm.err"; then
    landed_log "$root" "landed_cleanup=removed spec=$spec rc=0"
    emit "$repo" removed "$wt" "$why"
    LANDED_RESULT=removed
    LANDED_REMOVED=1
  else
    rc=$?
    landed_log "$root" "landed_cleanup=rm_failed spec=$spec rc=$rc stderr=$(err_line "$WORK/rm.err")"
    emit "$repo" failed "$wt" "Landed cleanup：orca worktree rm 失败（rc=${rc}）：$(err_line "$WORK/rm.err")"
    LANDED_RESULT=failed
    LANDED_FAILED=1
  fi
  return 0
}

# Judge one candidate row. It reads the round globals sweep_repo sets (repo,
# path, orca_id, name, witness, unsure) and updates the round tallies (removed,
# would, keep, skip, failed, judgement), which are not locals of sweep_repo for
# that reason: the two passes below share them, and the counts are the round's,
# never a hidden stream into another function.
judge_candidate() { # path branch isMain orphan exists inOrca here host spec kind
  local cpath=$1 cbranch=$2 cisMain=$3 corphan=$4 cexists=$5 corca=$6 chere=$7 chost=$8 cspec=$9 ckind=${10}
  local spec=$cspec claim claim_line word verdict base reason keep_reason
  if [ "$cisMain" = 1 ]; then
    emit "$repo" keep "$cpath" '主工作区，绝不删'
    keep=$((keep + 1))
    return 0
  fi
  # A Spec branch spec-<n> or a Ticket branch spec-<n>-t<m>: both are the
  # Spec <n>'s. The identity is classified once, in the state model, for git
  # porcelain lines and Orca workspace rows alike.
  if [ -z "$cspec" ]; then
    emit "$repo" skip "$cpath" "不是规格分支 spec-<n> 或票分支 spec-<n>-t<m>，不属于本流水线，不处理"
    skip=$((skip + 1))
    return 0
  fi
  # A Ticket row whose Spec this round took through Landed cleanup is skipped:
  # its worktree (and branch) went with the Spec, and the row was built before
  # that removal. Its number is recorded as the cleanup commits, so this holds
  # whatever order git listed the rows in (the Spec rows run first).
  if [ "$ckind" = ticket ] && spec_landed "$cspec"; then
    return 0
  fi
  if [ "$chere" = 1 ]; then
    emit "$repo" keep "$cpath" '清扫命令所在的工作区，不删'
    keep=$((keep + 1))
    return 0
  fi
  if [ "$witness" = none ]; then
    emit "$repo" keep "$cpath" "$unsure"
    keep=$((keep + 1))
    return 0
  fi
  claim=$(cd "$path" && "$CLAIM" status "$spec" 2>"$WORK/claim.err" </dev/null) || claim=
  claim_line=$(printf '%s\n' "$claim" | sed -n '1p')
  word=$(printf '%s' "$claim_line" | ISS_LIB_STATE="$SCRIPT_DIR_NATIVE/lib-state.js" node -e '
    const {claimStatus} = require(process.env.ISS_LIB_STATE);
    process.stdout.write(claimStatus(require("fs").readFileSync(0, "utf8")).state);
  ' 2>/dev/null)
  case "${word:-}" in
    free) ;;
    active)
      emit "$repo" keep "$cpath" "有认领（claim.sh status #${spec}：active），不删"
      keep=$((keep + 1))
      return 0
      ;;
    interrupted)
      # An interrupted claim no longer blocks a pure Spec worktree that has
      # landed (规格 #281 票 #282). A parked Spec keeps as any other (its issue
      # is open: the exit is never asked, no gh call and no close-self.log line).
      if parked "$name" "$spec"; then
        emit "$repo" keep "$cpath" "停车规格（run.json phase=parked），工作区留给 Recovery，不删"
        keep=$((keep + 1))
        return 0
      fi
      if [ "$ckind" = spec ] && [ "$cexists" = 1 ]; then
        landed_cleanup "$repo" "$path" "$cpath" "$cbranch" "$chost" "$spec" "$name" "$witness"
        case $? in
          0)
            would=$((would + LANDED_WOULD))
            removed=$((removed + LANDED_REMOVED))
            failed=$((failed + LANDED_FAILED))
            [ "${LANDED_JUDGEMENT:-0}" -eq 0 ] || judgement=1
            ;;
          *)
            emit "$repo" keep "$cpath" "Landed cleanup 未放行（${LANDED_REASON:-见 close-self.log}）；有认领（claim.sh status #${spec}：interrupted），不删"
            keep=$((keep + 1))
            [ "${LANDED_JUDGEMENT:-0}" -eq 0 ] || judgement=1
            ;;
        esac
        return 0
      fi
      emit "$repo" keep "$cpath" "有认领（claim.sh status #${spec}：interrupted），不删"
      keep=$((keep + 1))
      return 0
      ;;
    *)
      emit "$repo" keep "$cpath" "认领状态读不到（claim.sh status #${spec} 退出非 0 或无输出：$(head -n 1 "$WORK/claim.err" 2>/dev/null)），不删"
      keep=$((keep + 1))
      judgement=1
      return 0
      ;;
  esac
  if parked "$name" "$spec"; then
    emit "$repo" keep "$cpath" "停车规格（run.json phase=parked），工作区留给 Recovery，不删"
    keep=$((keep + 1))
    return 0
  fi
  verdict=$(verdict_of "$witness" "$cpath" "$chost")
  # A verdict that keeps the worktree carries its reason whole; an empty
  # keep_reason lets the candidate on to the remaining conditions.
  keep_reason=
  case "$(verdict_kind "$verdict")" in
    pass) ;;
    live)
      case "$verdict" in
        ps-live$'\t'*) keep_reason="有活跃 worker（orca worktree ps）：${verdict#ps-live$'\t'}，不删" ;;
        *) keep_reason="有活跃 worker（dispatch ${verdict#live$'\t'}），不删" ;;
      esac
      ;;
    uncovered) keep_reason=${verdict#uncovered$'\t'}; judgement=1 ;;
    *) keep_reason="无法确认 worker 状态（${verdict#unverifiable$'\t'}），不删" ;;
  esac
  if [ -n "$keep_reason" ]; then
    emit "$repo" keep "$cpath" "$keep_reason"
    keep=$((keep + 1))
    return 0
  fi
  if [ "$cexists" = 1 ] && ! worktree_clean "$cpath"; then
    emit "$repo" keep "$cpath" '有未提交或未跟踪的更改，不删'
    keep=$((keep + 1))
    return 0
  fi
  if ! base=$(origin_main_ref "$path") || ! branch_merged "$path" "$cbranch"; then
    emit "$repo" keep "$cpath" "分支 ${cbranch#refs/heads/} 未并入 ${base:-origin 的默认分支}，不删"
    keep=$((keep + 1))
    return 0
  fi
  reason="遗弃工作区：无 worker、无认领、未停车、干净且已并入 $base"
  [ "$corphan" = 1 ] && reason="${reason}；Orca 列表里 parentWorktreeId 为空的孤儿"
  [ "$cexists" = 0 ] && reason="${reason}；目录已不存在（Orca 登记残留）"
  if [ "$DRY" -eq 1 ]; then
    emit "$repo" would-remove "$cpath" "$reason"
    would=$((would + 1))
    return 0
  fi
  if orca_worktree_rm "$cpath" > "$WORK/rm.out" 2> "$WORK/rm.err"; then
    emit "$repo" removed "$cpath" "$reason"
    removed=$((removed + 1))
  else
    emit "$repo" failed "$cpath" "orca worktree rm 失败：$(head -n 1 "$WORK/rm.err" 2>/dev/null)"
    failed=$((failed + 1))
  fi
  return 0
}

sweep_repo() { # repo path orca repo id
  # The round the row judge reads and updates; set here, shared with
  # judge_candidate by design (see its comment).
  repo=$1 path=$2 orca_id=$3 name=${1#*/}
  removed=0 would=0 keep=0 skip=0 failed=0 judgement=0
  local cpath cbranch cisMain corphan cexists corca chere chost cspec ckind
  local claim claim_line word verdict base witness why ps_note unsure keep_reason
  "$GIT" -C "$path" worktree list --porcelain > "$WORK/worktrees.txt" 2>/dev/null || : > "$WORK/worktrees.txt"
  orca_worktree_list > "$WORK/orca-worktrees.json" 2>/dev/null || : > "$WORK/orca-worktrees.json"
  local walk=0
  walk_workers || walk=$?
  # Which witness speaks for the workers of this repository: worker-list (it
  # covers every Run), worktree ps (worker-list speaks only for the calling
  # terminal's Run, and ps is bound to no Run: GitHub #100), or none -- nothing
  # Orca said can be trusted, every candidate is kept with UNSURE for its
  # reason and the round exits 1. The three worker-list failures never reach
  # ps; when ps does not answer either, the unsure verdict stands and the
  # round says so, like for a list Orca cannot answer.
  witness=list unsure=
  if [ "$walk" -ne 0 ] || [ "$SCOPE" != all ]; then
    case "$walk" in
      1) why="worker-list 失败：$(head -n 1 "$WORK/worker-list.err" 2>/dev/null)" ;;
      2) why='worker-list 的输出无法解析' ;;
      3) why="worker-list 超过 $PAGES 页" ;;
      *) why="worker-list 只覆盖本终端绑定的 Run（scope.source=${SCOPE}）" ;;
    esac
    witness=none
    unsure="无法确认 worker 状态（${why}），不删"
    if [ "$walk" -eq 0 ]; then
      # ps prints the covered hosts when it answers, else why it does not.
      ps_note=$(ps_index)
      case $? in
        0) PS_HOSTS=$ps_note; witness=ps; unsure= ;;
        4) unsure="${ps_note}（${why}）" ;;
        *) unsure="无法确认 worker 状态（${why}；${ps_note:-orca worktree ps 读不了}），不删" ;;
      esac
    fi
  fi
  [ "$witness" != none ] || judgement=1
  # A round's candidates, built before any removal this round makes. Pure Spec
  # rows are judged first: a qualifying Landed cleanup records the Spec number
  # (WORK/landed.specs) before its Ticket rows are reached, so those rows are
  # skipped rather than reported again, whatever order git listed them in.
  # The rows come out of node in the native spelling its fs (lib-fs realPath)
  # uses; every consumer from here on is this shell, whose spelling is the MSYS
  # one, so the boundary converts once here (ADR 0005, 票 #291). Off Windows the
  # conversion is the path unchanged.
  : > "$WORK/candidates.tsv"
  while IFS=$'\x1f' read -r cpath rest; do
    printf '%s\x1f%s\n' "$(platform_msys_path "$cpath")" "$rest" >> "$WORK/candidates.tsv"
  done < <(candidates "$orca_id")
  : > "$WORK/landed.specs"
  while IFS=$'\x1f' read -r cpath cbranch cisMain corphan cexists corca chere chost cspec ckind; do
    [ "$ckind" = spec ] || continue
    judge_candidate "$cpath" "$cbranch" "$cisMain" "$corphan" "$cexists" "$corca" "$chere" "$chost" "$cspec" "$ckind"
  done < "$WORK/candidates.tsv"
  while IFS=$'\x1f' read -r cpath cbranch cisMain corphan cexists corca chere chost cspec ckind; do
    [ "$ckind" != spec ] || continue
    judge_candidate "$cpath" "$cbranch" "$cisMain" "$corphan" "$cexists" "$corca" "$chere" "$chost" "$cspec" "$ckind"
  done < "$WORK/candidates.tsv"
  printf '%s\tsummary\t-\tremoved=%d would-remove=%d keep=%d skip=%d failed=%d\n' \
    "$repo" "$removed" "$would" "$keep" "$skip" "$failed"
  [ "$failed" -eq 0 ] && [ "$judgement" -eq 0 ]
}

# --- main ---------------------------------------------------------------------

: > "$WORK/orca-repos.json"
orca_repo_list > "$WORK/orca-repos.json" 2>/dev/null || : > "$WORK/orca-repos.json"

STATUS=0
ROWS=$(list_repos)
if [ -z "$ROWS" ] && [ -n "$ONLY_REPO" ]; then
  emit "$ONLY_REPO" skip - '未登记的仓库（Launch state 里没有它），不处理'
  printf '%s\tsummary\t-\tremoved=0 would-remove=0 keep=0 skip=0 failed=0\n' "$ONLY_REPO"
fi
while IFS=$'\x1f' read -r repo auto_land; do
  [ -n "$repo" ] || continue
  if [ "$auto_land" = 0 ]; then
    emit "$repo" skip - 'auto_land=false，不处理'
    continue
  fi
  found=$(repo_path "$repo")
  path=${found%%$'\t'*}
  orca_id=${found#*$'\t'}
  if [ -z "$path" ] || [ ! -d "$path" ]; then
    orca_id=
    path=
    for candidate in "$HOME/orca/${repo#*/}" "$HOME/orca/workspaces/${repo#*/}"; do
      [ -d "$candidate" ] || continue
      [ "$(origin_slug "$candidate")" = "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" ] || continue
      path=$candidate
      break
    done
  fi
  if [ -z "$path" ] || [ ! -d "$path" ]; then
    emit "$repo" skip - '找不到本地 checkout，不处理'
    continue
  fi
  path=$(cd -P "$path" && pwd) || continue
  sweep_repo "$repo" "$path" "$orca_id" || STATUS=1
done <<< "$ROWS"

exit "$STATUS"
