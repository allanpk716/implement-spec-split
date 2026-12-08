#!/usr/bin/env bash
# Deterministic tests for scripts/frontier.sh. They run the real
# pipeline-status.sh against a fake gh, so the Spec-to-Ticket resolution, the
# blocked_by queries, the tickets that are never in the frontier (blocked,
# `ready-for-human`, shelved, the loose source ticket of 票 #83, and the Pending
# ticket of 票 #86 — without `ready-for-agent`, or held by a triage label beside
# it) and the two ways the script fails closed (票 #86: exit 1 for a query that
# failed, exit 3 for a Spec the graph does not hold) are covered end to end
# without network access.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/frontier.sh
# The fixture generator runs under node, a non-MSYS program, so it is handed
# the fixture directories in native form (Rule 3, lib-platform.sh); off Windows
# that is the path unchanged.
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/frontier-test.XXXXXX")
FIXTURE=$WORK/fixture
BIN=$WORK/bin
mkdir -p "$FIXTURE" "$BIN" || exit 1

PASSED=0
FAILED=0
RUN_EXIT=

record() {
  status=$1
  name=$2
  detail=${3:-}
  if [ "$status" = PASS ]; then
    printf 'PASS %s\n' "$name"
    PASSED=$((PASSED + 1))
  else
    printf 'FAIL %s%s\n' "$name" "${detail:+: $detail}"
    FAILED=$((FAILED + 1))
  fi
}

expect_exit() {
  expected=$1
  name=$2
  if [ "$RUN_EXIT" -eq "$expected" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "exit=$RUN_EXIT, expected=$expected"
  fi
}

expect_has() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file"; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$text]; $(tail -n 5 "$file" 2>/dev/null)"
  fi
}

expect_without() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file"; then
    record FAIL "$name" "unexpected [$text]"
  else
    record PASS "$name"
  fi
}

expect_output() { # expected-file actual-file name — byte for byte
  if cmp -s "$1" "$2"; then
    record PASS "$3"
  else
    record FAIL "$3" "$(diff "$1" "$2")"
  fi
}

SPEC_ARG=10

run_frontier() {
  output=$1
  shift
  env FIXTURE_DIR="$FIXTURE" PATH="$BIN:$PATH" "$@" \
    bash "$SCRIPT" --repo test/repo --spec "$SPEC_ARG" > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

FIXTURE=$(platform_native_path "$FIXTURE") WORK=$(platform_native_path "$WORK") node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.FIXTURE;
const work = process.env.WORK;

function sub(total, completed = total) {
  return {total, completed, percent_completed: total ? Math.round(100 * completed / total) : 0};
}

function issue(number, title, state, labels, body = '', children = sub(0)) {
  return {
    number,
    title,
    state,
    labels: labels.map((name) => ({name})),
    body,
    sub_issues_summary: children,
    issue_dependencies_summary: {blocked_by: 0, total_blocked_by: 0, blocking: 0, total_blocking: 0},
    assignees: [],
  };
}

// An execution Ticket carries `ready-for-agent` and none of `needs-info` /
// `needs-triage` / `wontfix` (票 #86): an open Ticket without the label, or
// with one of those three beside it, waits for a person's triage and is never
// in the frontier.
const ready = ['ready-for-agent'];
const counter = ['ready-for-agent', 'shared-counter'];

const readyTickets = [
  issue(12, 'Ready ticket', 'open', ready),
  issue(13, 'Ready after closed blocker', 'open', ready),
];
const openBlocker = issue(20, 'Open blocker', 'open', []);
const closedBlocker = issue(21, 'Closed blocker', 'closed', []);

const issues = [
  issue(10, 'Test spec', 'open', [], '## Problem Statement\nTest spec.', sub(5, 0)),
  issue(11, 'Blocked ticket', 'open', ready),
  ...readyTickets,
  issue(14, '【搁置】Shelved ticket', 'open', ready),
  issue(15, 'Human ticket', 'open', ['ready-for-human']),
  openBlocker,
  closedBlocker,
];

const responses = {
  'sub-10': [
    issue(11, 'Blocked ticket', 'open', ready),
    ...readyTickets,
    issue(14, '【搁置】Shelved ticket', 'open', ready),
    issue(15, 'Human ticket', 'open', ['ready-for-human']),
  ],
  'blocker-11': [openBlocker, closedBlocker],
  'blocker-12': [],
  'blocker-13': [closedBlocker],
  'blocker-14': [openBlocker],
  'blocker-15': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}

// One fixture directory per scenario, run by run_scenario below.
const scenarios = {
  // Three `shared-counter` tickets with no blocker: only #16 is released, #17 and #18 wait for it.
  'counter-three-open': {
    tickets: [
      issue(16, 'Counter ticket one', 'open', counter),
      issue(17, 'Counter ticket two', 'open', counter),
      issue(18, 'Counter ticket three', 'open', counter),
    ],
    blockers: {16: [], 17: [], 18: []},
  },
  // #16 merged and closed: the next `shared-counter` ticket is released on the next run.
  'counter-smaller-closed': {
    tickets: [
      issue(16, 'Counter ticket one', 'closed', counter),
      issue(17, 'Counter ticket two', 'open', counter),
    ],
    blockers: {17: []},
  },
  // A `shared-counter` ticket with an open blocker stays in `# blocked` for that reason
  // and takes no slot, so #17 is the one released.
  'counter-blocked-takes-no-slot': {
    tickets: [
      issue(16, 'Counter ticket one', 'open', counter),
      issue(17, 'Counter ticket two', 'open', counter),
    ],
    blockers: {16: [20], 17: []},
  },
  // A `shared-counter` ticket that is human or shelved takes no slot either.
  'counter-human-shelved-take-no-slot': {
    tickets: [
      issue(16, 'Human counter ticket', 'open', ['ready-for-human', 'shared-counter']),
      issue(17, '【搁置】Shelved counter ticket', 'open', ['shared-counter']),
      issue(18, 'Counter ticket three', 'open', counter),
    ],
    blockers: {16: [], 17: [], 18: []},
  },
  // 票 #86: Tickets without `ready-for-agent` are never in the frontier. They
  // are listed under `# decision`, each by what it carries instead of the
  // label; an unlabelled shelved Ticket is shelved, not one of them. They are
  // not asked for their blockers by the frontier (the graph asks once), so an
  // open blocker of theirs is not listed either. The triage labels win over
  // `ready-for-agent` (review r2): #22 and #23 carry the label beside one of
  // them and are under `# decision` the same, #22 taking its open blocker with
  // it; a human Ticket stays under `# human` whatever it carries beside.
  'decision-kinds': {
    tickets: [
      issue(16, 'Needs info ticket', 'open', ['needs-info']),
      issue(17, 'Unlabelled ticket', 'open', []),
      issue(18, 'Wontfix ticket', 'open', ['wontfix']),
      issue(19, '【搁置】Unlabelled shelved ticket', 'open', []),
      issue(22, 'Ready ticket that needs info', 'open', ['ready-for-agent', 'needs-info']),
      issue(23, 'Ready ticket marked wontfix', 'open', ['ready-for-agent', 'wontfix']),
      issue(24, 'Human ticket that needs triage', 'open', ['ready-for-human', 'needs-triage']),
    ],
    blockers: {16: [20], 17: [], 18: [], 19: [], 22: [20], 23: [], 24: []},
  },
  // Such a Ticket takes no `shared-counter` slot, like a human or shelved one.
  // #15 is the lowest-numbered `shared-counter` ticket and carries
  // `ready-for-agent`: held by `needs-info` beside it, it takes no slot either,
  // so #17 is the one released.
  'decision-counter-takes-no-slot': {
    tickets: [
      issue(15, 'Ready counter ticket that needs info', 'open', ['ready-for-agent', 'needs-info', 'shared-counter']),
      issue(16, 'Untriaged counter ticket', 'open', ['shared-counter']),
      issue(17, 'Counter ticket two', 'open', counter),
      issue(18, 'Needs triage counter ticket', 'open', ['needs-triage', 'shared-counter']),
    ],
    blockers: {15: [], 16: [], 17: [], 18: []},
  },
};

const extraIssues = [openBlocker, closedBlocker];
const readyBlockers = {12: [], 13: [21]};
const blockerIssues = {20: openBlocker, 21: closedBlocker};
for (const [name, scenario] of Object.entries(scenarios)) {
  const scenarioDirectory = `${work}/${name}`;
  fs.mkdirSync(scenarioDirectory, {recursive: true});
  const children = [...readyTickets, ...scenario.tickets.filter((ticket) => ticket.state === 'open')];
  const spec = issue(10, 'Test spec', 'open', [], '## Problem Statement\nTest spec.', sub(children.length, 0));
  const scenarioIssues = [spec, ...readyTickets, ...scenario.tickets, ...extraIssues];
  fs.writeFileSync(`${scenarioDirectory}/issues.json`, JSON.stringify(scenarioIssues, null, 2));
  fs.writeFileSync(`${scenarioDirectory}/sub-10.json`, JSON.stringify(children, null, 2));
  for (const [number, list] of Object.entries({...readyBlockers, ...scenario.blockers})) {
    const blockers = list.map((value) => blockerIssues[value]);
    fs.writeFileSync(`${scenarioDirectory}/blocker-${number}.json`, JSON.stringify(blockers, null, 2));
  }
}

// A Spec whose open Tickets all wait for triage (票 #86): its frontier is empty
// and `# decision` names every one of them. SKILL.md step 0 rule 3 releases
// such a Spec instead of landing it with nothing done. That holds for a Ticket
// that carries `ready-for-agent` beside a triage label too (review r2): the
// issue's case — a needs-info Ticket with the label stopped the Run as debt.
{
  const directory = `${work}/decision-only`;
  fs.mkdirSync(directory, {recursive: true});
  const tickets = [
    issue(36, 'Needs info ticket', 'open', ['needs-info']),
    issue(37, 'Unlabelled ticket', 'open', []),
    issue(38, 'Ready ticket marked wontfix', 'open', ['ready-for-agent', 'wontfix']),
  ];
  const spec = issue(35, 'Untriaged spec', 'open', [], '## Problem Statement\nNothing is triaged yet.', sub(2, 0));
  fs.writeFileSync(`${directory}/issues.json`, JSON.stringify([spec, ...tickets], null, 2));
  fs.writeFileSync(`${directory}/sub-35.json`, JSON.stringify(tickets, null, 2));
  for (const ticket of tickets) {
    fs.writeFileSync(`${directory}/blocker-${ticket.number}.json`, '[]');
  }
}

// A Spec without sub-issues whose `实现票：` line names a loose source ticket
// (#83): the mapless, childless ticket #40 is the Spec's single Ticket in the
// graph, flagged `source`. One directory per state of the source.
const sourceIssues = [
  issue(20, 'Open blocker', 'open', []),
  issue(21, 'Closed blocker', 'closed', []),
];
for (const [name, source] of [
  ['source-open', issue(40, 'Loose source ticket', 'open', [])],
  ['source-human', issue(40, 'Human loose source', 'open', ['ready-for-human'])],
  ['source-closed', issue(40, 'Loose source ticket', 'closed', [])],
]) {
  const directory = `${work}/${name}`;
  fs.mkdirSync(directory, {recursive: true});
  const spec = issue(31, 'Loose-source spec', 'open', [], '实现票：#40\n\n## Problem Statement\nDrafted from a loose ticket.', sub(0));
  const sourceDirectoryIssues = [spec, source, ...sourceIssues];
  fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(sourceDirectoryIssues, null, 2));
  for (const item of sourceDirectoryIssues) {
    fs.writeFileSync(`${directory}/blocker-${item.number}.json`, '[]');
  }
}
NODE

# The fake gh is one shared file, scripts/testing/fake-gh.sh, installed into
# this test's bin/ as `gh`. It serves the FIXTURE_DIR protocol from the
# fixtures below; the file's header documents the knobs.
cp "$ROOT/scripts/testing/fake-gh.sh" "$BIN/gh"
chmod +x "$BIN/gh"

cd "$WORK" || exit 1

run_frontier "$WORK/main.out"
expect_exit 0 "frontier scan succeeds"
awk '/^# /{exit} {print}' "$WORK/main.out" > "$WORK/frontier-only.out"
expect_has '#12' 'unblocked ticket is in the frontier' "$WORK/main.out"
expect_has '#13' 'ticket with only closed blockers is in the frontier' "$WORK/main.out"
expect_without '#11' 'blocked ticket is not in the frontier' "$WORK/frontier-only.out"
expect_without '#14' 'shelved ticket is not in the frontier' "$WORK/frontier-only.out"
expect_without '#15' 'human ticket is not in the frontier' "$WORK/frontier-only.out"
expect_has '# blocked' 'blocked section is printed' "$WORK/main.out"
expect_has '#11 Blocked ticket（阻塞：#20）' 'blocked ticket names its open blockers' "$WORK/main.out"
expect_has '#14 【搁置】Shelved ticket（阻塞：#20）' 'blocked section includes a shelved blocked ticket' "$WORK/main.out"
expect_has '# human' 'human section is printed' "$WORK/main.out"
expect_has '#15 Human ticket（人工）' 'human section lists the ready-for-human ticket' "$WORK/main.out"
expect_has '# shelved' 'shelved section is printed' "$WORK/main.out"
expect_has '#14 【搁置】Shelved ticket（搁置）' 'shelved section lists the shelved ticket' "$WORK/main.out"
check_first_two=$(head -n 2 "$WORK/main.out" | tr '\n' ' ')
if [ "$check_first_two" = '#12 #13 ' ]; then
  record PASS "frontier lines come first, ascending"
else
  record FAIL "frontier lines come first, ascending" "got [$check_first_two]"
fi

# Without a `shared-counter` ticket and without a Ticket under `# decision` the
# whole output is fixed, byte for byte: the one-at-a-time rule and the label
# rule must not add, move or reword anything. The human Ticket carries no
# `ready-for-agent` either, and is under # human alone.
cat > "$WORK/main.expected" <<'EOF'
#12
#13
# blocked
#11 Blocked ticket（阻塞：#20）
#14 【搁置】Shelved ticket（阻塞：#20）
# human
#15 Human ticket（人工）
# decision
（无）
# shelved
#14 【搁置】Shelved ticket（搁置）
# source
（无）
EOF
if cmp -s "$WORK/main.out" "$WORK/main.expected"; then
  record PASS 'no shared-counter ticket and no Ticket under # decision: output is byte-identical'
else
  record FAIL 'no shared-counter ticket and no Ticket under # decision: output is byte-identical' "$(diff "$WORK/main.expected" "$WORK/main.out")"
fi

# --- 票 #263: a merged-but-open Ticket waits for platform CI evidence ----------
# The integration branch's first-parent merge subjects name the ticket branches,
# the same record step 9 reads for "已合入". #12 is merged and still open, so it
# moves out of the frontier into `# blocked` with `（等平台 CI 证据）`; #13 is not
# merged and stays in the frontier. The fixture is the main one (spec 10), run
# from inside a git repository so the first-parent record is readable.
make_repo() { # dir
  git init --quiet --initial-branch=main "$1"
  git -C "$1" config user.name 'Frontier Test'
  git -C "$1" config user.email 'frontier@example.invalid'
  git -C "$1" config commit.gpgsign false
  printf '%s\n' 'root' > "$1/README.md"
  git -C "$1" add README.md
  git -C "$1" commit --quiet -m 'initial commit'
}

MERGED_REPO=$WORK/merged-repo
make_repo "$MERGED_REPO"
git -C "$MERGED_REPO" branch spec-10
git -C "$MERGED_REPO" checkout --quiet spec-10
git -C "$MERGED_REPO" checkout --quiet -b spec-10-t12
printf '%s\n' 'ticket twelve' > "$MERGED_REPO/feature12.txt"
git -C "$MERGED_REPO" add feature12.txt
git -C "$MERGED_REPO" commit --quiet -m 'ticket twelve work'
git -C "$MERGED_REPO" checkout --quiet spec-10
git -C "$MERGED_REPO" merge --quiet --no-ff --no-edit spec-10-t12
cd "$MERGED_REPO" || exit 1
run_frontier "$WORK/merged.out" FIXTURE_DIR="$FIXTURE"
cd "$WORK" || exit 1
expect_exit 0 'a merged-but-open ticket: scan succeeds'
awk '/^# /{exit} {print}' "$WORK/merged.out" > "$WORK/merged-frontier.out"
expect_without '#12' 'a merged-but-open ticket is not in the frontier' "$WORK/merged-frontier.out"
expect_has '#13' 'an unmerged ticket stays in the frontier' "$WORK/merged-frontier.out"
expect_has '#12 Ready ticket（等平台 CI 证据）' \
  'a merged-but-open ticket is listed under # blocked waiting for evidence' "$WORK/merged.out"
expect_without '#12 Ready ticket（阻塞' 'a merged-but-open ticket carries no blocker reason' "$WORK/merged.out"
if sed -n '/^# blocked$/,/^# human$/p' "$WORK/merged.out" | grep -Fxq '#12 Ready ticket（等平台 CI 证据）'; then
  record PASS 'the merged-but-open ticket sits in the blocked section'
else
  record FAIL 'the merged-but-open ticket sits in the blocked section' \
    "$(sed -n '/^# blocked$/,/^# human$/p' "$WORK/merged.out" | tr '\n' ' ')"
fi

# A ticket number is anchored on its right boundary: only branch spec-10-t121 is
# merged, so neither #12 nor #121 is treated as merged by mistake — #12 stays in
# the frontier (票 #264 审查 Spec (c)5).
PREFIX_REPO=$WORK/prefix-repo
make_repo "$PREFIX_REPO"
git -C "$PREFIX_REPO" branch spec-10
git -C "$PREFIX_REPO" checkout --quiet spec-10
git -C "$PREFIX_REPO" checkout --quiet -b spec-10-t121
printf '%s\n' 'ticket one hundred twenty one' > "$PREFIX_REPO/feature121.txt"
git -C "$PREFIX_REPO" add feature121.txt
git -C "$PREFIX_REPO" commit --quiet -m 'ticket 121 work'
git -C "$PREFIX_REPO" checkout --quiet spec-10
git -C "$PREFIX_REPO" merge --quiet --no-ff --no-edit spec-10-t121
cd "$PREFIX_REPO" || exit 1
run_frontier "$WORK/prefix.out" FIXTURE_DIR="$FIXTURE"
cd "$WORK" || exit 1
expect_exit 0 'a prefix-numbered merged branch: scan succeeds'
awk '/^# /{exit} {print}' "$WORK/prefix.out" > "$WORK/prefix-frontier.out"
expect_has '#12' 'ticket 12 stays in the frontier when only ticket 121 merged' "$WORK/prefix-frontier.out"
expect_without '#12 Ready ticket（等平台 CI 证据）' \
  'ticket 12 is not mistaken for the merged ticket 121' "$WORK/prefix.out"

# No integration branch to read (a repository without spec-10): nothing is added
# and the output is byte-for-byte what it was.
NOBRANCH_REPO=$WORK/nobranch-repo
make_repo "$NOBRANCH_REPO"
cd "$NOBRANCH_REPO" || exit 1
run_frontier "$WORK/nobranch.out" FIXTURE_DIR="$FIXTURE"
cd "$WORK" || exit 1
expect_exit 0 'without the integration branch: scan succeeds'
expect_output "$WORK/main.expected" "$WORK/nobranch.out" \
  'without the integration branch the output is unchanged'

# A `shared-counter` ticket bumps a shared counter (GLOSSARY.md). Among such
# tickets that pass the other frontier conditions frontier.sh releases only the
# lowest-numbered one; the rest wait in `# blocked`, naming it. A `shared-counter`
# ticket that is blocked, human or shelved is not eligible and takes no slot.
# Each scenario is the Spec's own fixture directory, swapped in by overriding
# FIXTURE_DIR on the run_frontier call. Expected outputs are hand-written, not
# recomputed.
run_scenario() {
  scenario=$1
  output=$2
  rm -f "$WORK/$scenario/blocker-calls"
  run_frontier "$output" FIXTURE_DIR="$WORK/$scenario"
  awk '/^# /{exit} {print}' "$output" > "${output%.out}-frontier.out"
}

run_scenario counter-three-open "$WORK/three-open.out"
expect_exit 0 'three shared-counter tickets: scan succeeds'
check_frontier=$(head -n 4 "$WORK/three-open.out" | tr '\n' ' ')
if [ "$check_frontier" = '#12 #13 #16 # blocked ' ]; then
  record PASS 'three shared-counter tickets: exactly the lowest-numbered one is released, unmarked tickets unaffected'
else
  record FAIL 'three shared-counter tickets: exactly the lowest-numbered one is released, unmarked tickets unaffected' "got [$check_frontier]"
fi
expect_has '#17 Counter ticket two（等共享计数器：#16）' 'waiting shared-counter ticket names the one it waits for' "$WORK/three-open.out"
expect_has '#18 Counter ticket three（等共享计数器：#16）' 'every other shared-counter ticket waits for the same released one' "$WORK/three-open.out"
expect_without '#17' 'waiting shared-counter ticket is not in the frontier' "$WORK/three-open-frontier.out"
expect_without '#18' 'third shared-counter ticket is not in the frontier' "$WORK/three-open-frontier.out"
check_blocked=$(sed -n '4,6p' "$WORK/three-open.out" | tr '\n' ' ')
if [ "$check_blocked" = \
  '# blocked #17 Counter ticket two（等共享计数器：#16） #18 Counter ticket three（等共享计数器：#16） ' ]; then
  record PASS 'waiting shared-counter tickets sit in the blocked section, ascending'
else
  record FAIL 'waiting shared-counter tickets sit in the blocked section, ascending' "got [$check_blocked]"
fi

run_scenario counter-smaller-closed "$WORK/smaller-closed.out"
expect_exit 0 'smaller shared-counter ticket closed: scan succeeds'
expect_has '#17' 'smaller shared-counter ticket closed: the next one is released' "$WORK/smaller-closed-frontier.out"
expect_without '等共享计数器' 'smaller shared-counter ticket closed: nobody waits any more' "$WORK/smaller-closed.out"

run_scenario counter-blocked-takes-no-slot "$WORK/blocked-slot.out"
expect_exit 0 'blocked shared-counter ticket: scan succeeds'
expect_has '#16 Counter ticket one（阻塞：#20）' 'blocked shared-counter ticket keeps its blocker reason' "$WORK/blocked-slot.out"
expect_has '#17' 'blocked shared-counter ticket takes no slot: the free one is released' "$WORK/blocked-slot-frontier.out"
expect_without '等共享计数器：#16' 'blocked shared-counter ticket is not waited for' "$WORK/blocked-slot.out"

run_scenario counter-human-shelved-take-no-slot "$WORK/human-shelved-slot.out"
expect_exit 0 'human and shelved shared-counter tickets: scan succeeds'
expect_has '#16 Human counter ticket（人工）' 'human shared-counter ticket is still listed under human' "$WORK/human-shelved-slot.out"
expect_has '#17 【搁置】Shelved counter ticket（搁置）' 'shelved shared-counter ticket is still listed under shelved' "$WORK/human-shelved-slot.out"
expect_has '#18' 'human and shelved shared-counter tickets take no slot: the free one is released' "$WORK/human-shelved-slot-frontier.out"
expect_without '等共享计数器' 'human and shelved shared-counter tickets are not waited for' "$WORK/human-shelved-slot.out"

# --- 票 #86: an open Ticket that waits for triage is never in the frontier -----------
# Nothing is dispatched for a Ticket waiting for a person's triage until a
# person triages it: one without `ready-for-agent`, and (review r2) one held by
# `needs-info`, `needs-triage` or `wontfix` beside the label — the three win,
# since labels that contradict each other are a person's to put right. Such a
# Ticket is listed under `# decision`, is in no other section unless it is
# shelved (which is what it then is), takes no `shared-counter` slot, and is
# asked for no blockers by the frontier: the graph asks once, as for every open
# Ticket, and an open blocker of its own is not listed.
run_scenario decision-kinds "$WORK/decision-kinds.out"
expect_exit 0 'Tickets without ready-for-agent: scan succeeds'
cat > "$WORK/decision-kinds.expected" <<'EOF'
#12
#13
# blocked
（无）
# human
#24 Human ticket that needs triage（人工）
# decision
#16 Needs info ticket（待定）
#17 Unlabelled ticket（待定）
#18 Wontfix ticket（待定）
#22 Ready ticket that needs info（待定）
#23 Ready ticket marked wontfix（待定）
# shelved
#19 【搁置】Unlabelled shelved ticket（搁置）
# source
（无）
EOF
expect_output "$WORK/decision-kinds.expected" "$WORK/decision-kinds.out" \
  'Tickets without ready-for-agent are listed under # decision by what they carry instead, and an unlabelled shelved Ticket under # shelved'
# #12 and #13 are asked twice, by the graph and by the frontier; every Ticket
# under # decision once, by the graph alone; the human Ticket twice, as every
# human Ticket is.
decision_calls=$(sort "$WORK/decision-kinds/blocker-calls" | uniq -c | tr -s ' ' | tr '\n' ';')
if [ "$decision_calls" = ' 2 12; 2 13; 1 16; 1 17; 1 18; 1 19; 1 22; 1 23; 2 24;' ]; then
  record PASS 'Tickets without ready-for-agent are asked for their blockers once: by the graph, not by the frontier'
else
  record FAIL 'Tickets without ready-for-agent are asked for their blockers once: by the graph, not by the frontier' "blocked_by calls: $decision_calls"
fi
# The triage labels win over `ready-for-agent`: neither labelled Ticket is in
# the frontier, the blocked one carries its blocker into no line, and the human
# Ticket keeps to # human.
frontier_of_decision_kinds=$(awk '/^# /{exit} {print}' "$WORK/decision-kinds.out" | tr '\n' ' ')
if [ "$frontier_of_decision_kinds" = '#12 #13 ' ]; then
  record PASS 'a Ticket with ready-for-agent beside a triage label is not in the frontier'
else
  record FAIL 'a Ticket with ready-for-agent beside a triage label is not in the frontier' "frontier [$frontier_of_decision_kinds]"
fi
expect_without '阻塞：#20）' 'an open blocker of a Ticket held by a triage label beside ready-for-agent is not listed' "$WORK/decision-kinds.out"
if sed -n '/^# human$/,/^# decision$/p' "$WORK/decision-kinds.out" | grep -Fxq '#24 Human ticket that needs triage（人工）'; then
  record PASS 'a human Ticket held by a triage label is listed under # human'
else
  record FAIL 'a human Ticket held by a triage label is listed under # human' "$(sed -n '/^# human$/,/^# decision$/p' "$WORK/decision-kinds.out" | tr '\n' ' ')"
fi

run_scenario decision-counter-takes-no-slot "$WORK/decision-slot.out"
expect_exit 0 'a shared-counter Ticket without ready-for-agent: scan succeeds'
expect_has '#17' 'a shared-counter Ticket without ready-for-agent takes no slot: the triaged one is released' "$WORK/decision-slot-frontier.out"
expect_has '#16 Untriaged counter ticket（待定）' 'an untriaged shared-counter Ticket is under # decision' "$WORK/decision-slot.out"
expect_has '#18 Needs triage counter ticket（待定）' 'a needs-triage shared-counter Ticket is under # decision' "$WORK/decision-slot.out"
expect_without '等共享计数器' 'Tickets under # decision are not waited for as shared-counter tickets' "$WORK/decision-slot.out"
# The lowest-numbered `shared-counter` ticket carries `ready-for-agent` beside
# `needs-info`: it takes no slot, so it is neither released nor waited for and
# #17 is the one released.
expect_has '#15 Ready counter ticket that needs info（待定）' \
  'a shared-counter Ticket held by a triage label beside ready-for-agent is under # decision, not released' "$WORK/decision-slot.out"
if [ "$(awk '/^# /{exit} {print}' "$WORK/decision-slot.out" | tr '\n' ' ')" = '#12 #13 #17 ' ]; then
  record PASS 'the lowest-numbered shared-counter Ticket held by a triage label yields the slot to the triaged one'
else
  record FAIL 'the lowest-numbered shared-counter Ticket held by a triage label yields the slot to the triaged one' \
    "frontier [$(awk '/^# /{exit} {print}' "$WORK/decision-slot.out" | tr '\n' ' ')]"
fi

# A Spec whose open Tickets all wait for triage has an empty frontier: every
# line of its output belongs to a section, and `# decision` names them all —
# the one that carries `ready-for-agent` beside `wontfix` included: before the
# review it was the one Ticket this Spec would have dispatched.
SPEC_ARG=35
run_frontier "$WORK/decision-only.out" FIXTURE_DIR="$WORK/decision-only"
expect_exit 0 'a Spec whose Tickets all wait for triage: scan succeeds'
cat > "$WORK/decision-only.expected" <<'EOF'
# blocked
（无）
# human
（无）
# decision
#36 Needs info ticket（待定）
#37 Unlabelled ticket（待定）
#38 Ready ticket marked wontfix（待定）
# shelved
（无）
# source
（无）
EOF
expect_output "$WORK/decision-only.expected" "$WORK/decision-only.out" \
  'a Spec whose Tickets all wait for triage has an empty frontier and names them under # decision'
if [ -z "$(awk '/^# /{exit} {print}' "$WORK/decision-only.out")" ]; then
  record PASS 'the Ticket with ready-for-agent beside wontfix is not dispatched for a Spec whose Tickets all wait for triage'
else
  record FAIL 'the Ticket with ready-for-agent beside wontfix is not dispatched for a Spec whose Tickets all wait for triage' \
    "frontier [$(awk '/^# /{exit} {print}' "$WORK/decision-only.out" | tr '\n' ' ')]"
fi

# A Spec without sub-issues whose `实现票：` line names a loose source ticket
# (#83): the graph flags that ticket `source`. It is not an execution ticket,
# so it is never in the frontier and the script asks for no blockers of its
# own for it (the one query is the graph's); it is listed under `# source`.
# Each state of the source is the Spec's own fixture directory. The open source
# carries no label at all and is still under # source alone.
SPEC_ARG=31
rm -f "$WORK/source-open/blocker-calls"
run_frontier "$WORK/source-open.out" FIXTURE_DIR="$WORK/source-open"
expect_exit 0 'an open loose source ticket: scan succeeds'
cat > "$WORK/source-open.expected" <<'EOF'
# blocked
（无）
# human
（无）
# decision
（无）
# shelved
（无）
# source
#40 Loose source ticket（源票）
EOF
expect_output "$WORK/source-open.expected" "$WORK/source-open.out" \
  'an open loose source ticket is listed under # source, and is in no frontier'
source_queries=$(tr '\n' ' ' < "$WORK/source-open/blocker-calls")
if [ "$source_queries" = '40 ' ]; then
  record PASS "a loose source ticket's blockers are asked for once: by the graph, not by the frontier"
else
  record FAIL "a loose source ticket's blockers are asked for once: by the graph, not by the frontier" "queries [$source_queries]"
fi

# A source that is ready-for-human is under both headings, in neither frontier.
run_frontier "$WORK/source-human.out" FIXTURE_DIR="$WORK/source-human"
expect_exit 0 'a ready-for-human loose source ticket: scan succeeds'
cat > "$WORK/source-human.expected" <<'EOF'
# blocked
（无）
# human
#40 Human loose source（人工）
# decision
（无）
# shelved
（无）
# source
#40 Human loose source（源票）
EOF
expect_output "$WORK/source-human.expected" "$WORK/source-human.out" \
  'a ready-for-human loose source ticket is under # human and # source'

# A closed source is nobody's implementation: the Spec has no Ticket at all.
run_frontier "$WORK/source-closed.out" FIXTURE_DIR="$WORK/source-closed"
expect_exit 0 'a closed loose source ticket: scan succeeds'
cat > "$WORK/source-closed.expected" <<'EOF'
# blocked
（无）
# human
（无）
# decision
（无）
# shelved
（无）
# source
（无）
EOF
expect_output "$WORK/source-closed.expected" "$WORK/source-closed.out" \
  'a closed loose source ticket is listed nowhere'

# --- fail closed ------------------------------------------------------------------
# Two ways, told apart by the exit code (票 #86). A Spec the graph does not
# hold will not appear by waiting: exit 3, so that step 1 parks at once instead
# of running the script again and waiting for the keeper to resume the Run. A
# query that failed may pass: exit 1 keeps the retry. Neither prints on stdout.
SPEC_ARG=99
run_frontier "$WORK/missing.out"
expect_exit 3 "unknown spec fails closed for good: exit 3, apart from a failed query"
expect_has 'not found' "unknown spec names the problem on stderr" "$WORK/missing.out.err"
expect_has 'frontier: spec #99 not found in the test/repo graph' 'unknown spec is named by its number and repository on stderr' "$WORK/missing.out.err"
if [ ! -s "$WORK/missing.out" ]; then
  record PASS "unknown spec prints nothing on stdout"
else
  record FAIL "unknown spec prints nothing on stdout"
fi

SPEC_ARG=10
run_frontier "$WORK/gh-fail.out" FAKE_GH_FAIL=1
expect_exit 1 "pipeline-status failure fails closed with the retried exit 1"
expect_has 'pipeline-status.sh --graph failed' "pipeline-status failure is explained" "$WORK/gh-fail.out.err"
if [ ! -s "$WORK/gh-fail.out" ]; then
  record PASS "pipeline-status failure prints nothing on stdout"
else
  record FAIL "pipeline-status failure prints nothing on stdout"
fi

rm -f "$FIXTURE/blocker-calls"
run_frontier "$WORK/blocker-fail.out" FAKE_GH_FAIL_BLOCKERS_AT=5
expect_exit 1 "blocked_by failure fails closed with the retried exit 1"
expect_has 'gh api failed for issue #11' "blocked_by failure names the issue" "$WORK/blocker-fail.out.err"
if [ ! -s "$WORK/blocker-fail.out" ]; then
  record PASS "blocked_by failure prints nothing on stdout"
else
  record FAIL "blocked_by failure prints nothing on stdout"
fi

env FIXTURE_DIR="$FIXTURE" PATH="$BIN:$PATH" \
  bash "$SCRIPT" --repo test/repo > "$WORK/usage.out" 2> "${WORK}/usage.out.err"
RUN_EXIT=$?
expect_exit 64 "missing --spec is a usage error"
expect_has 'frontier: --spec is required' 'a usage error names the script and the argument' "${WORK}/usage.out.err"

SPEC_ARG=abc
run_frontier "$WORK/usage2.out"
expect_exit 64 "non-numeric --spec is a usage error"

env FIXTURE_DIR="$FIXTURE" PATH="$BIN:$PATH" bash "$SCRIPT" --help > "$WORK/help.out" 2> "${WORK}/help.out.err"
RUN_EXIT=$?
expect_exit 0 '--help exits 0'
expect_has '# decision' '--help documents the decision section' "$WORK/help.out"
expect_has '3  fail closed for good: the graph has no such Spec' '--help lists exit 3 apart from exit 1' "$WORK/help.out"

echo "Artifacts: $WORK"
echo "Summary: $PASSED passed, $FAILED failed"
printf 'FRONTIER_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'FRONTIER_FAILED=%d\n' "$FAILED"
[ "$FAILED" -eq 0 ]
