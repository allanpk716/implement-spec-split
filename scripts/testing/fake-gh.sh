#!/usr/bin/env bash
# A fake `gh` shared by the shell tests, following the fake-codex.sh precedent:
# a file under scripts/testing/ that each test installs into its own bin/ as
# `gh` (the script under test calls the bare name `gh` through PATH).
#
# One file, no per-test branches. It serves two fixture protocols, dispatched
# by which environment variable is set:
#
#   FIXTURE_DIR  the three graph tests (test-pipeline-status.sh,
#                test-frontier.sh and test-landing-check.sh, moved here by
#                #123). It holds issues.json, sub-<n>.json and blocker-<n>.json
#                and honours the FAKE_GH_FAIL* knobs: FAKE_GH_FAIL (issue list
#                fails), FAKE_GH_FAIL_BLOCKERS (every blocked_by query fails),
#                FAKE_GH_FAIL_BLOCKERS_AT=<k> (blocked_by queries from the k-th
#                on fail), FAKE_GH_FAIL_BLOCKERS_OF=<n> with
#                FAKE_GH_FAIL_BLOCKERS_NTH=<k> (the k-th blocked_by query of
#                issue n fails). Every blocked_by query, answered or failed,
#                appends its issue number to FIXTURE_DIR/blocker-calls, one per
#                line in call order. An unsupported invocation exits 2.
#
#   CR_GH_DATA   the release and completion-report tests, the union of their
#                two old inlined heredocs (its fixtures and jq handling are
#                below). The one thing that differed by test was the repo name:
#                it comes from CR_GH_REPO (default example/repo), never from a
#                test-name branch. An unsupported invocation exits 70.
#
# Dispatch is by the environment variable, not by argv, so the overlapping
# `api issues?...` paths stay unambiguous. Each protocol keeps its own exit
# code at its branch point. Nothing touches the network.
set -u

# FIXTURE_DIR protocol: answers the issue list, sub-issues and blocked_by
# queries the graph reading layer makes, from the FIXTURE_DIR fixtures.
if [ -n "${FIXTURE_DIR:-}" ]; then
  case "$*" in
    *'issues?state=all&per_page=100'*)
      if [ "${FAKE_GH_FAIL:-0}" = 1 ]; then
        printf '%s\n' 'fake gh: simulated failure' >&2
        exit 1
      fi
      cat "$FIXTURE_DIR/issues.json"
      exit $?
      ;;
    */issues/*/sub_issues)
      number=$(printf '%s\n' "$*" | sed -n 's#.*/issues/\([0-9][0-9]*\)/sub_issues.*#\1#p')
      cat "$FIXTURE_DIR/sub-$number.json"
      exit $?
      ;;
    */issues/*/dependencies/blocked_by)
      number=$(printf '%s\n' "$*" | sed -n 's#.*/issues/\([0-9][0-9]*\)/dependencies/blocked_by.*#\1#p')
      printf '%s\n' "$number" >> "$FIXTURE_DIR/blocker-calls"
      if [ "${FAKE_GH_FAIL_BLOCKERS:-0}" = 1 ]; then
        printf '%s\n' 'fake gh: blocked_by unavailable' >&2
        exit 1
      fi
      calls=$(wc -l < "$FIXTURE_DIR/blocker-calls" | tr -d ' ')
      if [ "${FAKE_GH_FAIL_BLOCKERS_AT:-0}" -gt 0 ] && [ "$calls" -ge "${FAKE_GH_FAIL_BLOCKERS_AT}" ]; then
        printf 'fake gh: blocked_by unavailable on call %s\n' "$calls" >&2
        exit 1
      fi
      nth=$(grep -cx "$number" "$FIXTURE_DIR/blocker-calls" | tr -d ' ')
      if [ "$number" = "${FAKE_GH_FAIL_BLOCKERS_OF:-}" ] && [ "$nth" = "${FAKE_GH_FAIL_BLOCKERS_NTH:-}" ]; then
        printf 'fake gh: blocked_by unavailable for #%s on its query %s\n' "$number" "$nth" >&2
        exit 1
      fi
      cat "$FIXTURE_DIR/blocker-$number.json"
      exit $?
      ;;
  esac
  printf 'fake gh: unexpected arguments: %s\n' "$*" >&2
  exit 2
fi

: "${CR_GH_DATA:?CR_GH_DATA is required}"
GH_REPO=${CR_GH_REPO:-example/repo}

# ---- CI clearance (票 #196) --------------------------------------------------
# release.sh asks `gh run list` for the latest push run of test.yml on a commit
# and `gh run view` for that run's jobs. The test proves the judgement by the
# argv it sees and the fixtures here:
#   FAKE_GH_CALL_LOG                appended with each call's full argv, one
#                                   call per line (`run list --workflow …`,
#                                   `run view <id> …`).
#   FAKE_GH_RUN_LIST_FAIL=1         `gh run list` exits 1 (a gh error).
#   FAKE_GH_RUN_MISSING=1           `gh run list` exits 0 with nothing (no run).
#   FAKE_GH_RUN_ID/URL/STATUS/...   the run the list reports.
#   FAKE_GH_RUN_VIEW_FAIL=1         `gh run view` exits 1 (a gh error).
#   FAKE_GH_AFTER_RUN_LIST          a script run after a successful `run list`
#                                   answer (a test uses it to move the remote
#                                   between the clearance and the tag section's
#                                   fetch, 票 #193 审查 Spec (d)4).
#   FAKE_GH_CI_DIR                  holds jobs-N (name<TAB>status<TAB>conclusion),
#                                   optional status-N (the run status on the N-th
#                                   view), and a `calls` counter: the N-th `run
#                                   view` reads status-N / jobs-N (each falling
#                                   back to status / jobs, then to a completed run
#                                   with both required jobs as success). That is
#                                   how a queued/in_progress run is made to turn
#                                   green, and how a run that completes while a
#                                   required job stays missing is made visible.
# The answer ignores the argv beyond the subcommand and the --jq program —
# whatever release.sh asks, the fixture's TSV comes back — but the call log
# records the whole argv, so a test can prove what release.sh asked for.
if [ "${1:-}" = run ] && [ "${2:-}" = list ]; then
  [ -n "${FAKE_GH_CALL_LOG:-}" ] && printf '%s\n' "$*" >> "$FAKE_GH_CALL_LOG"
  if [ "${FAKE_GH_RUN_LIST_FAIL:-0}" = 1 ]; then
    printf 'fake gh: run list failed\n' >&2
    exit 1
  fi
  if [ "${FAKE_GH_RUN_MISSING:-0}" = 1 ]; then
    exit 0
  fi
  # The same three fields release.sh asks the real `gh run list` for: the
  # conclusion is not fetched at all (票 #193 审查 Standards 5).
  printf '%s\t%s\t%s\n' \
    "${FAKE_GH_RUN_ID:-4242}" "${FAKE_GH_RUN_STATUS:-completed}" \
    "${FAKE_GH_RUN_URL:-https://ci.example/runs/4242}"
  # A test can move the remote after the clearance is given but before the tag
  # section fetches again; ignoring the hook's exit code keeps this a test seam,
  # not a release decision (票 #193 审查 Spec (d)4).
  if [ -n "${FAKE_GH_AFTER_RUN_LIST:-}" ]; then
    bash "$FAKE_GH_AFTER_RUN_LIST" || true
  fi
  exit 0
fi
if [ "${1:-}" = run ] && [ "${2:-}" = view ]; then
  [ -n "${FAKE_GH_CALL_LOG:-}" ] && printf '%s\n' "$*" >> "$FAKE_GH_CALL_LOG"
  if [ "${FAKE_GH_RUN_VIEW_FAIL:-0}" = 1 ]; then
    printf 'fake gh: run view failed\n' >&2
    exit 1
  fi
  if [ -n "${FAKE_GH_CI_DIR:-}" ]; then
    calls=0
    [ -f "$FAKE_GH_CI_DIR/calls" ] && calls=$(cat "$FAKE_GH_CI_DIR/calls")
    calls=$((calls + 1))
    printf '%s' "$calls" > "$FAKE_GH_CI_DIR/calls"
    # The N-th view reads status-N / jobs-N, and a view past the last fixture
    # repeats the last one (a run that stays in progress answers the same every
    # poll).
    jobs_round=$calls
    while [ "$jobs_round" -ge 1 ] && [ ! -f "$FAKE_GH_CI_DIR/jobs-$jobs_round" ]; do
      jobs_round=$((jobs_round - 1))
    done
    # release.sh reads the run status and the jobs from the same view (票 #193
    # 審查 Standards 1): the first line is the status, the rest are the jobs.
    status_file=$FAKE_GH_CI_DIR/status-$jobs_round
    [ -f "$status_file" ] || status_file=$FAKE_GH_CI_DIR/status
    if [ -f "$status_file" ]; then
      cat "$status_file"
    else
      printf '%s\n' "${FAKE_GH_RUN_STATUS:-completed}"
    fi
    jobs_file=$FAKE_GH_CI_DIR/jobs-$jobs_round
    [ -f "$jobs_file" ] || jobs_file=$FAKE_GH_CI_DIR/jobs
    if [ -f "$jobs_file" ]; then
      cat "$jobs_file"
      exit 0
    fi
    printf 'self-tests (ubuntu-latest)\tcompleted\tsuccess\n'
    printf 'self-tests (macos-latest)\tcompleted\tsuccess\n'
    exit 0
  fi
  printf '%s\n' "${FAKE_GH_RUN_STATUS:-completed}"
  printf 'self-tests (ubuntu-latest)\tcompleted\tsuccess\n'
  printf 'self-tests (macos-latest)\tcompleted\tsuccess\n'
  exit 0
fi

issue_file() { printf '%s/issue-%s.env' "$CR_GH_DATA" "$1"; }
issue_var() {
  local file value
  file=$(issue_file "$1")
  value=$(grep -m1 "^$2=" "$file" 2>/dev/null | cut -d= -f2-)
  printf '%s' "${value:-$3}"
}
issue_failed() { [ "$(issue_var "$1" FAIL 0)" = 1 ]; }
list_csv() { printf '%s' "$1" | tr ',' ' '; }
json_str() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  s=${s//$'\n'/\\n}
  printf '"%s"' "$s"
}
# One GitHub issue object as pipeline-status.sh reads it from the issues list.
issue_json() {
  local n=$1 state title body labels closed_at subs sub total=0 completed=0
  local labels_json='[' first=true closed_json=null
  if [ ! -f "$(issue_file "$n")" ]; then
    printf '{"number":%s,"state":"open","title":"","labels":[],"body":""}' "$n"
    return 0
  fi
  state=$(issue_var "$n" STATE open)
  title=$(issue_var "$n" TITLE '')
  body=$(issue_var "$n" BODY '')
  body=${body//\\n/$'\n'}
  closed_at=$(issue_var "$n" CLOSED_AT '')
  subs=$(issue_var "$n" SUBS '')
  for sub in $(list_csv "$subs"); do
    [ -n "$sub" ] || continue
    total=$((total + 1))
    [ "$(issue_var "$sub" STATE open)" = closed ] && completed=$((completed + 1))
  done
  for label in $(list_csv "$(issue_var "$n" LABELS '')"); do
    [ -n "$label" ] || continue
    if [ "$first" = true ]; then first=false; else labels_json="$labels_json,"; fi
    labels_json="$labels_json{\"name\":\"$label\"}"
  done
  labels_json="$labels_json]"
  [ -n "$closed_at" ] && closed_json=$(json_str "$closed_at")
  printf '{"number":%s,"title":%s,"state":"%s","body":%s,"labels":%s,"sub_issues_summary":{"total":%s,"completed":%s,"percent_completed":0},"issue_dependencies_summary":{"blocked_by":0,"total_blocked_by":0,"blocking":0,"total_blocking":0},"assignees":[],"updated_at":"2026-11-25T12:00:00Z","closed_at":%s}' \
    "$n" "$(json_str "$title")" "$state" "$(json_str "$body")" "$labels_json" \
    "$total" "$completed" "$closed_json"
}
json_array() { # numbers... → JSON array of those issues
  local out='[' first=true n
  for n in "$@"; do
    [ -n "$n" ] || continue
    if [ "$first" = true ]; then first=false; else out="$out,"; fi
    out="$out$(issue_json "$n")"
  done
  printf '%s]\n' "$out"
}
if [ "${1:-}" = repo ] && [ "${2:-}" = view ]; then
  if [ "${CR_GH_GRAPH_FAIL:-0}" = 1 ]; then
    printf 'fake gh: simulated graph failure\n' >&2
    exit 1
  fi
  printf '%s\n' "$GH_REPO"
  exit 0
fi
if [ "${1:-}" = api ]; then
  path= jq_prog= number=
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --paginate) shift ;;
      --jq) jq_prog=$2; shift 2 ;;
      -*) shift ;;
      *) [ -z "$path" ] && path=$1; shift ;;
    esac
  done
  number=$(printf '%s' "$path" | sed -n 's#.*/issues/\([0-9][0-9]*\).*#\1#p')
  case "$path" in
    *'issues?state=all'*)
      # The issue list pipeline-status.sh --graph starts from.
      if [ "${CR_GH_GRAPH_FAIL:-0}" = 1 ]; then
        printf 'fake gh: simulated graph failure\n' >&2
        exit 1
      fi
      out='['
      first=true
      for file in "$CR_GH_DATA"/issue-*.env; do
        [ -f "$file" ] || continue
        n=${file##*/issue-}
        n=${n%.env}
        if [ "$first" = true ]; then first=false; else out="$out,"; fi
        out="$out$(issue_json "$n")"
      done
      printf '%s]\n' "$out"
      exit 0
      ;;
    */sub_issues)
      if issue_failed "$number" || [ ! -f "$(issue_file "$number")" ]; then
        printf 'fake gh: issue %s failed\n' "$number" >&2
        exit 1
      fi
      subs=$(issue_var "$number" SUBS '')
      if [ -n "$jq_prog" ]; then
        for sub in $(list_csv "$subs"); do printf '%s\n' "$sub"; done
        exit 0
      fi
      json_array $(list_csv "$subs")
      exit 0
      ;;
    */dependencies/blocked_by)
      if issue_failed "$number" || [ ! -f "$(issue_file "$number")" ]; then
        printf 'fake gh: issue %s failed\n' "$number" >&2
        exit 1
      fi
      blocked=$(issue_var "$number" BLOCKED_BY '')
      if [ -n "$jq_prog" ]; then
        for blocker in $(list_csv "$blocked"); do
          [ "$(issue_var "$blocker" STATE open)" = open ] && printf '%s\n' "$blocker"
        done
        exit 0
      fi
      json_array $(list_csv "$blocked")
      exit 0
      ;;
  esac
  if issue_failed "$number" || [ ! -f "$(issue_file "$number")" ]; then
    printf 'fake gh: issue %s failed\n' "$number" >&2
    exit 1
  fi
  state=$(issue_var "$number" STATE open)
  title=$(issue_var "$number" TITLE '')
  closed_at=$(issue_var "$number" CLOSED_AT '')
  assignees=$(issue_var "$number" ASSIGNEES 0)
  completed=0
  total=0
  subs=$(issue_var "$number" SUBS '')
  IFS=',' read -ra sub_array <<<"$subs"
  for sub in ${sub_array[@]+"${sub_array[@]}"}; do
    total=$((total + 1))
    sub_state=$(issue_var "$sub" STATE open)
    [ "$sub_state" = closed ] && completed=$((completed + 1))
  done
  case "$jq_prog" in
    .title)
      printf '%s\n' "$title"
      ;;
    *closed_at*)
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$state" "$title" "$completed" "$total" "$closed_at" "$assignees"
      ;;
    *)
      printf '%s\t%s\t%s\t%s\n' "$state" "$title" "$completed" "$total"
      ;;
  esac
  exit 0
fi
if [ "${1:-}" = issue ] && [ "${2:-}" = list ]; then
  labels_mode=false
  ready_mode=false
  body_mode=false
  for arg in "$@"; do
    [ "$arg" = number,title,labels ] && labels_mode=true
    [ "$arg" = ready-for-agent ] && ready_mode=true
    [ "$arg" = number,title,body ] && body_mode=true
  done
  for file in "$CR_GH_DATA"/issue-*.env; do
    [ -f "$file" ] || continue
    n=${file##*/issue-}
    n=${n%.env}
    state=$(issue_var "$n" STATE open)
    [ "$state" = open ] || continue
    title=$(issue_var "$n" TITLE '')
    if [ "$labels_mode" = true ]; then
      # The real --jq sorts the label names; so does the fixture.
      labels=$(issue_var "$n" LABELS '')
      [ -n "$labels" ] && labels=$(printf '%s' "$labels" | tr ',' '\n' | sort | tr '\n' ',' | sed 's/,$//')
      printf '%s\t%s\t%s\n' "$n" "$title" "$labels"
    elif [ "$ready_mode" = true ]; then
      labels=$(issue_var "$n" LABELS '')
      case ",$labels," in
        *,ready-for-agent,*) printf '%s\t%s\n' "$n" "$title" ;;
      esac
    elif [ "$body_mode" = true ]; then
      timing=$(issue_var "$n" TIMING '')
      printf '%s\t%s\t%s\n' "$n" "$title" "$timing"
    else
      printf '%s\t%s\n' "$n" "$title"
    fi
  done | sort -n
  exit 0
fi
printf 'fake gh: unsupported invocation: %s\n' "$*" >&2
exit 70
