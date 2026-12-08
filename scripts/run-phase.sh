#!/usr/bin/env bash
# Write run.json (phase, wave, ticket counts, updated) into a Spec Run root.
# Display-only for the Progress board: Recovery never reads it. A failed write only warns.

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1

# shellcheck source=lib-platform.sh
. "$SCRIPT_DIR/lib-platform.sh"

usage() {
  cat <<'USAGE'
Usage: run-phase.sh <phase> (--run-dir DIR | --repo NAME --spec N) [--wave W] [--merged A] [--in-progress B] [--todo C]

phase: split | implement | integrate | review | land | waiting | parked | done
Spec Run root: DIR as given, or with --repo/--spec the newest
  ${ISS_STATE_DIR:-~/.cache/implement-spec-split}/runs/<repo>-<n>-<YYYYmmdd>-<HHMM>
  whose date is eight digits (created, stamped now, if none exists).
Rewrites run.json atomically each call; omitted fields are written as null.
A write failure prints a warning and exits 0; an invalid phase or usage error exits 2.
USAGE
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac
phase=${1:-}; shift 2>/dev/null
case "$phase" in
  split|implement|integrate|review|land|waiting|parked|done) ;;
  *) echo "run-phase: invalid phase '$phase'" >&2; usage >&2; exit 2 ;;
esac

dir= repo= spec= wave= merged= inprog= todo=
while [ $# -gt 0 ]; do
  case $1 in
    --run-dir) dir=${2:-}; shift 2 ;;
    --repo) repo=${2:-}; shift 2 ;;
    --spec) spec=${2:-}; shift 2 ;;
    --wave) wave=${2:-}; shift 2 ;;
    --merged) merged=${2:-}; shift 2 ;;
    --in-progress) inprog=${2:-}; shift 2 ;;
    --todo) todo=${2:-}; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "run-phase: unknown option '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

num() { case $1 in ''|*[!0-9]*) [ -z "$1" ] && echo null || { echo "run-phase: not a number: $1" >&2; usage >&2; exit 2; } ;; *) echo "$1" ;; esac; }
wave_j=$(num "$wave") || exit 2
merged_j=$(num "$merged") || exit 2
inprog_j=$(num "$inprog") || exit 2
todo_j=$(num "$todo") || exit 2

if [ -z "$dir" ]; then
  if [ -z "$repo" ] || [ -z "$spec" ]; then
    echo "run-phase: need --run-dir, or --repo and --spec" >&2; usage >&2; exit 2
  fi
  base=${ISS_STATE_DIR:-$HOME/.cache/implement-spec-split}/runs
  dir=
  # The Run root's name rule and newest selection are lib-state.js's (票 #246);
  # this only lists the directory and reads the answer.
  # A path reaches node through the platform library: MSYS does not translate
  # environment values, so a raw `/…` would be read from the wrong drive (Rule 3).
  newest=$(RUNS_DIR_ACT=$(platform_native_path "$base") REPO_ACT=$repo SPEC_ACT=$spec \
      ISS_LIB_STATE="$(platform_native_path "$SCRIPT_DIR/lib-state.js")" node -e '
    const fs = require("fs");
    const {newestRunRoot} = require(process.env.ISS_LIB_STATE);
    let names = [];
    try {
      names = fs.readdirSync(process.env.RUNS_DIR_ACT, {withFileTypes: true})
        .filter((entry) => entry.isDirectory()).map((entry) => entry.name);
    } catch (_) {}
    const newest = newestRunRoot(names, process.env.REPO_ACT, process.env.SPEC_ACT);
    if (newest) process.stdout.write(newest);
  ')
  if [ -n "$newest" ]; then
    dir=$base/$newest
  else
    stamp=$(date +%Y%m%d-%H%M)
    name=$(REPO_ACT=$repo SPEC_ACT=$spec STAMP_ACT=$stamp \
        ISS_LIB_STATE="$(platform_native_path "$SCRIPT_DIR/lib-state.js")" node -e '
      const {runRootName} = require(process.env.ISS_LIB_STATE);
      process.stdout.write(runRootName(process.env.REPO_ACT, process.env.SPEC_ACT, process.env.STAMP_ACT));
    ')
    if [ -z "$name" ]; then
      echo "run-phase: warning: cannot name a Spec Run root (node not on PATH, or lib-state.js failed to load); run.json not written" >&2; exit 0
    fi
    dir=$base/$name
    mkdir -p "$dir" 2>/dev/null || { echo "run-phase: warning: cannot create $dir; run.json not written" >&2; exit 0; }
  fi
fi

if [ ! -d "$dir" ] || [ ! -w "$dir" ]; then
  echo "run-phase: warning: $dir is missing or not writable; run.json not written" >&2
  exit 0
fi

tmp=$dir/.run.json.$$
if printf '{"phase":"%s","wave":%s,"tickets":{"merged":%s,"in_progress":%s,"todo":%s},"updated":"%s"}\n' \
     "$phase" "$wave_j" "$merged_j" "$inprog_j" "$todo_j" "$(date +%Y-%m-%dT%H:%M:%S%z)" > "$tmp" 2>/dev/null \
   && mv -f "$tmp" "$dir/run.json" 2>/dev/null; then
  exit 0
fi
rm -f "$tmp" 2>/dev/null
echo "run-phase: warning: could not write $dir/run.json" >&2
exit 0
