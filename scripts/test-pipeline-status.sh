#!/usr/bin/env bash
# Isolated tests for scripts/pipeline-status.sh. Generated mktemp directories
# are deliberately retained on both pass and failure, as safe debugging aids.
# orca is a fake outside PATH, named by ISS_ORCA (the one Orca replacement
# variable, read by scripts/lib-orca.sh); the `orca` on the tests' PATH refuses
# every call.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$ROOT/scripts/pipeline-status.sh
# shellcheck source=lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pipeline-status-test.XXXXXX")
FIXTURE=$WORK/fixture
BIN=$WORK/bin
ORCA_BIN=$WORK/orca-bin
REPO=$WORK/git-repo
NOT_REPO=$WORK/not-a-repo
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

# The summary line every test script prints, then the count this script reports
# for itself (ticket #87, MAINTAINING 第 65 条): PIPELINE_STATUS_COUNT=<passed>,
# and PIPELINE_STATUS_FAILED=<failed> when anything failed. Called on every exit,
# including the early one below when the fixture generation fails.
summary() {
  if [ "$FAILED" -eq 0 ]; then
    printf 'Summary: %d passed, 0 failed\n' "$PASSED"
  else
    printf 'Summary: %d passed, %d failed\n' "$PASSED" "$FAILED"
  fi
  printf 'PIPELINE_STATUS_COUNT=%d\n' "$PASSED"
  [ "$FAILED" -eq 0 ] || printf 'PIPELINE_STATUS_FAILED=%d\n' "$FAILED"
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

expect_section_without() {
  heading=$1
  text=$2
  name=$3
  file=$4
  if LC_ALL=C awk -v heading="$heading" '
    $0 == heading { in_section = 1; next }
    in_section && NF == 0 { exit }
    in_section { print }
  ' "$file" | grep -Fq -- "$text"; then
    record FAIL "$name" "unexpected in [$heading]: [$text]"
  else
    record PASS "$name"
  fi
}

expect_equal() {
  actual=$1
  expected=$2
  name=$3
  if cmp -s "$actual" "$expected"; then
    record PASS "$name"
  else
    record FAIL "$name" "output differs from $expected"
  fi
}

mkdir -p "$FIXTURE" "$BIN" "$ORCA_BIN" "$REPO" "$NOT_REPO" || exit 1

FIXTURE=$FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.FIXTURE;

function sub(total, completed = total) {
  return {total, completed, percent_completed: total ? Math.round(100 * completed / total) : 0};
}

function issue(number, title, state, labels, body, children = sub(0), extras = {}) {
  return Object.assign({
    number,
    title,
    state,
    labels: labels.map((name) => ({name})),
    body,
    sub_issues_summary: children,
    issue_dependencies_summary: {blocked_by: 0, total_blocked_by: 0, blocking: 0, total_blocking: 0},
    assignees: [],
    updated_at: '2026-11-15T12:00:00Z',
  }, extras);
}

const issues = [
  issue(21, 'Exploration map', 'open', ['wayfinder:map'], '', sub(4, 0)),
  issue(22, 'Client map', 'closed', ['wayfinder:map'], '', sub(8, 6)),
  issue(31, 'Server map', 'closed', ['wayfinder:map'], '', sub(1, 0)),
  issue(41, 'Map needing a spec', 'open', ['wayfinder:map'], '状态：进行中', sub(2, 2)),
  issue(42, 'Map covered by source-map spec', 'open', ['wayfinder:map'], '', sub(2, 2)),
  issue(43, 'Map covered by map line', 'open', ['wayfinder:map'], '', sub(2, 2)),
  issue(44, 'Map with open decision', 'open', ['wayfinder:map'], '', sub(2, 1)),
  issue(45, 'Map with open implementation', 'open', ['wayfinder:map'], '', sub(2, 1)),
  issue(46, 'Shelved map（搁置）', 'open', ['wayfinder:map'], '状态：搁置', sub(1, 1)),
  issue(47, 'Fog map with comments only', 'open', ['wayfinder:map'], '## Not yet specified\n\n<!-- multi\nline comment -->\n\n## Out of scope\n\n<!-- comment -->', sub(2, 2)),
  issue(48, 'Fog map saying none', 'open', ['wayfinder:map'], '## Not yet specified\n\n无\n', sub(2, 2)),
  issue(49, 'Fog map saying listed none', 'open', ['wayfinder:map'], '## Not yet specified\n\n- 无\n', sub(2, 2)),
  issue(50, 'Fog map without section', 'open', ['wayfinder:map'], '## Destination\n\nDone.', sub(2, 2)),
  issue(51, 'Map with real fog', 'open', ['wayfinder:map'], '## Not yet specified\n\n数据导出后的归档策略还会受 #110 影响。\n', sub(2, 2)),
  issue(52, 'Map with fog beside comments', 'open', ['wayfinder:map'], '## Not yet specified\n\n<!-- old note -->\n迁移期间的双写回滚策略还没法提问。\n\n## Out of scope\n\n<!-- excluded -->', sub(2, 2)),
  issue(53, 'Empty map', 'open', ['wayfinder:map'], ''),
  issue(54, 'Closed empty map', 'closed', ['wayfinder:map'], ''),
  issue(55, 'Shelved empty map', 'open', ['wayfinder:map'], '状态：搁置'),
  issue(23, 'Open research decision', 'open', ['wayfinder:research'], ''),
  issue(24, 'Open grilling decision', 'open', ['wayfinder:grilling'], ''),
  issue(56, 'Implement client version', 'open', ['ready-for-agent'], '', sub(3, 0)),
  issue(57, 'Missing client spec', 'open', ['ready-for-agent'], ''),
  issue(58, 'Single-ticket implementation', 'open', ['ready-for-agent'], ''),
  issue(59, 'Missing second client spec', 'open', ['ready-for-agent'], ''),
  issue(65, 'Missing server spec', 'open', ['ready-for-agent'], ''),
  issue(66, 'Implementation covered by closed spec', 'open', ['ready-for-agent'], ''),
  issue(67, 'Implementation mentioned outside spec ticket line', 'open', ['ready-for-agent'], ''),
  issue(68, 'Implementation referenced with connector', 'open', ['ready-for-agent'], ''),
  issue(69, 'Implementation mentioned before spec ticket phrase', 'open', ['ready-for-agent'], ''),
  issue(70, 'Legacy parent issue', 'open', [], 'Old parent shape', sub(2, 0)),
  issue(71, 'Legacy ticket one', 'open', ['ready-for-agent'], ''),
  issue(72, 'Legacy ticket two', 'open', ['ready-for-agent'], ''),
  issue(80, 'Spec with own children', 'open', [], '## Problem Statement\nOwn children.', sub(3, 1)),
  issue(81, 'Own child one', 'open', ['ready-for-agent'], ''),
  issue(82, 'Own child two', 'closed', [], ''),
  issue(83, '【搁置】Own child three', 'open', [], ''),
  issue(88, 'Single-ticket spec', 'open', [], '## Problem Statement\n背景引用：#65。\n实现票：#58。'),
  issue(89, 'Independent spec', 'open', [], '## Problem Statement\n背景引用：#57。\n实现票：#56，拆为 #90、#91、#92。'),
  issue(90, 'Client ticket one', 'open', ['ready-for-agent'], ''),
  issue(91, 'Client ticket two', 'closed', ['ready-for-agent'], ''),
  issue(92, 'Client ticket three', 'open', ['ready-for-agent'], ''),
  issue(93, 'Spec without tickets', 'open', [], '## Problem Statement\nNot split yet.'),
  issue(94, 'Closed single-ticket spec', 'closed', [], '## Problem Statement\n背景提到地图票：#67。\n同线范围外：#69。决策来源：#100。实现票：#66，父地图为 #31。', sub(1, 1)),
  issue(95, 'Spec using connector', 'open', [], '## Problem Statement\n实现票为 #68。'),
  issue(96, 'Implementation narrated without separator', 'open', ['ready-for-agent'], ''),
  issue(97, 'Spec narrating implementation ticket', 'open', [], '## Problem Statement\n这个规格只是叙述（实现票 #96 还没拆）。'),
  issue(99, 'Closed spec with unfinished children', 'closed', [], '## Problem Statement\nClosed but execution continues.', sub(2, 1)),
  issue(100, 'External blocker one', 'open', [], ''),
  issue(101, 'External blocker two', 'open', [], ''),
  issue(102, 'Closed external blocker', 'closed', [], ''),
  issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
  issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  issue(112, 'Open map decision', 'open', ['wayfinder:research'], ''),
  issue(113, 'Map implementation', 'open', ['ready-for-agent'], ''),
  issue(114, 'Shelved map decision', 'closed', ['wayfinder:research'], ''),
  issue(115, 'Claim exactly at cutoff', 'open', ['wayfinder:grilling'], ''),
  issue(116, 'Stale claimed decision', 'open', ['wayfinder:research'], ''),
  issue(117, 'Fresh unclaimed decision', 'open', ['wayfinder:grilling'], ''),
  issue(118, 'Fresh claim with live session', 'open', ['wayfinder:grilling'], ''),
  issue(119, 'Fresh claim watched elsewhere', 'open', ['wayfinder:task'], ''),
  issue(140, 'Spec citing source map', 'closed', [], '## Problem Statement\n来源地图：#42（全部决策见其 Decisions so far 与 #2–#10）'),
  issue(141, 'Spec citing map line', 'closed', [], '## Problem Statement\n**地图: #43**'),
  issue(121, 'Loose bug issue', 'open', ['bug'], ''),
  issue(122, 'Loose unlabeled issue', 'open', [], ''),
  issue(123, 'Graduated fog ticket', 'open', ['needs-triage'], '来自已收尾的地图「Client map」(#22) 的迷雾区。\n\n时机：Claude Code 适配器跑通、真实使用一段时间后再开。'),
  issue(160, 'Spec with only a shelved ticket', 'open', [], '## Problem Statement\nOnly one open ticket remains, and it is shelved.', sub(3, 2)),
  issue(161, 'Closed shelved-spec ticket one', 'closed', [], ''),
  issue(162, 'Closed shelved-spec ticket two', 'closed', [], ''),
  issue(163, '【搁置】Only remaining ticket', 'open', [], ''),
  issue(195, 'Spec of a shelved map', 'open', [], '## Problem Statement\n地图: #46'),
];

const responses = {
  'sub-21': [
    issue(24, 'Open grilling decision', 'open', ['wayfinder:grilling'], '', sub(0), {
      issue_dependencies_summary: {blocked_by: 1, total_blocked_by: 1, blocking: 0, total_blocking: 0},
      assignees: [{login: 'allan'}],
      updated_at: '2026-11-12T11:59:59Z',
    }),
    issue(115, 'Claim exactly at cutoff', 'open', ['wayfinder:grilling'], '', sub(0), {
      assignees: [{login: 'allan'}],
      updated_at: '2026-11-12T12:00:00Z',
    }),
    issue(116, 'Stale claimed decision', 'open', ['wayfinder:research'], '', sub(0), {
      assignees: [{login: 'codex'}],
      updated_at: '2026-11-10T12:00:00Z',
    }),
    issue(117, 'Fresh unclaimed decision', 'open', ['wayfinder:grilling'], '', sub(0), {
      updated_at: '2026-11-15T12:00:00Z',
    }),
    issue(118, 'Fresh claim with live session', 'open', ['wayfinder:grilling'], '', sub(0), {
      assignees: [{login: 'allan'}],
      updated_at: '2026-11-15T10:00:00Z',
    }),
    issue(119, 'Fresh claim watched elsewhere', 'open', ['wayfinder:task'], '', sub(0), {
      assignees: [{login: 'allan'}],
      updated_at: '2026-11-15T10:00:00Z',
    }),
  ],
  'sub-22': [
    issue(23, 'Open research decision', 'open', ['wayfinder:research'], ''),
    issue(56, 'Implement client version', 'open', ['ready-for-agent'], '', sub(3, 0)),
    issue(57, 'Missing client spec', 'open', ['ready-for-agent'], ''),
    issue(58, 'Single-ticket implementation', 'open', ['ready-for-agent'], ''),
    issue(59, 'Missing second client spec', 'open', ['ready-for-agent'], ''),
  ],
  'sub-31': [
    issue(65, 'Missing server spec', 'open', ['ready-for-agent'], ''),
    issue(66, 'Implementation covered by closed spec', 'open', ['ready-for-agent'], ''),
    issue(67, 'Implementation mentioned outside spec ticket line', 'open', ['ready-for-agent'], ''),
    issue(68, 'Implementation referenced with connector', 'open', ['ready-for-agent'], ''),
    issue(69, 'Implementation mentioned before spec ticket phrase', 'open', ['ready-for-agent'], ''),
    issue(96, 'Implementation narrated without separator', 'open', ['ready-for-agent'], ''),
  ],
  'sub-41': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-42': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-43': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-44': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(112, 'Open map decision', 'open', ['wayfinder:research'], ''),
  ],
  'sub-45': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(113, 'Map implementation', 'open', ['ready-for-agent'], ''),
  ],
  'sub-46': [
    issue(114, 'Shelved map decision', 'closed', ['wayfinder:research'], ''),
  ],
  'sub-47': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-48': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-49': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-50': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-51': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-52': [
    issue(110, 'Closed map decision A', 'closed', ['wayfinder:research'], ''),
    issue(111, 'Closed map decision B', 'closed', ['wayfinder:grilling'], ''),
  ],
  'sub-53': [],
  'sub-54': [],
  'sub-55': [],
  'sub-56': [
    issue(90, 'Client ticket one', 'open', ['ready-for-agent'], ''),
    issue(91, 'Client ticket two', 'closed', ['ready-for-agent'], ''),
    issue(92, 'Client ticket three', 'open', ['ready-for-agent'], ''),
  ],
  'sub-70': [
    issue(71, 'Legacy ticket one', 'open', ['ready-for-agent'], ''),
    issue(72, 'Legacy ticket two', 'open', ['ready-for-agent'], ''),
  ],
  'sub-80': [
    issue(81, 'Own child one', 'open', ['ready-for-agent'], ''),
    issue(82, 'Own child two', 'closed', [], ''),
    issue(83, '【搁置】Own child three', 'open', [], ''),
  ],
  'sub-160': [
    issue(161, 'Closed shelved-spec ticket one', 'closed', [], ''),
    issue(162, 'Closed shelved-spec ticket two', 'closed', [], ''),
    issue(163, '【搁置】Only remaining ticket', 'open', [], ''),
  ],
  'sub-94': [
    issue(190, 'Closed spec ticket', 'closed', [], ''),
  ],
  'sub-99': [
    issue(100, 'External blocker one', 'open', [], ''),
    issue(102, 'Closed external blocker', 'closed', [], ''),
  ],
  'blocker-58': [
    issue(100, 'External blocker one', 'open', [], ''),
  ],
  'blocker-68': [],
  'blocker-71': [],
  'blocker-72': [],
  'blocker-81': [
    issue(101, 'External blocker two', 'open', [], ''),
  ],
  'blocker-83': [
    issue(81, 'Own child one', 'open', [], ''),
    issue(101, 'External blocker two', 'open', [], ''),
  ],
  'blocker-90': [],
  'blocker-92': [],
};

fs.writeFileSync(path(directory, 'issues.json'), JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(path(directory, `${name}.json`), JSON.stringify(value, null, 2));
}

function path(...parts) {
  return parts.join('/');
}
NODE

if [ ! -s "$FIXTURE/issues.json" ]; then
  printf 'FAIL fixture generation\n' >&2
  FAILED=$((FAILED + 1))
  summary
  exit "$FAILED"
fi

# The fake gh is one shared file, scripts/testing/fake-gh.sh, installed into
# this test's bin/ as `gh`. It serves the FIXTURE_DIR protocol from the
# fixtures below; the file's header documents the knobs.
cp "$ROOT/scripts/testing/fake-gh.sh" "$BIN/gh"
chmod +x "$BIN/gh"

# The fake orca lives outside PATH on purpose: pipeline-status.sh must reach
# Orca only through ISS_ORCA, never through an `orca` that happens to be on
# PATH. `terminal list` answers with the file FAKE_ORCA_TERMINALS names, or
# fails when FAKE_ORCA_FAIL is 1.
cat > "$ORCA_BIN/orca" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$ORCA_LOG"
case "${1:-} ${2:-}" in
  "terminal list")
    if [ "${FAKE_ORCA_FAIL:-0}" = 1 ]; then
      printf '%s\n' 'fake orca: offline' >&2
      exit 1
    fi
    cat "$FAKE_ORCA_TERMINALS"
    exit $?
    ;;
esac
printf 'fake orca: unexpected arguments: %s\n' "$*" >&2
exit 2
EOF
chmod +x "$ORCA_BIN/orca"

# Guard rail: this machine has a real `orca` on PATH. The one on the tests' PATH
# refuses every call, so a pipeline-status.sh that spawns orca itself fails here
# instead of quietly reading the real Orca.
cat > "$BIN/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ORCA_GUARD_LOG"
printf 'test-pipeline-status: orca on PATH was called instead of ISS_ORCA\n' >&2
exit 99
EOF
chmod +x "$BIN/orca"

git -C "$REPO" init --quiet
git -C "$REPO" config user.name 'Pipeline Status Test'
git -C "$REPO" config user.email 'pipeline-status-test@example.invalid'
git -C "$REPO" config commit.gpgsign false
printf '%s\n' 'test repository' > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit --quiet -m 'initial commit'
git -C "$REPO" branch spec-89
# A legacy spec-<n>-<suffix> branch only counts as taken while the main branch
# lacks its commits, so this one carries unlanded work of its own.
git -C "$REPO" checkout --quiet -b spec-80-old
printf '%s\n' 'legacy integration work' > "$REPO/legacy.txt"
git -C "$REPO" add legacy.txt
git -C "$REPO" commit --quiet -m 'legacy integration work'
git -C "$REPO" checkout --quiet -

ORDER_FIXTURE=$WORK/order-fixture
ORDER_REPO=$WORK/order-git-repo
mkdir -p "$ORDER_FIXTURE" "$ORDER_REPO" || exit 1

ORDER_FIXTURE=$ORDER_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.ORDER_FIXTURE;

function sub(total, completed = total) {
  return {total, completed, percent_completed: total ? Math.round(100 * completed / total) : 0};
}

function issue(number, title, state, labels, body, children = sub(0), extras = {}) {
  return Object.assign({
    number,
    title,
    state,
    labels: labels.map((name) => ({name})),
    body,
    sub_issues_summary: children,
    issue_dependencies_summary: {blocked_by: 0, total_blocked_by: 0, blocking: 0, total_blocking: 0},
    assignees: [],
  }, extras);
}

function spec(number, title, ticketCount) {
  return issue(number, title, 'open', [], '## Problem Statement\nOrder fixture.', sub(ticketCount, 0));
}

// Every execution Ticket of this fixture carries `ready-for-agent` (票 #86):
// an open Ticket without it is a Pending ticket, and a Spec whose open Tickets
// are all Pending is in no order (票 #91). The pending fixture below covers
// that; here every Spec must stay orderable.
function ticket(number, title) {
  return issue(number, title, 'open', ['ready-for-agent'], '');
}

const issues = [
  spec(300, 'Hub root', 2),
  ticket(301, 'Hub ticket one'),
  ticket(302, 'Hub ticket two'),
  spec(310, 'Downstream one', 1),
  ticket(311, 'Downstream one ticket'),
  spec(320, 'Downstream two', 1),
  ticket(321, 'Downstream two ticket'),
  spec(330, 'Partial dependency', 2),
  ticket(331, 'Blocked partial ticket'),
  ticket(332, 'Ready partial ticket'),
  spec(340, 'Complete dependency', 1),
  ticket(341, 'Fully blocked ticket'),
  spec(350, 'Cycle one', 1),
  ticket(351, 'Cycle one ticket'),
  spec(360, 'Cycle two', 1),
  ticket(361, 'Cycle two ticket'),
  spec(370, 'Running spec', 1),
  ticket(371, 'Running ticket'),
  spec(380, 'Interrupted spec', 1),
  ticket(381, 'Interrupted ticket'),
  spec(390, 'Tie-break spec', 1),
  ticket(391, 'Tie-break ticket'),
  issue(420, 'Spec-owned blocker root', 'open', [], '## Problem Statement\n实现票：#423。', sub(2, 0)),
  ticket(421, 'Spec-owned ticket one'),
  ticket(422, 'Spec-owned ticket two'),
  ticket(423, 'Referenced implementation'),
  spec(430, 'Blocked by spec issue', 1),
  ticket(431, 'Spec-issue dependency ticket'),
  spec(440, 'Blocked by implementation ref', 1),
  ticket(441, 'Implementation-ref dependency ticket'),
  issue(399, 'Loose external blocker', 'open', [], ''),
  issue(400, 'Needs tickets spec', 'open', [], '## Problem Statement\n实现票：#401。'),
  // A child of its own keeps #401 out of the loose-source rule (#83), so the
  // 实现票 line of #400 names no implementation and #400 still needs tickets.
  issue(401, 'Implementation ticket with children', 'open', [], '', sub(1, 1)),
  spec(410, 'Blocked by needs tickets', 1),
  ticket(411, 'Needs tickets dependency ticket'),
];

const responses = {
  'sub-300': [ticket(301, 'Hub ticket one'), ticket(302, 'Hub ticket two')],
  'sub-310': [ticket(311, 'Downstream one ticket')],
  'sub-320': [ticket(321, 'Downstream two ticket')],
  'sub-330': [
    ticket(331, 'Blocked partial ticket'),
    ticket(332, 'Ready partial ticket'),
  ],
  'sub-340': [ticket(341, 'Fully blocked ticket')],
  'sub-350': [ticket(351, 'Cycle one ticket')],
  'sub-360': [ticket(361, 'Cycle two ticket')],
  'sub-370': [ticket(371, 'Running ticket')],
  'sub-380': [ticket(381, 'Interrupted ticket')],
  'sub-390': [ticket(391, 'Tie-break ticket')],
  'sub-420': [
    ticket(421, 'Spec-owned ticket one'),
    ticket(422, 'Spec-owned ticket two'),
  ],
  'sub-430': [ticket(431, 'Spec-issue dependency ticket')],
  'sub-440': [ticket(441, 'Implementation-ref dependency ticket')],
  'sub-410': [ticket(411, 'Needs tickets dependency ticket')],
  'blocker-301': [],
  'blocker-302': [],
  'blocker-311': [issue(301, 'Hub ticket one', 'open', [], '')],
  'blocker-321': [issue(302, 'Hub ticket two', 'open', [], '')],
  'blocker-331': [
    issue(381, 'Interrupted ticket', 'open', [], ''),
    issue(399, 'Loose external blocker', 'open', [], ''),
  ],
  'blocker-332': [],
  'blocker-341': [issue(371, 'Running ticket', 'open', [], '')],
  'blocker-351': [issue(361, 'Cycle two ticket', 'open', [], '')],
  'blocker-361': [issue(351, 'Cycle one ticket', 'open', [], '')],
  'blocker-371': [],
  'blocker-381': [],
  'blocker-391': [],
  'blocker-421': [],
  'blocker-422': [],
  'blocker-431': [issue(420, 'Spec-owned blocker root', 'open', [], '## Problem Statement\n实现票：#423。', sub(2, 0))],
  'blocker-441': [issue(423, 'Referenced implementation', 'open', [], '')],
  'blocker-411': [issue(401, 'Implementation ticket with children', 'open', [], '', sub(1, 1))],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

EMPTY_FIXTURE=$WORK/empty-wave-fixture
EMPTY_REPO=$WORK/empty-wave-git-repo
mkdir -p "$EMPTY_FIXTURE" "$EMPTY_REPO" || exit 1

EMPTY_FIXTURE=$EMPTY_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.EMPTY_FIXTURE;

function sub(total, completed = total) {
  return {total, completed, percent_completed: total ? Math.round(100 * completed / total) : 0};
}

function issue(number, title, state, labels, body, children = sub(0)) {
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

const issues = [
  issue(500, 'Running blocker spec', 'open', [], '## Problem Statement\nEmpty-wave fixture.', sub(1, 0)),
  issue(501, 'Running blocker ticket', 'open', ['ready-for-agent'], ''),
  issue(510, 'Idle blocked spec', 'open', [], '## Problem Statement\nEmpty-wave fixture.', sub(1, 0)),
  issue(511, 'Idle blocked ticket', 'open', ['ready-for-agent'], ''),
];
const responses = {
  'sub-500': [issues[1]],
  'sub-510': [issues[3]],
  'blocker-501': [],
  'blocker-511': [issues[0]],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

cat > "$BIN/order-lstart" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  777) printf '%s\n' 'fake alive' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$BIN/order-lstart"

cat > "$BIN/order-lstart-all" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  777) printf '%s\n' 'fake alive' ;;
  778) printf '%s\n' 'dead holder' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$BIN/order-lstart-all"

git -C "$ORDER_REPO" init --quiet
git -C "$ORDER_REPO" config user.name 'Pipeline Status Order Test'
git -C "$ORDER_REPO" config user.email 'pipeline-status-order-test@example.invalid'
git -C "$ORDER_REPO" config commit.gpgsign false
printf '%s\n' 'order repository' > "$ORDER_REPO/README.md"
git -C "$ORDER_REPO" add README.md
git -C "$ORDER_REPO" commit --quiet -m 'initial commit'
git -C "$ORDER_REPO" branch spec-370
git -C "$ORDER_REPO" branch spec-380
ORDER_RESUME_WORKTREE=$ORDER_REPO/spec-380-worktree
# The worktree is registered in the native spelling (票 #291): git stores and
# prints whatever absolute form it is handed, so the fixture hands git the
# form platform_native_path names (cygpath-resolved under Git Bash, where an
# MSYS /tmp/... spelling would be interpreted against whatever root the
# receiving program picks). The check below reads git's own porcelain instead
# of re-deriving the path through an environment variable (票 #302 平台 CI
# fix r1).
ORDER_RESUME_WORKTREE_NATIVE=$(platform_native_path "$ORDER_RESUME_WORKTREE")
export ORDER_RESUME_WORKTREE_NATIVE
git -C "$ORDER_REPO" worktree add --quiet "$ORDER_RESUME_WORKTREE_NATIVE" spec-380
mkdir -p "$ORDER_REPO/.git/implement-spec-split/claims"
printf '%s\n' '{"spec":370,"branch":"spec-370","worktree":"/tmp/order-370","pid":777,"pid_start":"fake alive","claimed_at":"2026-11-12T09:00:00+08:00"}' \
  > "$ORDER_REPO/.git/implement-spec-split/claims/spec-370.json"
printf '%s\n' '{"spec":380,"branch":"spec-380","worktree":"/tmp/order-380","pid":778,"pid_start":"dead holder","claimed_at":"2026-11-12T09:05:00+08:00"}' \
  > "$ORDER_REPO/.git/implement-spec-split/claims/spec-380.json"

WAVE_REPO=$WORK/workers-git-repo
mkdir -p "$WAVE_REPO"
git -C "$WAVE_REPO" init --quiet
git -C "$WAVE_REPO" config user.name 'Pipeline Status Workers Test'
git -C "$WAVE_REPO" config user.email 'pipeline-status-workers-test@example.invalid'
git -C "$WAVE_REPO" config commit.gpgsign false
printf '%s\n' 'workers repository' > "$WAVE_REPO/README.md"
git -C "$WAVE_REPO" add README.md
git -C "$WAVE_REPO" commit --quiet -m 'initial commit'

git -C "$EMPTY_REPO" init --quiet
git -C "$EMPTY_REPO" config user.name 'Pipeline Status Empty Wave Test'
git -C "$EMPTY_REPO" config user.email 'pipeline-status-empty-wave-test@example.invalid'
git -C "$EMPTY_REPO" config commit.gpgsign false
printf '%s\n' 'empty wave repository' > "$EMPTY_REPO/README.md"
git -C "$EMPTY_REPO" add README.md
git -C "$EMPTY_REPO" commit --quiet -m 'initial commit'
git -C "$EMPTY_REPO" branch spec-500
mkdir -p "$EMPTY_REPO/.git/implement-spec-split/claims"
printf '%s\n' '{"spec":500,"branch":"spec-500","worktree":"/tmp/order-500","pid":777,"pid_start":"fake alive","claimed_at":"2026-11-12T09:10:00+08:00"}' \
  > "$EMPTY_REPO/.git/implement-spec-split/claims/spec-500.json"

LEFTOVER_FIXTURE=$WORK/leftover-fixture
LEFTOVER_REPO=$WORK/leftover-git-repo
mkdir -p "$LEFTOVER_FIXTURE" "$LEFTOVER_REPO" || exit 1

LEFTOVER_FIXTURE=$LEFTOVER_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.LEFTOVER_FIXTURE;

function sub(total, completed = total) {
  return {total, completed, percent_completed: total ? Math.round(100 * completed / total) : 0};
}

function issue(number, title, state, labels, body, children = sub(0), extras = {}) {
  return Object.assign({
    number,
    title,
    state,
    labels: labels.map((name) => ({name})),
    body,
    sub_issues_summary: children,
    issue_dependencies_summary: {blocked_by: 0, total_blocked_by: 0, blocking: 0, total_blocking: 0},
    assignees: [],
  }, extras);
}

function spec(number, title) {
  return issue(number, title, 'open', [], '## Problem Statement\nLeftover fixture.', sub(1, 0));
}

const issues = [
  spec(600, 'Merged leftover spec'),
  issue(601, 'Merged leftover ticket', 'open', ['ready-for-agent'], ''),
  spec(610, 'Unmerged leftover spec'),
  issue(611, 'Unmerged leftover ticket', 'open', ['ready-for-agent'], ''),
  spec(620, 'Mixed leftover spec'),
  issue(621, 'Mixed leftover ticket', 'open', ['ready-for-agent'], ''),
  spec(630, 'Landed exact branch spec'),
  issue(631, 'Landed exact branch ticket', 'open', ['ready-for-agent'], ''),
];

const responses = {
  'sub-600': [issues[1]],
  'sub-610': [issues[3]],
  'sub-620': [issues[5]],
  'sub-630': [issues[7]],
  'blocker-601': [issues[3]],
  'blocker-611': [],
  'blocker-621': [],
  'blocker-631': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

git -C "$LEFTOVER_REPO" init --quiet -b main
git -C "$LEFTOVER_REPO" config user.name 'Pipeline Status Leftover Test'
git -C "$LEFTOVER_REPO" config user.email 'pipeline-status-leftover-test@example.invalid'
git -C "$LEFTOVER_REPO" config commit.gpgsign false
printf '%s\n' 'leftover repository' > "$LEFTOVER_REPO/README.md"
git -C "$LEFTOVER_REPO" add README.md
git -C "$LEFTOVER_REPO" commit --quiet -m 'initial commit'
leftover_branch() {
  git -C "$LEFTOVER_REPO" checkout --quiet -b "$1" main
  printf '%s\n' "$1 work" > "$LEFTOVER_REPO/$1.txt"
  git -C "$LEFTOVER_REPO" add "$1.txt"
  git -C "$LEFTOVER_REPO" commit --quiet -m "$1 work"
  git -C "$LEFTOVER_REPO" checkout --quiet main
}
leftover_land() {
  git -C "$LEFTOVER_REPO" merge --quiet --no-ff -m "merge $1" "$1"
}
# Ticket branches stay behind after their work lands. #600 has only landed ones,
# no spec-600 and no claim, so nothing is in flight; #610 and #620 hold unlanded
# ticket work (#620's landed branch sorts first) and #630 the landed exact
# integration branch.
leftover_branch spec-600-t1
leftover_land spec-600-t1
leftover_branch spec-600-t2
leftover_land spec-600-t2
leftover_branch spec-610-t1
leftover_branch spec-620-t1
leftover_land spec-620-t1
leftover_branch spec-620-t2
leftover_branch spec-630
leftover_land spec-630

# Live Orca terminals for orphan-claim checks: #118 is named by an agent in this
# repository; #119 only by an agent in another repository; "#1150" must not
# count as #115; a plain shell and a disconnected agent naming #115 do not count.
REPO_REAL=$(cd "$REPO" && pwd -P)
cat > "$WORK/orca-terminals.json" <<JSON
{"ok": true, "result": {"terminals": [
  {"worktreePath": "$(platform_native_path "$REPO_REAL")", "title": "/wayfinder 21 #118", "preview": "", "connected": true, "orphaned": false, "agentIdentity": "claude"},
  {"worktreePath": "/elsewhere/other-repo", "title": "#119 task", "preview": "", "connected": true, "orphaned": false, "agentIdentity": "claude"},
  {"worktreePath": "$(platform_native_path "$REPO_REAL")", "title": "spec #1150", "preview": "", "connected": true, "orphaned": false, "agentIdentity": "codex"},
  {"worktreePath": "$(platform_native_path "$REPO_REAL")", "title": "#115 shell", "preview": "", "connected": true, "orphaned": false},
  {"worktreePath": "$(platform_native_path "$REPO_REAL")", "title": "#115 gone", "preview": "", "connected": false, "orphaned": false, "agentIdentity": "claude"}
]}}
JSON
printf '%s\n' 'not json' > "$WORK/orca-broken.json"
ORCA_TERMINALS=$WORK/orca-terminals.json

ORCA_LOG=$WORK/orca.log
ORCA_GUARD_LOG=$WORK/orca-guard.log
: > "$ORCA_GUARD_LOG"

run_status() {
  cwd=$1
  output=$2
  shift 2
  status_env=(
    FIXTURE_DIR="$FIXTURE"
    PATH="$BIN:$PATH"
    PIPELINE_STATUS_NOW=2026-11-15T12:00:00Z
    ISS_ORCA="$ORCA_BIN/orca"
    ORCA_LOG="$ORCA_LOG" ORCA_GUARD_LOG="$ORCA_GUARD_LOG"
    FAKE_ORCA_TERMINALS="$ORCA_TERMINALS"
  )
  # By default the script reads the terminal list from the fixture file. A case
  # that sets ORCA_FIXTURE_UNSET=1 leaves that seam alone, so the script asks
  # Orca itself, through the library, and the fake answers with the same file.
  if [ "${ORCA_FIXTURE_UNSET:-0}" != 1 ]; then
    status_env+=("PIPELINE_STATUS_ORCA_TERMINALS_JSON=$ORCA_TERMINALS")
  fi
  (
    cd "$cwd" || exit 125
    env "${status_env[@]}" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_status "$REPO" "$WORK/main.out"
expect_exit 0 "fixture scan succeeds"
expect_without '开发顺序' 'without --order keeps pipeline output' "$WORK/main.out"
expect_has '- #89 1/3' 'independent spec uses implementation children and spec number' "$WORK/main.out"
expect_without '- #56 ' 'map implementation parent is not also a legacy spec' "$WORK/main.out"
expect_has '已接手（分支 spec-89，最后提交 ' 'exact integration branch is taken' "$WORK/main.out"
expect_has '#80 1/3' 'spec with own children has ticket progress' "$WORK/main.out"
expect_has '已接手（分支 spec-80-old，最后提交 ' 'legacy integration branch is taken' "$WORK/main.out"
expect_has '；被卡住：#101' 'external open blockers mark a spec blocked' "$WORK/main.out"
expect_has '#88 0/1' 'single-ticket spec is implementable' "$WORK/main.out"
expect_has '；被卡住：#100' 'single-ticket spec blocker is reported' "$WORK/main.out"
expect_has '#70 0/2' 'legacy parent shape is implementable' "$WORK/main.out"
expect_has '#93 Spec without tickets → to-tickets' 'spec without tickets needs to-tickets' "$WORK/main.out"
expect_without '#93 0/0' 'unticketed spec is not implementable yet' "$WORK/main.out"
expect_has '地图 #22 Client map' 'missing specs are grouped by map' "$WORK/main.out"
expect_has '#57 Missing client spec → to-spec' 'unreferenced map implementation needs to-spec' "$WORK/main.out"
expect_has '地图 #31 Server map' 'second map group is shown' "$WORK/main.out"
expect_has '#21 Exploration map' 'map with open decisions needs wayfinder' "$WORK/main.out"
expect_has '地图缺规格' 'map specs section is shown by default' "$WORK/main.out"
expect_has '- #41 Map needing a spec → to-spec' 'map with only closed decisions needs a spec' "$WORK/main.out"
expect_has '地图迷雾待毕业' 'map fog section is shown by default' "$WORK/main.out"
expect_has '- #47 Fog map with comments only → to-spec' 'comment-only map fog is empty' "$WORK/main.out"
expect_has '- #48 Fog map saying none → to-spec' 'none placeholder map fog is empty' "$WORK/main.out"
expect_has '- #49 Fog map saying listed none → to-spec' 'listed none placeholder map fog is empty' "$WORK/main.out"
expect_has '- #50 Fog map without section → to-spec' 'missing fog section is empty' "$WORK/main.out"
expect_has '- #51 Map with real fog → /find-next --batch 51' 'map with real fog needs graduation' "$WORK/main.out"
expect_has '- #52 Map with fog beside comments → /find-next --batch 52' 'mixed comments and fog count as fog' "$WORK/main.out"
expect_section_without '地图缺规格' '#51 ' 'foggy map does not become a map-level spec' "$WORK/main.out"
expect_section_without '地图迷雾待毕业' '#47 ' 'comment-only fog map is not a fog candidate' "$WORK/main.out"
expect_section_without '地图缺规格' '#42 ' 'source-map reference covers whole map' "$WORK/main.out"
expect_section_without '地图缺规格' '#43 ' 'map reference covers whole map' "$WORK/main.out"
expect_has '#44 Map with open decision' 'map with an open decision stays in exploring' "$WORK/main.out"
expect_section_without '地图缺规格' '#44 ' 'open decision prevents a map-level spec' "$WORK/main.out"
expect_has '地图 #45 Map with open implementation' 'map with open implementation still uses missing' "$WORK/main.out"
expect_section_without '地图缺规格' '#45 ' 'open implementation prevents a map-level spec' "$WORK/main.out"
expect_section_without '地图缺规格' '#46 ' 'shelved map is not a spec candidate' "$WORK/main.out"

expect_without '#66 Implementation covered by closed spec → to-spec' 'closed spec coverage removes implementation from missing specs' "$WORK/main.out"
expect_has '#67 Implementation mentioned outside spec ticket line → to-spec' 'incidental map reference does not cover implementation' "$WORK/main.out"
expect_has '#69 Implementation mentioned before spec ticket phrase → to-spec' 'earlier reference on implementation line does not cover implementation' "$WORK/main.out"
expect_has '#96 Implementation narrated without separator → to-spec' 'implementation separator is required' "$WORK/main.out"
expect_without '#68 Implementation referenced with connector → to-spec' 'implementation ticket connector is recognized' "$WORK/main.out"
expect_has '#95 0/1' 'spec with connector reference is implementable' "$WORK/main.out"
expect_without '- #94 0/1 ' 'closed spec is not listed as implementable' "$WORK/main.out"
expect_without '#94 Closed single-ticket spec → to-tickets' 'closed spec is not listed as needing tickets' "$WORK/main.out"
expect_has '[票：#81 #82 #83(搁置)]' 'mixed spec marks shelved execution ticket' "$WORK/main.out"
expect_without '- #160 ' 'spec with only shelved open tickets is not implementable' "$WORK/main.out"

expect_without '状态没收尾' 'default output omits hygiene section' "$WORK/main.out"
expect_without '散票' 'default output omits loose-issue section' "$WORK/main.out"
expect_without '  - #24 [wayfinder:grilling]' 'default output omits decision tickets' "$WORK/main.out"
expect_without '空地图（待 /wayfinder 画图）' 'default output omits empty maps' "$WORK/main.out"
expect_without '认领后不动（>3 天）' 'default output omits stale claims' "$WORK/main.out"

run_status "$REPO" "$WORK/all.out" --all
expect_exit 0 "all fixture scan succeeds"
expect_has '- 规格 #99 Closed spec with unfinished children 已关闭，执行票还开着：#100 → 核对后关票' 'closed spec lists only open execution tickets' "$WORK/all.out"
expect_without '#102' 'closed execution ticket is not listed as unfinished' "$WORK/all.out"
expect_has '- 实现票 #66 Implementation covered by closed spec 的规格 #94 已关闭，票还开着 → 核对后关票' 'open implementation covered only by closed spec needs cleanup' "$WORK/all.out"
expect_has '- #121 [bug] Loose bug issue' 'labeled loose issue is formatted' "$WORK/all.out"
expect_has '- #122 Loose unlabeled issue' 'unlabeled loose issue is formatted' "$WORK/all.out"
expect_has '- #123 [needs-triage] Graduated fog ticket（来自地图 #22；时机：Claude Code 适配器跑通、真实使用一段时间后再开。）' \
  'loose issue includes source map and timing' "$WORK/all.out"
expect_has '- 规格 #160 Spec with only a shelved ticket：未关执行票只剩搁置票 #163，可关闭规格（核对后由用户确认）' \
  'shelved-only spec is hygiene rather than implementable' "$WORK/all.out"
expect_section_without '散票' '#57 ' 'map child is not loose' "$WORK/all.out"
expect_section_without '散票' '#81 ' 'spec child is not loose' "$WORK/all.out"
expect_section_without '散票' '#80 ' 'spec itself is not loose' "$WORK/all.out"
expect_section_without '散票' '#70 ' 'legacy parent is not loose' "$WORK/all.out"
expect_section_without '散票' '#71 ' 'legacy child is not loose' "$WORK/all.out"
expect_has '  - #24 [wayfinder:grilling] Open grilling decision（有未关阻塞）（已认领：allan）' 'decision ticket state is rendered' "$WORK/all.out"
expect_has '- #41 Map needing a spec → to-spec' 'all output includes map-level spec candidate' "$WORK/all.out"
expect_has '空地图（待 /wayfinder 画图）' 'all output includes empty-map heading' "$WORK/all.out"
expect_has '- #53 Empty map → /wayfinder 53' 'open childless map needs charting' "$WORK/all.out"
expect_section_without '空地图（待 /wayfinder 画图）' '#54 ' 'closed empty map is not listed' "$WORK/all.out"
expect_section_without '空地图（待 /wayfinder 画图）' '#55 ' 'shelved empty map is not listed' "$WORK/all.out"
expect_has '认领后不动（>3 天）' 'all output includes stale-claim heading' "$WORK/all.out"
expect_has '- #24 [wayfinder:grilling] Open grilling decision（地图 #21，已认领：allan，更新于 2026-11-12T11:59:59Z）' 'older claimed decision is stale' "$WORK/all.out"
expect_has '- #116 [wayfinder:research] Stale claimed decision（地图 #21，已认领：codex，更新于 2026-11-10T12:00:00Z）' 'multi-day claimed decision is stale' "$WORK/all.out"
expect_section_without '认领后不动（>3 天）' '#115 ' 'claim at exact three-day cutoff is not stale' "$WORK/all.out"
expect_section_without '认领后不动（>3 天）' '#117 ' 'unclaimed decision is not stale' "$WORK/all.out"
expect_has '认领但没有活会话' 'all output includes orphan-claim heading' "$WORK/all.out"
expect_has '- #115 [wayfinder:grilling] Claim exactly at cutoff（地图 #21，已认领：allan，更新于 2026-11-12T12:00:00Z，Orca 里没有提到它的活会话）' \
  'fresh claim named only by #1150, a shell and a disconnected agent is orphaned' "$WORK/all.out"
expect_has '- #119 [wayfinder:task] Fresh claim watched elsewhere（地图 #21' 'claim named only in another repository is orphaned' "$WORK/all.out"
expect_section_without '认领但没有活会话' '#118 ' 'claim named by a live local agent is not orphaned' "$WORK/all.out"
expect_section_without '认领但没有活会话' '#116 ' 'stale claim is not repeated as orphaned' "$WORK/all.out"
expect_section_without '认领但没有活会话' '#117 ' 'unclaimed decision is not orphaned' "$WORK/all.out"
expect_without '认领但没有活会话' 'default output omits orphan claims' "$WORK/main.out"

ORCA_TERMINALS=$WORK/orca-broken.json
run_status "$REPO" "$WORK/all-no-orca.out" --all
ORCA_TERMINALS=$WORK/orca-terminals.json
expect_exit 0 "scan succeeds when Orca output is unusable"
expect_has '（Orca 不可用，未判断）' 'unusable Orca leaves orphan claims unchecked' "$WORK/all-no-orca.out"
expect_has '- #116 [wayfinder:research] Stale claimed decision' 'stale claims still listed without Orca' "$WORK/all-no-orca.out"

# Without the fixture file the script asks Orca itself. Orca is reached through
# scripts/lib-orca.sh: the program ISS_ORCA names gets `terminal list --json`
# and nothing else, and the orca on PATH is never touched.
ORCA_FIXTURE_UNSET=1
export ORCA_FIXTURE_UNSET
: > "$ORCA_LOG"
run_status "$REPO" "$WORK/all-orca.out" --all
expect_exit 0 "all fixture scan succeeds with Orca asked for the terminals"
expect_has '- #115 [wayfinder:grilling] Claim exactly at cutoff（地图 #21，已认领：allan，更新于 2026-11-12T12:00:00Z，Orca 里没有提到它的活会话）' \
  'terminals from Orca orphan a claim no live agent names' "$WORK/all-orca.out"
expect_has '- #119 [wayfinder:task] Fresh claim watched elsewhere（地图 #21' \
  'terminals from Orca orphan a claim named only in another repository' "$WORK/all-orca.out"
expect_section_without '认领但没有活会话' '#118 ' \
  'terminals from Orca keep a claim named by a live local agent' "$WORK/all-orca.out"
expect_section_without '认领但没有活会话' '（Orca 不可用' \
  'an Orca asked through the library counts as available' "$WORK/all-orca.out"
if [ "$(cat "$ORCA_LOG")" = 'terminal list --json' ]; then
  record PASS 'the program ISS_ORCA names gets terminal list --json, once'
else
  record FAIL 'the program ISS_ORCA names gets terminal list --json, once' \
    "got [$(tr '\n' '|' < "$ORCA_LOG")]"
fi
if [ -s "$ORCA_GUARD_LOG" ]; then
  record FAIL 'Orca is never the orca on PATH' "$(cat "$ORCA_GUARD_LOG")"
else
  record PASS 'Orca is never the orca on PATH'
fi

FAKE_ORCA_FAIL=1
export FAKE_ORCA_FAIL
: > "$ORCA_LOG"
run_status "$REPO" "$WORK/all-orca-down.out" --all
unset FAKE_ORCA_FAIL
expect_exit 0 "scan succeeds when the Orca call fails"
expect_has '（Orca 不可用，未判断）' 'a failing Orca leaves orphan claims unchecked' "$WORK/all-orca-down.out"
expect_has '- #116 [wayfinder:research] Stale claimed decision' \
  'stale claims still listed when the Orca call fails' "$WORK/all-orca-down.out"
expect_has 'terminal list --json' 'the failing Orca was asked' "$ORCA_LOG"

ORCA_TERMINALS=$WORK/orca-broken.json
run_status "$REPO" "$WORK/all-orca-broken.out" --all
ORCA_TERMINALS=$WORK/orca-terminals.json
expect_exit 0 "scan succeeds when what Orca prints is unusable"
expect_has '（Orca 不可用，未判断）' 'unusable Orca output leaves orphan claims unchecked' \
  "$WORK/all-orca-broken.out"

# The default output has no orphan-claim section, so Orca is not asked at all.
: > "$ORCA_LOG"
run_status "$REPO" "$WORK/main-orca.out"
if [ -s "$ORCA_LOG" ]; then
  record FAIL 'without --all Orca is not asked for terminals' "$(cat "$ORCA_LOG")"
else
  record PASS 'without --all Orca is not asked for terminals'
fi
unset ORCA_FIXTURE_UNSET

run_status "$REPO" "$WORK/order-shelved.out" --order --parallel 20 --cmd-suffix ''
expect_exit 0 "development order excludes shelved-only spec"
expect_without '#160' 'shelved-only spec is absent from order' "$WORK/order-shelved.out"

run_status "$REPO" "$WORK/order-shelved.json" --order --parallel 20 --json
expect_exit 0 "development-order JSON excludes shelved-only spec"
node - "$WORK/order-shelved.json" > "$WORK/order-shelved-check.txt" <<'NODE'
const fs = require('fs');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const numbers = [
  ...plan.resume.map((item) => item.spec),
  ...plan.active.map((item) => item.spec),
  ...plan.wave1.map((item) => item.spec),
  ...plan.later.map((item) => item.spec),
];
if (numbers.includes(160)) throw new Error('shelved-only spec entered the order');
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON has no shelved-only spec entries"

mkdir -p "$REPO/.git/implement-spec-split/claims"
printf '%s\n' '{"spec":88,"worktree":null,"handoff":"fresh","handoff_until_epoch":9999999999}' \
  > "$REPO/.git/implement-spec-split/claims/spec-88.json"
printf '%s\n' '{"spec":95,"worktree":null,"handoff":"fresh","handoff_until_epoch":1794743900}' \
  > "$REPO/.git/implement-spec-split/claims/spec-95.json"

run_status "$REPO" "$WORK/graph.json" --graph
expect_exit 0 "graph scan succeeds"
run_status "$REPO" "$WORK/graph-order.json" --order --json
expect_exit 0 "order JSON for graph comparison succeeds"
expect_without 'next_wave' 'plain order JSON is unchanged by --graph' "$WORK/graph-order.json"
node - "$WORK/graph.json" "$WORK/graph-order.json" > "$WORK/graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const order = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'));
// Expected values are hand-counted from the fixture, not recomputed.
assert.deepStrictEqual(graph.counts.maps, {
  total: 18, closed: 3, shelved: 2, empty: 1, exploring: 2, fog_pending: 2, unconverted: 5,
});
assert.deepStrictEqual(graph.counts.specs, {
  total: 13, landed: 4, needs_tickets: 3, ready: 2, running: 1, interrupted: 2, shelved: 1,
  pending: 0,
});
assert.deepStrictEqual(graph.counts.tickets, {total: 24, closed: 6});
const map = (n) => graph.maps.find((item) => item.number === n);
const spec = (n) => graph.specs.find((item) => item.number === n);
assert.strictEqual(map(22).status, 'closed');
assert.strictEqual(map(46).status, 'shelved');
assert.strictEqual(map(51).status, 'fog_pending');
assert.strictEqual(map(51).has_fog, true);
assert.strictEqual(map(44).status, 'exploring');
assert.strictEqual(map(41).status, 'unconverted');
assert.strictEqual(map(42).status, 'converted');
assert.deepStrictEqual(map(42).spec_numbers, [140]);
assert.deepStrictEqual(map(46).spec_numbers, [195]);
assert.deepStrictEqual(map(22).tickets.map((t) => t.number), [57, 58, 59]);
assert.strictEqual(map(21).decisions_open, 6);
assert.strictEqual(spec(140).map, 42);
assert.strictEqual(spec(140).status, 'landed');
assert.strictEqual(spec(195).map, 46);
assert.strictEqual(spec(89).map, null);
assert.strictEqual(spec(89).status, 'interrupted');
assert.strictEqual(spec(89).claim.branch, 'spec-89');
assert.strictEqual(spec(88).status, 'running');
assert.strictEqual(spec(88).claim.state, 'reserved');
assert.strictEqual(spec(93).status, 'needs_tickets');
assert.strictEqual(spec(93).has_tickets, false);
assert.strictEqual(spec(93).claim, null);
assert.strictEqual(spec(88).claim.branch, 'spec-88');
assert.strictEqual(spec(95).status, 'ready');
assert.strictEqual(spec(95).claim.state, 'idle');
assert.notStrictEqual(spec(95).claim.state, 'reserved');
// A single-ticket Spec whose Ticket is a map implementation ticket (#58 of map
// #22, and #68 likewise) is an execution Ticket: the same `addTickets` path
// that flags a loose source leaves it unflagged.
assert.deepStrictEqual(spec(88).tickets.map((t) => [t.number, t.source]), [[58, false]]);
assert.deepStrictEqual(spec(95).tickets.map((t) => [t.number, t.source]), [[68, false]]);
assert.strictEqual(spec(160).status, 'shelved');
assert.strictEqual(spec(94).status, 'landed');
assert.deepStrictEqual(spec(94).tickets.map((t) => [t.number, t.state]), [[190, 'closed']]);
assert.deepStrictEqual(spec(99).tickets.map((t) => t.number), [100, 102]);
assert.deepStrictEqual(spec(89).tickets.map((t) => t.number), [90, 91, 92]);
assert.strictEqual(spec(89).tickets_closed, 1);
assert.strictEqual(spec(70).kind, 'legacy');
assert.deepStrictEqual(graph.loose_specs, [70, 80, 88, 89, 93, 94, 95, 97, 99, 160]);
assert.deepStrictEqual(graph.next_wave, order);
NODE
RUN_EXIT=$?
expect_exit 0 "graph counts, relations and wave 1 match hand-counted fixture"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/graph-check.txt"
rm -f "$REPO/.git/implement-spec-split/claims/spec-88.json" \
  "$REPO/.git/implement-spec-split/claims/spec-95.json"

# A deterministic payload past the 128KiB pipe buffer, built from hand-written
# issues so its size cannot drift with the main fixture (票 #232, 票 #231 审查
# r2). Six open Specs, each with sixty closed Tickets; closed Tickets keep the
# blocker endpoint out of the run. The graph writes each Ticket title into its
# Spec, so it crosses the buffer on Tickets alone; order JSON, the order text and
# the default render carry only the Spec title, so each Spec title is padded to
# ~28KiB to push those three past the buffer too. Capturing any of the four via
# command substitution then exercises the truncated-tail bug when the producer
# exits before its async pipe writes drain.
BIG_FIXTURE=$WORK/big-graph/fixture
mkdir -p "$BIG_FIXTURE" || exit 1
BIG_FIXTURE="$BIG_FIXTURE" node > /dev/null <<'NODE'
const fs = require('fs');
const path = require('path');
const directory = process.env.BIG_FIXTURE;
const SPEC_COUNT = 6;
const TICKETS_PER_SPEC = 60;
const PAD = 'x'.repeat(320);
// The three outputs that name only the Spec title need the Spec titles alone to
// cross the pipe buffer: 6 × 28KiB = 168KiB, comfortably over 128KiB.
const SPEC_PAD = 'y'.repeat(28000);
const issues = [];
function summary(total, completed) {
  return {total, completed, percent_completed: total ? Math.round(100 * completed / total) : 0};
}
for (let specIndex = 0; specIndex < SPEC_COUNT; specIndex += 1) {
  const specNumber = 5000 + specIndex * 1000;
  const ticketNumbers = [];
  for (let ticketIndex = 0; ticketIndex < TICKETS_PER_SPEC; ticketIndex += 1) {
    const number = specNumber + 1 + ticketIndex;
    const title = `Ticket ${number} ${PAD}`;
    ticketNumbers.push(number);
    issues.push({
      number, title, state: 'closed', body: '', labels: [],
      sub_issues_summary: summary(0, 0),
    });
  }
  issues.push({
    number: specNumber,
    title: `Large spec ${specNumber} ${SPEC_PAD}`,
    state: 'open',
    body: '## Problem Statement\n\nlarge graph payload fixture\n',
    labels: [],
    sub_issues_summary: summary(ticketNumbers.length, ticketNumbers.length),
  });
  fs.writeFileSync(path.join(directory, `sub-${specNumber}.json`), JSON.stringify(
    ticketNumbers.map((number) => ({
      number, title: `Ticket ${number} ${PAD}`, state: 'closed', labels: [],
    })),
    null,
    2,
  ));
}
fs.writeFileSync(path.join(directory, 'issues.json'), JSON.stringify(issues, null, 2));
NODE

run_big_capture() {
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$BIG_FIXTURE" PATH="$BIN:$PATH" \
      PIPELINE_STATUS_NOW=2026-11-15T12:00:00Z \
      ISS_ORCA="$ORCA_BIN/orca" ORCA_LOG="$ORCA_LOG" ORCA_GUARD_LOG="$ORCA_GUARD_LOG" \
      FAKE_ORCA_TERMINALS="$ORCA_TERMINALS" \
      PIPELINE_STATUS_ORCA_TERMINALS_JSON="$ORCA_TERMINALS" \
      bash "$SCRIPT" --repo test/repo "$@"
  )
}

run_big() {
  big_output=$1
  shift
  run_big_capture "$@" > "$big_output" 2> "${big_output}.err"
  RUN_EXIT=$?
}

# The redirected output is the reference: a file write is synchronous, so it is
# complete. The command substitution capture is what release.sh, completion
# report and launch-wave do; shell semantics strip trailing newlines, so only
# those are trimmed before the byte comparison. The output-specific shape check
# stays at each call site (票 #231 审查 r2).
expect_big_payload() { # name file
  local name=$1 file=$2 bytes
  bytes=$(wc -c < "$file" | tr -d ' ')
  if [ "$bytes" -ge 131072 ]; then
    record PASS "$name ($bytes bytes)"
  else
    record FAIL "$name" "only $bytes bytes"
  fi
}

expect_capture_matches_redirect() { # tag name captured-file redirected-file
  local tag=$1 name=$2
  node - "$3" "$4" > "$WORK/$tag-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
assert.strictEqual(
  fs.readFileSync(process.argv[3], 'utf8').replace(/\n+$/, ''),
  fs.readFileSync(process.argv[2], 'utf8'),
  'command substitution captures the redirected bytes minus trailing newlines');
NODE
  RUN_EXIT=$?
  expect_exit 0 "$name"
  [ "$RUN_EXIT" -eq 0 ] || cat "$WORK/$tag-check.txt"
}

run_big "$WORK/big-graph-file.json" --graph
expect_exit 0 "large graph scan succeeds"
expect_big_payload "large graph payload reaches 128KiB" "$WORK/big-graph-file.json"
BIG_GRAPH_CMD=$(run_big_capture --graph 2> "$WORK/big-graph-cmd.err")
RUN_EXIT=$?
expect_exit 0 "large graph command substitution succeeds"
printf '%s' "$BIG_GRAPH_CMD" > "$WORK/big-graph-cmd.json"
node - "$WORK/big-graph-cmd.json" > "$WORK/big-graph-shape.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
assert.ok(Array.isArray(graph.specs) && graph.specs.length > 0, 'graph carries specs');
assert.strictEqual(graph.specs.reduce((sum, spec) => sum + spec.tickets.length, 0), 360,
  'graph carries every Ticket');
NODE
RUN_EXIT=$?
expect_exit 0 "large graph carries every spec and Ticket"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/big-graph-shape.txt"
expect_capture_matches_redirect big-graph \
  "large graph survives command substitution byte for byte" \
  "$WORK/big-graph-cmd.json" "$WORK/big-graph-file.json"

run_big "$WORK/big-order-file.json" --order --json
expect_exit 0 "large order JSON file output succeeds"
expect_big_payload "large order JSON payload reaches 128KiB" "$WORK/big-order-file.json"
BIG_ORDER_CMD=$(run_big_capture --order --json 2> "$WORK/big-order-cmd.err")
RUN_EXIT=$?
expect_exit 0 "large order JSON command substitution succeeds"
printf '%s' "$BIG_ORDER_CMD" > "$WORK/big-order-cmd.json"
node - "$WORK/big-order-cmd.json" > "$WORK/big-order-shape.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
assert.ok(Array.isArray(plan.wave1), 'order JSON carries wave 1');
NODE
RUN_EXIT=$?
expect_exit 0 "large order JSON carries wave 1"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/big-order-shape.txt"
expect_capture_matches_redirect big-order \
  "large order JSON survives command substitution" \
  "$WORK/big-order-cmd.json" "$WORK/big-order-file.json"

run_big "$WORK/big-order-text-file.out" --order --parallel 3
expect_exit 0 "large order text file output succeeds"
expect_big_payload "large order text payload reaches 128KiB" "$WORK/big-order-text-file.out"
BIG_ORDER_TEXT_CMD=$(run_big_capture --order --parallel 3 2> "$WORK/big-order-text-cmd.err")
RUN_EXIT=$?
expect_exit 0 "large order text command substitution succeeds"
printf '%s' "$BIG_ORDER_TEXT_CMD" > "$WORK/big-order-text-cmd.out"
node - "$WORK/big-order-text-cmd.out" > "$WORK/big-order-text-shape.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const captured = fs.readFileSync(process.argv[2], 'utf8');
assert.ok(captured.startsWith('开发顺序'), 'order text starts with its heading');
NODE
RUN_EXIT=$?
expect_exit 0 "large order text starts with its heading"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/big-order-text-shape.txt"
expect_capture_matches_redirect big-order-text \
  "order text survives command substitution" \
  "$WORK/big-order-text-cmd.out" "$WORK/big-order-text-file.out"

run_big "$WORK/big-render-file.out"
expect_exit 0 "large default text file output succeeds"
expect_big_payload "large default text payload reaches 128KiB" "$WORK/big-render-file.out"
BIG_RENDER_CMD=$(run_big_capture 2> "$WORK/big-render-cmd.err")
RUN_EXIT=$?
expect_exit 0 "large default text command substitution succeeds"
printf '%s' "$BIG_RENDER_CMD" > "$WORK/big-render-cmd.out"
node - "$WORK/big-render-cmd.out" > "$WORK/big-render-shape.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const captured = fs.readFileSync(process.argv[2], 'utf8');
assert.ok(captured.length > 0, 'default text is not empty');
NODE
RUN_EXIT=$?
expect_exit 0 "large default text is not empty"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/big-render-shape.txt"
expect_capture_matches_redirect big-render \
  "default text survives command substitution" \
  "$WORK/big-render-cmd.out" "$WORK/big-render-file.out"

# A reader that closes the pipe after one line must still leave the producer at
# exit 0 and silent, as scripts/test-board.sh pins for board.sh (票 #232).
run_big_capture --graph 2> "$WORK/big-epipe.err" | head -n 1 > "$WORK/big-epipe.out"
RUN_EXIT=${PIPESTATUS[0]}
expect_exit 0 "large graph into head exits zero"
expect_without 'EPIPE' "large graph into head is silent" "$WORK/big-epipe.err"

# A reader that exits before the producer writes (true reads nothing and leaves
# at once, unlike `head -n 1` above which waits for a line) must still leave the
# producer at exit 0 and silent (票 #231 审查 M1). emit()'s write callback exits 0
# on the EPIPE before the stream's async 'error' event can surface, so this pins
# the observable behavior; the process.stdout 'error' guard covers the same path
# as a second line of defense (see the report for why removing only the guard
# does not redden this).
run_big_capture --graph 2> "$WORK/big-epipe-early.err" | true
RUN_EXIT=${PIPESTATUS[0]}
expect_exit 0 "large graph into a reader that exits first exits zero"
expect_without 'EPIPE' "large graph into a reader that exits first is silent" "$WORK/big-epipe-early.err"

run_status "$REPO" "$WORK/help.out" --help
expect_has '--graph' 'help documents --graph' "$WORK/help.out"
expect_has 'PIPELINE_STATUS_ORCA_TERMINALS_JSON' 'help documents the terminal-list fixture file' "$WORK/help.out"
expect_without 'PIPELINE_STATUS_ORCA may' 'help no longer documents a per-script Orca executable' "$WORK/help.out"
expect_has 'keep the idle' 'help documents that --apart keeps the idle side out of the new wave' \
  "$WORK/help.out"
expect_has 'side out of the new wave while the other is in flight' \
  'help documents that --apart also avoids Specs in flight' "$WORK/help.out"
run_status "$REPO" "$WORK/graph-order.out" --order --parallel 20 --cmd-suffix ''
expect_exit 0 "order text output still works with graph fixtures"

run_order() {
  output=$1
  shift
  order_env=(
    FIXTURE_DIR="$ORDER_FIXTURE"
    PATH="$BIN:$PATH"
    ISS_PS_LSTART_CMD="$BIN/order-lstart"
  )
  if [ -n "${ORDER_NOW_EPOCH:-}" ]; then
    order_env+=("ISS_NOW_EPOCH=$ORDER_NOW_EPOCH")
  fi
  (
    cd "$ORDER_REPO" || exit 125
    env "${order_env[@]}" \
      bash "$SCRIPT" --repo test/repo --order "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_workers_order() {
  output=$1
  shift
  (
    cd "$WAVE_REPO" || exit 125
    env FIXTURE_DIR="$ORDER_FIXTURE" PATH="$BIN:$PATH" \
      ISS_PS_LSTART_CMD="$BIN/order-lstart" \
      bash "$SCRIPT" --repo test/repo --order "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_order "$WORK/order-apart.out" --parallel 5 --apart 300:390 --cmd-suffix ''
expect_exit 0 "order mode succeeds"
expect_has '开发顺序（同时 5 份）' 'order heading includes requested concurrency' "$WORK/order-apart.out"
expect_has '先恢复：#380' 'dead claim is marked for recovery' "$WORK/order-apart.out"
expect_has '进行中：#370（spec-370）' 'live claim is running and names its branch' "$WORK/order-apart.out"
expect_has ' 1. #300 Hub root → /implement-spec-split 300' 'spec with more idle downstream is first' "$WORK/order-apart.out"
expect_has ' 2. #420 Spec-owned blocker root → /implement-spec-split 420' 'spec-issue source with downstream specs is ordered early' "$WORK/order-apart.out"
expect_has ' 3. #330 Partial dependency → /implement-spec-split 330（部分等 #380；另需 #399）' 'partially blocked idle spec enters wave with annotations' "$WORK/order-apart.out"
expect_has ' 7. #390 Tie-break spec' 'apart conflict is deferred after wave' "$WORK/order-apart.out"
expect_has ' 6. #340 Complete dependency（等 #370）' 'fully blocked spec is numbered after wave' "$WORK/order-apart.out"
expect_has ' 8. #410 Blocked by needs tickets（等 #400）' 'needs-tickets dependency annotates but does not delay ordering' "$WORK/order-apart.out"
expect_has ' 4. #310 Downstream one（等 #300）' 'lower number breaks downstream tie' "$WORK/order-apart.out"
expect_has ' 9. #430 Blocked by spec issue（等 #420）' 'blocker by another spec issue number is a spec dependency' "$WORK/order-apart.out"
expect_has ' 10. #440 Blocked by implementation ref（等 #420）' 'blocker by a referenced implementation ticket is a spec dependency' "$WORK/order-apart.out"
expect_without '（另需 #420）' 'spec-owned blockers are not labeled as loose tickets' "$WORK/order-apart.out"
expect_section_without '之后' ' → /implement-spec-split' 'later entries omit commands' "$WORK/order-apart.out"
expect_has '循环依赖：#350 #360，需要人工决定' 'cyclic specs are listed separately' "$WORK/order-apart.out"
expect_without ' 6. #350' 'cyclic specs are not numbered' "$WORK/order-apart.out"
expect_without ' 1. #340 ' 'fully blocked spec does not enter first wave' "$WORK/order-apart.out"
expect_without ' 1. #430 ' 'spec-issue dependency does not enter first wave' "$WORK/order-apart.out"
expect_without ' 1. #440 ' 'implementation-ref dependency does not enter first wave' "$WORK/order-apart.out"

cat > "$WORK/order-apart.expected" <<'EOF'
开发顺序（同时 5 份）
先恢复：#380
进行中：#370（spec-370）
第 1 波：
 1. #300 Hub root → /implement-spec-split 300
 2. #420 Spec-owned blocker root → /implement-spec-split 420
 3. #330 Partial dependency → /implement-spec-split 330（部分等 #380；另需 #399）
之后：
 4. #310 Downstream one（等 #300）
 5. #320 Downstream two（等 #300）
 6. #340 Complete dependency（等 #370）
 7. #390 Tie-break spec
 8. #410 Blocked by needs tickets（等 #400）
 9. #430 Blocked by spec issue（等 #420）
 10. #440 Blocked by implementation ref（等 #420）
循环依赖：#350 #360，需要人工决定
EOF
expect_equal "$WORK/order-apart.out" "$WORK/order-apart.expected" 'order output exact and deterministic'

run_order "$WORK/order-apart-repeat.out" --parallel 5 --apart 300:390 --cmd-suffix ''
expect_equal "$WORK/order-apart-repeat.out" "$WORK/order-apart.out" 'same order inputs produce identical output'

run_order "$WORK/order-no-apart.out" --parallel 5
expect_exit 0 "order mode without apart succeeds"
expect_has ' 1. #300 Hub root → /implement-spec-split 300 --auto-land' 'default command suffix is --auto-land' "$WORK/order-no-apart.out"
expect_without '--impl' 'default command names no implementation backend' "$WORK/order-no-apart.out"
expect_without ' 2. #390 ' 'tie-break spec follows equal-score lower specs' "$WORK/order-no-apart.out"

# The suffix in the order comes from the shell side alone (CMD_SUFFIX), which
# always passes it; the node side keeps no default of its own behind it.
run_order "$WORK/order-suffix-custom.out" --parallel 5 --cmd-suffix '--no-auto-land'
expect_exit 0 "a custom command suffix succeeds"
expect_has ' 1. #300 Hub root → /implement-spec-split 300 --no-auto-land' 'a custom command suffix is used as the shell passed it' \
  "$WORK/order-suffix-custom.out"
expect_without '--auto-land' 'no default suffix is added behind the one the shell passed' "$WORK/order-suffix-custom.out"

# An --apart pair whose other side is in flight (running, or interrupted and
# resumed first) holds its idle side out of the new wave: a running or resumed
# Spec runs beside the new wave, so "not in the same wave" alone would not keep
# the two apart. #370 is running and #380 is to be resumed first in this fixture.
run_order "$WORK/order-apart-control.out" --parallel 8 --cmd-suffix ''
expect_has ' 4. #390 Tie-break spec → /implement-spec-split 390' \
  'without a pair the tie-break spec fits wave 1 at parallel eight' "$WORK/order-apart-control.out"

run_order "$WORK/order-apart-inflight.out" --parallel 8 --apart 370:390 --cmd-suffix ''
expect_exit 0 "order mode with an in-flight apart pair succeeds"
expect_without '#390 Tie-break spec →' \
  'apart pair with a running spec keeps the other side out of wave 1' "$WORK/order-apart-inflight.out"
expect_has ' 7. #390 Tie-break spec（避开 #370）' \
  'spec held by a running apart side is listed under 之后 naming it' "$WORK/order-apart-inflight.out"

run_order "$WORK/order-apart-inflight-reversed.out" --parallel 8 --apart 390:370 --cmd-suffix ''
expect_without '#390 Tie-break spec →' \
  'a reversed apart pair keeps the idle side out of wave 1 too' "$WORK/order-apart-inflight-reversed.out"
expect_has ' 7. #390 Tie-break spec（避开 #370）' \
  'a reversed apart pair annotates the same running spec' "$WORK/order-apart-inflight-reversed.out"

run_order "$WORK/order-apart-resume.out" --parallel 8 --apart 380:390 --cmd-suffix ''
expect_without '#390 Tie-break spec →' \
  'apart pair with a spec resumed first keeps the other side out of wave 1' "$WORK/order-apart-resume.out"
expect_has ' 7. #390 Tie-break spec（避开 #380）' \
  'spec held by a resumed-first apart side names that spec' "$WORK/order-apart-resume.out"

run_order "$WORK/order-apart-both.out" --parallel 8 --apart 380:390 --apart 370:390 --cmd-suffix ''
expect_has ' 7. #390 Tie-break spec（避开 #370 #380）' \
  'spec held by a running and a resumed-first side names both ascending' "$WORK/order-apart-both.out"

run_order "$WORK/order-apart-inflight-annotated.out" --parallel 5 --apart 370:330 --cmd-suffix ''
expect_has ' 3. #390 Tie-break spec → /implement-spec-split 390' \
  'the next candidate fills the slot a held spec leaves in wave 1' "$WORK/order-apart-inflight-annotated.out"
expect_has ' 6. #330 Partial dependency（等 #380；另需 #399；避开 #370）' \
  'the apart note follows the dependency notes of a held spec' "$WORK/order-apart-inflight-annotated.out"

cat > "$WORK/order-apart-inflight-5.expected" <<'EOF'
开发顺序（同时 5 份）
先恢复：#380
进行中：#370（spec-370）
第 1 波：
 1. #300 Hub root → /implement-spec-split 300
 2. #420 Spec-owned blocker root → /implement-spec-split 420
 3. #330 Partial dependency → /implement-spec-split 330（部分等 #380；另需 #399）
之后：
 4. #310 Downstream one（等 #300）
 5. #320 Downstream two（等 #300）
 6. #340 Complete dependency（等 #370）
 7. #390 Tie-break spec（避开 #370）
 8. #410 Blocked by needs tickets（等 #400）
 9. #430 Blocked by spec issue（等 #420）
 10. #440 Blocked by implementation ref（等 #420）
循环依赖：#350 #360，需要人工决定
EOF
run_order "$WORK/order-apart-inflight-5.out" --parallel 5 --apart 370:390 --cmd-suffix ''
expect_equal "$WORK/order-apart-inflight-5.out" "$WORK/order-apart-inflight-5.expected" \
  'apart pair with a running spec changes only the held spec note'

run_order "$WORK/order-apart-inflight.json" --parallel 8 --apart 370:390 --json
expect_exit 0 "order JSON with an in-flight apart pair succeeds"
node - "$WORK/order-apart-inflight.json" > "$WORK/order-apart-inflight-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
assert.deepStrictEqual(plan.wave1.map((item) => item.spec), [300, 420, 330]);
const held = plan.later.find((item) => item.spec === 390);
assert.ok(held, 'spec held by a running apart side is in later');
assert.strictEqual(held.note, '避开 #370');
assert.deepStrictEqual(plan.active.map((item) => item.spec), [370]);
assert.deepStrictEqual(plan.resume.map((item) => item.spec), [380]);
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON puts a spec held by a running apart side in later with its note"

run_workers_order "$WORK/order-workers-4.out" --parallel 2 --workers 4
expect_exit 0 "worker-aware order succeeds"
expect_has '开发顺序（同时 2 份，共 4 个 worker）' \
  'worker order heading includes total workers' "$WORK/order-workers-4.out"
expect_has ' 1. #300 Hub root → /implement-spec-split 300 --auto-land --parallel 2' \
  'worker order appends per-spec parallel' "$WORK/order-workers-4.out"

run_workers_order "$WORK/order-workers-4.json" --parallel 2 --workers 4 --json
expect_exit 0 "worker-aware JSON plan succeeds"

run_workers_order "$WORK/order-workers-5.out" --parallel 2 --workers 5
expect_exit 0 "worker total rounds down to per-spec parallel"
expect_has ' 1. #300 Hub root → /implement-spec-split 300 --auto-land --parallel 2' \
  'five workers still use parallel two' "$WORK/order-workers-5.out"

run_workers_order "$WORK/order-workers-1.out" --parallel 2 --workers 1
expect_exit 0 "worker total uses minimum per-spec parallel"
expect_has ' 1. #300 Hub root → /implement-spec-split 300 --auto-land --parallel 1' \
  'one worker uses parallel one' "$WORK/order-workers-1.out"

run_order "$WORK/order-capacity.out" --parallel 5 --apart 300:390
expect_exit 0 "order mode subtracts active and interrupted specs"
expect_has ' 1. #300 Hub root' 'first capacity slot selects hub root' "$WORK/order-capacity.out"
expect_has ' 2. #420 Spec-owned blocker root' 'second capacity slot selects another ready root' "$WORK/order-capacity.out"
expect_has ' 3. #330 Partial dependency' 'third capacity slot selects partial dependency' "$WORK/order-capacity.out"
expect_without ' 4. #390 Tie-break spec' 'capacity subtracts running and interrupted specs' "$WORK/order-capacity.out"
expect_has '之后：' 'remaining specs continue numbering after wave' "$WORK/order-capacity.out"

run_order "$WORK/order-default-capacity.out"
expect_exit 0 "default parallel is two"
expect_has '第 1 波：（无，先恢复上面的规格）' 'interrupted specs occupying capacity ask for recovery first' "$WORK/order-default-capacity.out"

run_order "$WORK/order-json-text.out" --parallel 5 --workers 4
expect_exit 0 "worker-aware text plan succeeds"
cat > "$WORK/order-json-text.expected" <<EOF
开发顺序（同时 5 份，共 4 个 worker）
先恢复：#380
进行中：#370（spec-370）
第 1 波：
 1. #300 Hub root → /implement-spec-split 300 --auto-land --parallel 1
 2. #420 Spec-owned blocker root → /implement-spec-split 420 --auto-land --parallel 1
 3. #330 Partial dependency → /implement-spec-split 330 --auto-land --parallel 1（部分等 #380；另需 #399）
之后：
 4. #310 Downstream one（等 #300）
 5. #320 Downstream two（等 #300）
 6. #340 Complete dependency（等 #370）
 7. #390 Tie-break spec
 8. #410 Blocked by needs tickets（等 #400）
 9. #430 Blocked by spec issue（等 #420）
 10. #440 Blocked by implementation ref（等 #420）
循环依赖：#350 #360，需要人工决定
EOF
expect_equal "$WORK/order-json-text.out" "$WORK/order-json-text.expected" \
  'worker-aware text order is deterministic'

run_order "$WORK/order-json.out" --parallel 5 --workers 4 --json
expect_exit 0 "order JSON mode succeeds"
# The resume worktree is checked against git's own answer (票 #302 平台 CI fix
# r1). The plan carries whatever spelling git's worktree metadata prints, and
# a fixture path handed to this node process through an environment variable
# is rewritten by MSYS's environment conversion (every value a native child
# gets runs through the argument heuristic), so the two sides of the old env
# comparison could not be made to agree on Windows by spelling alone. git's
# porcelain is the one source both the product (checkoutWorktree) and this
# check read; the assertion pins the plan picking that worktree and the
# worktree resolving on disk. The check runs inside the order repository so
# `git` answers for its worktrees.
(
  cd "$ORDER_REPO" || exit 125
  node - "$WORK/order-json.out" > "$WORK/order-json-check.txt" <<'NODE'
const fs = require('fs');
const cp = require('child_process');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const porcelain = cp.execFileSync('git', ['worktree', 'list', '--porcelain'], {
  encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'],
});
let registeredWorktree = null;
for (const block of porcelain.split(/\n\n+/)) {
  const lines = block.split('\n');
  const worktree = lines.find((line) => line.startsWith('worktree '));
  const branch = lines.find((line) => line.startsWith('branch '));
  if (worktree && branch && branch.slice('branch '.length) === 'refs/heads/spec-380') {
    registeredWorktree = worktree.slice('worktree '.length);
  }
}
const norm = (value) => String(value).replace(/\\/g, '/');
const assertions = [
  [plan.parallel_specs === 5, 'parallel_specs'],
  [plan.workers === 4, 'workers'],
  [plan.per_spec_parallel === 1, 'per_spec_parallel'],
  [plan.resume.length === 1 && plan.resume[0].spec === 380, 'resume spec'],
  // The plan's worktree is the spec-380 worktree git lists, and it resolves.
  // Windows realpath spells with backslashes; both sides are normalized.
  [(() => {
    if (!registeredWorktree) return false;
    try {
      return norm(fs.realpathSync(norm(plan.resume[0].worktree))) ===
        norm(fs.realpathSync(registeredWorktree));
    } catch (_) { return false; }
  })(), 'resume worktree from git metadata'],
  [plan.resume[0].command.endsWith('--parallel 1'), 'resume command'],
  [plan.active.length === 1 && plan.active[0].spec === 370 && plan.active[0].branch === 'spec-370', 'active spec'],
  [plan.wave1.map((item) => item.spec).join(',') === '300,420,330', 'wave order'],
  [plan.wave1.every((item) => item.command.endsWith('--parallel 1')), 'wave commands'],
  [plan.wave1[2].note === '部分等 #380；另需 #399', 'wave note'],
  [plan.wave1.every((item) => typeof item.partial === 'boolean'), 'wave partial is a boolean on every entry'],
  [plan.wave1[2].partial === true, 'partially blocked wave entry is partial'],
  // partial === false in wave1 only ever means "nothing waiting": a fully
  // blocked Spec is skipped out of wave1 before it is considered (the
  // `if (record.complete) continue` in pipeline-status.sh around line 1850), so
  // "fully waiting reads 等" is pinned on the completion side
  // (test-completion-report.sh). (票 #224)
  [plan.wave1[0].partial === false && plan.wave1[1].partial === false, 'wave entries with nothing waiting are not partial'],
  [plan.later[0].index === 4 && plan.later[0].spec === 310 && plan.later[0].note === '等 #300', 'later order'],
  [plan.cycles.join(',') === '350,360', 'cycles'],
  [plan.standalone.join(',') === '399', 'standalone blockers'],
];
const failed = assertions.filter(([ok]) => !ok);
if (failed.length > 0) throw new Error(failed.map(([, name]) => name).join(','));
NODE
)
RUN_EXIT=$?
expect_exit 0 "order JSON matches text plan and worktree metadata"

run_order "$WORK/order-json-no-workers.out" --parallel 5 --json
expect_exit 0 "order JSON without workers succeeds"
node - "$WORK/order-json-no-workers.out" > "$WORK/order-json-no-workers-check.txt" <<'NODE'
const fs = require('fs');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
if (plan.workers !== null || plan.per_spec_parallel !== null) {
  throw new Error('workers must be null without --workers');
}
if (plan.wave1.some((item) => item.command.includes('--parallel'))) {
  throw new Error('commands must omit --parallel without --workers');
}
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON without workers omits parallel command suffix"

printf '%s\n' '{"spec":370,"branch":"spec-370","worktree":"/tmp/order-370","pid":999,"pid_start":"dead holder","handoff":"fresh","handoff_until_epoch":2000}' \
  > "$ORDER_REPO/.git/implement-spec-split/claims/spec-370.json"
printf '%s\n' '{"spec":390,"worktree":null,"handoff":"resume","handoff_until_epoch":2000}' \
  > "$ORDER_REPO/.git/implement-spec-split/claims/spec-390.json"
printf '%s\n' '{"spec":420,"worktree":null,"handoff":"fresh","handoff_until_epoch":999}' \
  > "$ORDER_REPO/.git/implement-spec-split/claims/spec-420.json"
ORDER_NOW_EPOCH=1000
run_order "$WORK/order-handoff.out" --parallel 5
expect_exit 0 "handoff reservation order succeeds"
expect_has '进行中：#370（spec-370） #390（spec-390）' \
  'live handoffs keep branch and reservation specs active' "$WORK/order-handoff.out"
expect_has ' 2. #420 Spec-owned blocker root' \
  'expired handoff reservation remains idle' "$WORK/order-handoff.out"
expect_without ' #390 Tie-break spec' 'live no-branch reservation is not launched' \
  "$WORK/order-handoff.out"
ORDER_NOW_EPOCH=
printf '%s\n' '{"spec":370,"branch":"spec-370","worktree":"/tmp/order-370","pid":777,"pid_start":"fake alive","claimed_at":"2026-11-12T09:00:00+08:00"}' \
  > "$ORDER_REPO/.git/implement-spec-split/claims/spec-370.json"
rm -f "$ORDER_REPO/.git/implement-spec-split/claims/spec-390.json" \
  "$ORDER_REPO/.git/implement-spec-split/claims/spec-420.json"

(
  cd "$ORDER_REPO" || exit 125
  env FIXTURE_DIR="$ORDER_FIXTURE" PATH="$BIN:$PATH" \
    ISS_PS_LSTART_CMD="$BIN/order-lstart-all" \
    bash "$SCRIPT" --repo test/repo --order --parallel 2
) > "$WORK/order-running-capacity.out" 2> "$WORK/order-running-capacity.err"
RUN_EXIT=$?
expect_exit 0 "all order holders alive succeeds"
expect_has '进行中：#370（spec-370） #380（spec-380）' 'both branch-holding specs are running with alive holders' "$WORK/order-running-capacity.out"
expect_has '第 1 波：（无，等进行中的规格合入）' 'running specs filling capacity ask user to wait' "$WORK/order-running-capacity.out"

(
  cd "$EMPTY_REPO" || exit 125
  env FIXTURE_DIR="$EMPTY_FIXTURE" PATH="$BIN:$PATH" \
    ISS_PS_LSTART_CMD="$BIN/order-lstart" \
    bash "$SCRIPT" --repo test/repo --order --parallel 2
) > "$WORK/order-blocked-capacity.out" 2> "$WORK/order-blocked-capacity.err"
RUN_EXIT=$?
expect_exit 0 "blocked-capacity order succeeds"
expect_has '第 1 波：（无，都在等前置规格合入）' 'available capacity with fully blocked candidates reports dependencies' "$WORK/order-blocked-capacity.out"
expect_has ' 1. #510 Idle blocked spec（等 #500）' 'direct spec blocker remains a dependency after source starts' "$WORK/order-blocked-capacity.out"

run_leftover_status() {
  output=$1
  shift
  (
    cd "$LEFTOVER_REPO" || exit 125
    env FIXTURE_DIR="$LEFTOVER_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_leftover_status "$WORK/leftover.out" --all
expect_exit 0 "leftover branch scan succeeds"
expect_has '- #600 0/1 空闲；被卡住：#611 Merged leftover spec' \
  'merged leftover ticket branches leave the spec idle' "$WORK/leftover.out"
expect_has '- #610 0/1 已接手（分支 spec-610-t1，最后提交 ' \
  'unmerged leftover ticket branch keeps the spec taken' "$WORK/leftover.out"
expect_has '- #620 0/1 已接手（分支 spec-620-t2，最后提交 ' \
  'merged leftover branch is skipped for the unmerged one' "$WORK/leftover.out"
expect_has '- #630 0/1 已接手（分支 spec-630，最后提交 ' \
  'landed exact integration branch still counts as taken' "$WORK/leftover.out"

run_leftover_status "$WORK/leftover-order.out" --order --parallel 20
expect_exit 0 "leftover branch order succeeds"
expect_has '先恢复：#610 #620 #630' \
  'only specs holding unlanded work are listed for recovery' "$WORK/leftover-order.out"
expect_has ' 1. #600 Merged leftover spec（等 #610）' \
  'merged leftover spec is ordered as idle instead of resumed' "$WORK/leftover-order.out"

git -C "$LEFTOVER_REPO" update-ref refs/remotes/origin/main main
git -C "$LEFTOVER_REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
run_leftover_status "$WORK/leftover-origin.out" --all
expect_exit 0 "leftover branch scan succeeds through origin/HEAD"
expect_has '- #600 0/1 空闲；被卡住：#611 Merged leftover spec' \
  'merged leftovers are judged against origin/HEAD' "$WORK/leftover-origin.out"

# Without a main branch to compare against the old rule stands: a leftover
# branch keeps the Spec taken.
git -C "$LEFTOVER_REPO" symbolic-ref --delete refs/remotes/origin/HEAD
git -C "$LEFTOVER_REPO" update-ref -d refs/remotes/origin/main
git -C "$LEFTOVER_REPO" branch --quiet -m main master
run_leftover_status "$WORK/leftover-no-main.out" --all
expect_exit 0 "leftover branch scan succeeds without a main branch"
expect_has '- #600 0/1 已接手（分支 spec-600-t1，最后提交 ' \
  'leftover branch keeps the spec taken without a main branch' "$WORK/leftover-no-main.out"

run_status "$NOT_REPO" "$WORK/not-repo.out"
expect_exit 0 "outside a git repository still scans issues"
expect_has '未知（不在 git 仓库）' 'branch state is unknown outside git' "$WORK/not-repo.out"

# A `ready-for-human` execution ticket is never waiting for an implementer:
# like a shelved ticket it stays out of 可以实现, the order and the waves, but
# unlike a shelved one --all must say a human still has to do it.
HUMAN_FIXTURE=$WORK/human-fixture
mkdir -p "$HUMAN_FIXTURE" || exit 1

HUMAN_FIXTURE=$HUMAN_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.HUMAN_FIXTURE;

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

const issues = [
  issue(600, 'Mixed human spec', 'open', [], '## Problem Statement\nMixed.', sub(2, 0)),
  issue(601, 'Ready ticket', 'open', ['ready-for-agent']),
  issue(602, 'Human ticket', 'open', ['ready-for-human']),
  issue(610, 'Human-only spec', 'open', [], '## Problem Statement\nHuman only.', sub(1, 0)),
  issue(611, 'Only human ticket', 'open', ['ready-for-human']),
  issue(620, 'Closed plus human spec', 'open', [], '## Problem Statement\nClosed plus human.', sub(2, 1)),
  issue(621, 'Done ticket', 'closed', []),
  issue(622, 'Remaining human ticket', 'open', ['ready-for-human']),
  issue(630, 'Legacy human spec', 'open', [], 'Old parent shape', sub(1, 0)),
  issue(631, 'Legacy human ticket', 'open', ['ready-for-human']),
];

const responses = {
  'sub-600': [issues[1], issues[2]],
  'sub-610': [issues[4]],
  'sub-620': [issues[6], issues[7]],
  'sub-630': [issues[9]],
  'blocker-601': [],
  'blocker-602': [],
  'blocker-611': [],
  'blocker-622': [],
  'blocker-631': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_human_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$HUMAN_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_human_status "$WORK/human.out" --all
expect_exit 0 "human-ticket scan succeeds"
expect_has '- #600 0/2' 'mixed spec with a human ticket is still implementable' "$WORK/human.out"
expect_has '[票：#601 #602(人工)]' 'human execution ticket is marked (人工)' "$WORK/human.out"
expect_section_without '可以实现' '#610' 'human-only spec is not implementable' "$WORK/human.out"
expect_section_without '可以实现' '#620' 'spec with only a human ticket left is not implementable' "$WORK/human.out"
expect_has '- 规格 #610 Human-only spec：人工票待做：#611' \
  'human-only spec is reported under 状态没收尾' "$WORK/human.out"
expect_has '- 规格 #620 Closed plus human spec：人工票待做：#622' \
  'spec whose last open ticket is human is reported under 状态没收尾' "$WORK/human.out"
expect_has '- 规格 #630 Legacy human spec：人工票待做：#631' \
  'legacy spec with only a human ticket is reported under 状态没收尾' "$WORK/human.out"

run_human_status "$WORK/human-order.out" --order --parallel 20
expect_exit 0 "human-ticket order succeeds"
expect_without '#610' 'human-only spec is absent from the order' "$WORK/human-order.out"
expect_without '#620' 'spec with only a human ticket left is absent from the order' "$WORK/human-order.out"

run_human_status "$WORK/human-order.json" --order --parallel 20 --json
expect_exit 0 "human-ticket order JSON succeeds"
node - "$WORK/human-order.json" > "$WORK/human-order-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const numbers = [
  ...plan.resume.map((item) => item.spec),
  ...plan.active.map((item) => item.spec),
  ...plan.wave1.map((item) => item.spec),
  ...plan.later.map((item) => item.spec),
];
if (!numbers.includes(600)) throw new Error('mixed spec with a human ticket left the order');
for (const number of [610, 620]) {
  if (numbers.includes(number)) throw new Error(`human-only spec ${number} entered the order`);
}
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON keeps the mixed spec and drops the human-only specs"

run_human_status "$WORK/human-graph.json" --graph
expect_exit 0 "human-ticket graph succeeds"
node - "$WORK/human-graph.json" > "$WORK/human-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
assert.strictEqual(spec(600).status, 'ready');
assert.strictEqual(spec(610).status, 'human');
assert.strictEqual(spec(620).status, 'human');
assert.strictEqual(spec(610).human_only, true);
assert.strictEqual(spec(600).human_only, false);
assert.strictEqual(spec(630).status, 'human');
assert.strictEqual(spec(630).kind, 'legacy');
assert.strictEqual(spec(600).tickets.find((t) => t.number === 602).human, true);
assert.strictEqual(spec(600).tickets.find((t) => t.number === 601).human, false);
assert.deepStrictEqual(spec(610).tickets.map((t) => [t.number, t.human]), [[611, true]]);
NODE
RUN_EXIT=$?
expect_exit 0 "graph marks human-only specs and human tickets"

# A Spec whose open tickets are all Pending tickets (GLOSSARY.md: no
# `ready-for-agent`, or `needs-info` / `needs-triage` / `wontfix` beside it;
# shelved or human ones may stand beside them) has nothing an implementer may
# take (票 #91; 第 62 条遗留 ①). Like a human-only Spec it stays out of 可以实现,
# the order and the waves, and --all names the tickets that wait for triage
# under 状态没收尾; in the graph it is `pending` / `pending_only`, never `ready`.
# find-next used to start such a Spec in every wave and watch it release itself
# at once (SKILL.md step 0, rule 3). A mixed Spec stays implementable, with its
# Pending tickets marked (待定) and their blockers left out of its state.
PENDING_FIXTURE=$WORK/pending-fixture
mkdir -p "$PENDING_FIXTURE" || exit 1

PENDING_FIXTURE=$PENDING_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.PENDING_FIXTURE;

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

const issues = [
  // Mixed: the one execution Ticket keeps the Spec implementable; the Pending
  // ones are marked, and the blocker of one of them is not the Spec's to wait on.
  issue(1000, 'Mixed pending spec', 'open', [], '## Problem Statement\nMixed pending.', sub(3, 0)),
  issue(1001, 'Ready ticket', 'open', ['ready-for-agent']),
  issue(1002, 'Unlabelled ticket', 'open', []),
  issue(1003, 'Ticket that needs info', 'open', ['ready-for-agent', 'needs-info']),
  // Pure: every open Ticket is a Pending ticket, one per label shape.
  issue(1010, 'Pending-only spec', 'open', [], '## Problem Statement\nPending only.', sub(2, 0)),
  issue(1011, 'Unlabelled ticket', 'open', []),
  issue(1012, 'Ticket that needs triage', 'open', ['ready-for-agent', 'needs-triage']),
  // Closed Tickets beside them do not count: still Pending-only.
  issue(1020, 'Closed plus pending spec', 'open', [], '## Problem Statement\nClosed plus pending.', sub(2, 1)),
  issue(1021, 'Done ticket', 'closed', []),
  issue(1022, 'Ticket marked wontfix', 'open', ['wontfix']),
  // A shelved Ticket beside a Pending one: nothing dispatchable either way.
  issue(1030, 'Pending plus shelved spec', 'open', [], '## Problem Statement\nPending plus shelved.', sub(2, 0)),
  issue(1031, '【搁置】Shelved ticket', 'open', ['ready-for-agent']),
  issue(1032, 'Pending ticket beside a shelved one', 'open', []),
  // A human Ticket beside a Pending one: the human-only rule needs every open
  // Ticket human or shelved, so the Pending one makes this Spec Pending-only.
  issue(1040, 'Pending plus human spec', 'open', [], '## Problem Statement\nPending plus human.', sub(2, 0)),
  issue(1041, 'Human ticket', 'open', ['ready-for-human']),
  issue(1042, 'Pending ticket beside a human one', 'open', []),
  // A legacy parent in the same state.
  issue(1050, 'Legacy pending spec', 'open', [], 'Old parent shape', sub(1, 0)),
  issue(1051, 'Legacy pending ticket', 'open', []),
  // The boundary (第 56 条遗留 ①, 票 #99): a Spec left with nothing but its
  // loose source is not this rule's (the source is not a Pending ticket), but
  // it no longer enters 可以实现 either: it is source-only, listed under
  // 有规格、未拆票. A Pending ticket beside a source makes the Spec this
  // rule's: pending-only comes before source-only. The Pending one must come
  // by a map implementation ticket (#1068, under map #1090), since a source
  // only enters a childless Spec's ticket set through its 实现票 line.
  issue(1060, 'Spec of an unlabelled source', 'open', [], '## Problem Statement\n实现票：#1061。'),
  issue(1061, 'Unlabelled source', 'open', []),
  issue(1065, 'Pending beside a source spec', 'open', [], '## Problem Statement\nPending plus source.\n实现票：#1066、#1068。'),
  issue(1066, 'Source beside a pending ticket', 'open', []),
  issue(1067, 'Pending ticket beside a source', 'open', []),
  issue(1068, 'Map implementation beside a source', 'open', [], '', sub(1, 0)),
  issue(1090, 'Map of the implementation beside a source', 'open', ['wayfinder:map'], '', sub(1, 0)),
  // A mixed Spec whose execution Ticket alone is blocked: it is stuck on
  // #1098 although its Pending ticket has no blocker — the Pending ticket is
  // left out of that judgement, as a human one is.
  issue(1070, 'Mixed blocked pending spec', 'open', [], '## Problem Statement\nMixed blocked pending.', sub(2, 0)),
  issue(1071, 'Blocked ready ticket', 'open', ['ready-for-agent']),
  issue(1072, 'Pending ticket without blockers', 'open', []),
  issue(1098, 'External blocker of the execution ticket', 'open', [], ''),
  issue(1099, 'External blocker', 'open', [], ''),
];

const responses = {
  'sub-1000': [issues[1], issues[2], issues[3]],
  'sub-1010': [issues[5], issues[6]],
  'sub-1020': [issues[8], issues[9]],
  'sub-1030': [issues[11], issues[12]],
  'sub-1040': [issues[14], issues[15]],
  'sub-1050': [issues[17]],
  'sub-1090': [issues[23]],
  'sub-1068': [issues[22]],
  'sub-1070': [issues[26], issues[27]],
  'blocker-1001': [],
  'blocker-1002': [issues[29]],
  'blocker-1003': [],
  'blocker-1011': [],
  'blocker-1012': [],
  'blocker-1022': [],
  'blocker-1032': [],
  'blocker-1041': [],
  'blocker-1042': [],
  'blocker-1051': [],
  'blocker-1061': [],
  'blocker-1066': [],
  'blocker-1067': [],
  'blocker-1071': [issues[28]],
  'blocker-1072': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_pending_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$PENDING_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_pending_status "$WORK/pending.out"
expect_exit 0 "pending-ticket scan succeeds"
expect_has '- #1000 0/3 空闲 Mixed pending spec [票：#1001 #1002(待定) #1003(待定)]' \
  'mixed spec with Pending tickets is still implementable' "$WORK/pending.out"
expect_section_without '可以实现' '#1060 ' \
  'a Spec left with nothing but its loose source is not implementable (票 #99, 第 56 条遗留 ①)' "$WORK/pending.out"
expect_has '- #1060 Spec of an unlabelled source → to-tickets' \
  'a source-only Spec is listed under 有规格、未拆票' "$WORK/pending.out"
expect_section_without '可以实现' '#1065 ' \
  'a Spec with a Pending ticket beside its source is not implementable' "$WORK/pending.out"
expect_has '- #1070 0/2 空闲；被卡住：#1098 Mixed blocked pending spec [票：#1071 #1072(待定)]' \
  'a mixed Spec is stuck on its execution ticket blocker although its Pending ticket has none' "$WORK/pending.out"
expect_section_without '可以实现' '#1010 ' 'pending-only spec is not implementable' "$WORK/pending.out"
expect_section_without '可以实现' '#1020 ' 'spec whose open tickets are all Pending is not implementable' "$WORK/pending.out"
expect_section_without '可以实现' '#1030 ' 'spec with a shelved ticket beside a Pending one is not implementable' "$WORK/pending.out"
expect_section_without '可以实现' '#1040 ' 'spec with a human ticket beside a Pending one is not implementable' "$WORK/pending.out"
expect_section_without '可以实现' '#1050 ' 'legacy parent whose ticket is Pending is not implementable' "$WORK/pending.out"
expect_section_without '可以实现' '被卡住：#1099' 'a Pending ticket blocker does not mark a mixed spec stuck' "$WORK/pending.out"
expect_without '#1099' 'a Pending ticket blocker is not reported anywhere in the default output' "$WORK/pending.out"
expect_without '待定票待分诊' 'default output omits the pending-only hygiene line' "$WORK/pending.out"

run_pending_status "$WORK/pending-all.out" --all
expect_exit 0 "pending-ticket --all scan succeeds"
expect_has '- 规格 #1010 Pending-only spec：待定票待分诊：#1011 #1012 → 由人工分诊（不带 ready-for-agent 的补上、带分诊标签的去掉，或关票），agent 不派发' \
  'pending-only spec is reported under 状态没收尾 with its Pending tickets' "$WORK/pending-all.out"
expect_has '- 规格 #1020 Closed plus pending spec：待定票待分诊：#1022 → 由人工分诊' \
  'closed tickets beside a Pending one are not listed' "$WORK/pending-all.out"
expect_has '- 规格 #1030 Pending plus shelved spec：待定票待分诊：#1032 → 由人工分诊' \
  'a shelved ticket beside a Pending one is not listed as Pending' "$WORK/pending-all.out"
expect_has '- 规格 #1040 Pending plus human spec：待定票待分诊：#1042 → 由人工分诊' \
  'a human ticket beside a Pending one is not listed as Pending' "$WORK/pending-all.out"
expect_has '- 规格 #1050 Legacy pending spec：待定票待分诊：#1051 → 由人工分诊' \
  'legacy parent is reported pending-only' "$WORK/pending-all.out"
expect_has '- 规格 #1065 Pending beside a source spec：待定票待分诊：#1067 → 由人工分诊' \
  'a Pending ticket beside a source makes the Spec pending-only: the source is not listed as Pending' "$WORK/pending-all.out"
expect_section_without '状态没收尾' '#1000 ' 'mixed spec is not reported as pending-only' "$WORK/pending-all.out"
expect_section_without '状态没收尾' '#1060 ' 'a source-only Spec is not reported under 状态没收尾' "$WORK/pending-all.out"
expect_has '- #1060 Spec of an unlabelled source → to-tickets' \
  '--all lists the source-only Spec under 有规格、未拆票 too' "$WORK/pending-all.out"
expect_without '人工票待做' 'a Spec with a Pending ticket beside a human one is not reported human-only' "$WORK/pending-all.out"

run_pending_status "$WORK/pending-order.out" --order --parallel 20 --cmd-suffix ''
expect_exit 0 "pending-ticket order succeeds"
expect_has ' 1. #1000 Mixed pending spec → /implement-spec-split 1000' \
  'mixed spec enters the order' "$WORK/pending-order.out"
expect_has '#1070 Mixed blocked pending spec（另需 #1098）' \
  'the mixed Spec waits on its execution ticket blocker only' "$WORK/pending-order.out"
for number in 1010 1020 1030 1040 1050 1060 1065; do
  expect_without "#${number}" "spec #${number} without a dispatchable ticket is absent from the order" "$WORK/pending-order.out"
done
expect_without '#1099' 'a Pending ticket blocker adds no note to the order' "$WORK/pending-order.out"

run_pending_status "$WORK/pending-order.json" --order --parallel 20 --json
expect_exit 0 "pending-ticket order JSON succeeds"
node - "$WORK/pending-order.json" > "$WORK/pending-order-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const numbers = [
  ...plan.resume.map((item) => item.spec),
  ...plan.active.map((item) => item.spec),
  ...plan.wave1.map((item) => item.spec),
  ...plan.later.map((item) => item.spec),
];
assert.deepStrictEqual(numbers, [1000, 1070]);
for (const number of [1010, 1020, 1030, 1040, 1050, 1060, 1065]) {
  if (numbers.includes(number)) throw new Error(`spec ${number} without a dispatchable ticket entered the order`);
}
assert.deepStrictEqual(plan.wave1.map((item) => item.spec), [1000]);
assert.strictEqual(plan.wave1.find((item) => item.spec === 1000).note, '');
// The mixed Spec whose execution Ticket alone is blocked waits on that one
// blocker (#1098); the Pending ticket's (none) adds nothing.
assert.deepStrictEqual(plan.later.map((item) => [item.spec, item.note]), [[1070, '另需 #1098']]);
assert.deepStrictEqual(plan.standalone, [1098]);
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON holds the mixed Spec and no pending-only or source-only Spec"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/pending-order-check.txt"

run_pending_status "$WORK/pending-graph.json" --graph
expect_exit 0 "pending-ticket graph succeeds"
node - "$WORK/pending-graph.json" > "$WORK/pending-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
const tickets = (n) => spec(n).tickets.map((t) => [t.number, t.state, t.ready_for_agent, t.on_hold, t.shelved, t.human]);
// Pending-only Specs keep their tickets in the graph and are `pending`, not `ready`.
for (const n of [1010, 1020, 1030, 1040, 1050, 1065]) {
  assert.strictEqual(spec(n).status, 'pending');
  assert.strictEqual(spec(n).pending_only, true);
  assert.strictEqual(spec(n).human_only, false);
  assert.strictEqual(spec(n).source_only, false);
  assert.strictEqual(spec(n).has_tickets, true);
}
assert.deepStrictEqual(tickets(1010), [[1011, 'open', false, false, false, false], [1012, 'open', true, true, false, false]]);
assert.deepStrictEqual(tickets(1020), [[1021, 'closed', false, false, false, false], [1022, 'open', false, true, false, false]]);
assert.strictEqual(spec(1020).tickets_closed, 1);
assert.deepStrictEqual(tickets(1030), [[1031, 'open', true, false, true, false], [1032, 'open', false, false, false, false]]);
assert.deepStrictEqual(tickets(1040), [[1041, 'open', false, false, false, true], [1042, 'open', false, false, false, false]]);
assert.strictEqual(spec(1050).kind, 'legacy');
// A legacy parent never has a source ticket, but its record carries the flag
// like every other, so the graph's Spec shape is the same on every path.
assert.strictEqual(spec(1050).source_only, false);
// A Pending ticket beside the source: pending wins, the source stays flagged.
assert.deepStrictEqual(spec(1065).tickets.map((t) => [t.number, t.source, t.ready_for_agent]), [[1066, true, false], [1067, false, false]]);
// The source-only Spec is `needs_tickets` / `source_only`, its source ticket
// kept (票 #99); the mixed Spec stays `ready` with no flag.
assert.strictEqual(spec(1060).status, 'needs_tickets');
assert.strictEqual(spec(1060).source_only, true);
assert.strictEqual(spec(1060).pending_only, false);
assert.strictEqual(spec(1060).human_only, false);
assert.strictEqual(spec(1060).has_tickets, true);
assert.strictEqual(spec(1060).tickets_total, 1);
assert.strictEqual(spec(1060).tickets_closed, 0);
assert.deepStrictEqual(spec(1060).tickets.map((t) => [t.number, t.state, t.source]), [[1061, 'open', true]]);
assert.strictEqual(spec(1060).claim, null);
assert.deepStrictEqual(spec(1060).depends_on, []);
assert.strictEqual(spec(1000).status, 'ready');
assert.strictEqual(spec(1000).pending_only, false);
assert.strictEqual(spec(1000).human_only, false);
assert.strictEqual(spec(1000).source_only, false);
assert.strictEqual(spec(1070).status, 'ready');
assert.deepStrictEqual(spec(1070).extra_blockers, [1098]);
assert.deepStrictEqual(graph.counts.specs, {
  total: 9, landed: 0, needs_tickets: 1, ready: 2, running: 0, interrupted: 0, shelved: 0, pending: 6,
});
// The graph's next_wave is the order's: no pending-only or source-only Spec,
// and the Pending ticket's blocker (#1099) is neither a dependency nor a
// standalone blocker — only the execution ticket's (#1098) is.
assert.deepStrictEqual(graph.next_wave.wave1.map((item) => item.spec), [1000]);
assert.deepStrictEqual(graph.next_wave.later.map((item) => item.spec), [1070]);
assert.deepStrictEqual(graph.next_wave.standalone, [1098]);
NODE
RUN_EXIT=$?
expect_exit 0 "graph marks pending-only and source-only specs and keeps their tickets"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/pending-graph-check.txt"
expect_has '待定票待分诊：#n' 'help documents the pending-only hygiene line' "$WORK/help.out"
expect_has 'status landed|needs_tickets|ready|running|interrupted|shelved|human|' \
  'help lists pending among the graph spec statuses' "$WORK/help.out"
expect_has 'pending, human_only, pending_only, source_only, map (number or' \
  'help lists the pending_only and source_only graph flags' "$WORK/help.out"

# A Spec whose open Tickets are all loose source tickets (票 #99; 第 56 条
# 遗留 ①, the gap #91 left open on purpose): a source is not an execution
# Ticket, so the Spec has nothing an implementer may take. It stays out of
# 可以实现, --order and the waves, and is listed under 有规格、未拆票 (it needs
# /to-tickets), in the default output and --all alike; in the graph it is
# `needs_tickets` / `source_only`, its source ticket kept in `tickets`. Shelved
# and human Tickets may stand beside the source. The human-only and
# pending-only rules come first: a Spec whose every open Ticket is shelved or
# human is human-only (a human source alone, loose-guard #885), a Pending
# ticket beside the source makes it pending-only. A mixed Spec — the source
# beside an execution Ticket — stays implementable exactly as before.
SOURCE_FIXTURE=$WORK/source-only-fixture
mkdir -p "$SOURCE_FIXTURE" || exit 1

SOURCE_FIXTURE=$SOURCE_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.SOURCE_FIXTURE;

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

const issues = [
  // Pure: one open Ticket, the source (ready-for-agent on a source changes
  // nothing: the label does not make it an execution Ticket).
  issue(1100, 'Source-only spec', 'open', [], '## Problem Statement\n实现票：#1101。'),
  issue(1101, 'Loose source of a source-only spec', 'open', ['ready-for-agent'], ''),
  // Two sources on one line: still source-only.
  issue(1102, 'Two-source spec', 'open', [], '## Problem Statement\n实现票：#1103、#1104。'),
  issue(1103, 'First source', 'open', []),
  issue(1104, 'Second source', 'closed', []),
  // A closed source beside an open one registers nothing (#83 registers open
  // Tickets only): the Spec is still source-only.
  issue(1105, 'Closed beside source spec', 'open', [], '## Problem Statement\n实现票：#1106、#1107。'),
  issue(1106, 'Open source beside a closed one', 'open', []),
  issue(1107, 'Closed source beside an open one', 'closed', []),
  // A source only enters a childless Spec's ticket set, and every childless
  // mapless ticket its 实现票 line names is a source; so a shelved or a human
  // Ticket beside a source comes by a map implementation ticket whose own
  // child it is. A shelved Ticket beside the source: not shelved-only (the
  // source is open and not shelved), nothing dispatchable — source-only.
  issue(1110, 'Source plus shelved spec', 'open', [], '## Problem Statement\n实现票：#1111、#1113。'),
  issue(1111, 'Source beside a shelved ticket', 'open', []),
  issue(1112, 'Shelved ticket beside a source', 'open', ['ready-for-agent'], '状态：搁置'),
  issue(1113, 'Map implementation of the shelved ticket', 'open', [], '', sub(1, 0)),
  issue(1192, 'Map of the shelved ticket implementation', 'open', ['wayfinder:map'], '', sub(1, 0)),
  // A human Ticket beside the source: the human-only rule needs every open
  // Ticket shelved or human, so the source makes this Spec source-only.
  issue(1120, 'Source plus human spec', 'open', [], '## Problem Statement\n实现票：#1121、#1124。'),
  issue(1121, 'Source beside a human ticket', 'open', []),
  issue(1122, 'Human ticket beside a source', 'open', ['ready-for-human'], ''),
  issue(1124, 'Map implementation of the human ticket', 'open', [], '', sub(1, 0)),
  issue(1193, 'Map of the human ticket implementation', 'open', ['wayfinder:map'], '', sub(1, 0)),
  // Mixed: the source beside an execution Ticket, again by a map
  // implementation (#1132 under map #1190).
  issue(1130, 'Mixed source and execution spec', 'open', [], '## Problem Statement\n实现票：#1131、#1132。'),
  issue(1131, 'Source beside an execution ticket', 'open', []),
  issue(1132, 'Map implementation beside a source', 'open', [], '', sub(1, 0)),
  issue(1133, 'Execution ticket beside a source', 'open', ['ready-for-agent'], ''),
  issue(1190, 'Map of the implementation beside a source', 'open', ['wayfinder:map'], '', sub(1, 0)),
  // Mixed with a childless map implementation ticket: the single Ticket is the
  // implementation itself (a map ticket, not a source).
  issue(1140, 'Mixed childless spec', 'open', [], '## Problem Statement\n实现票：#1141、#1142。\n地图：#1191。'),
  issue(1141, 'Second source beside a map ticket', 'open', []),
  issue(1142, 'Childless map implementation beside a source', 'open', ['ready-for-agent'], ''),
  issue(1191, 'Map of the childless implementation', 'open', ['wayfinder:map'], '', sub(1, 0)),
  // A Spec with a blocked source beside a ready map implementation Ticket:
  // the source's blocker is still the Spec's (unchanged behaviour for a
  // mixed Spec).
  issue(1150, 'Mixed blocked source spec', 'open', [], '## Problem Statement\n实现票：#1151、#1152。'),
  issue(1151, 'Blocked source', 'open', []),
  issue(1152, 'Map implementation beside a blocked source', 'open', ['ready-for-agent'], ''),
  issue(1153, 'External blocker of the source', 'open', [], ''),
  issue(1194, 'Map of the implementation beside a blocked source', 'open', ['wayfinder:map'], '', sub(1, 0)),
];

const responses = {
  'sub-1113': [issues[10]],
  'sub-1192': [issues[11]],
  'sub-1124': [issues[15]],
  'sub-1193': [issues[16]],
  'sub-1132': [issues[21]],
  'sub-1190': [issues[20]],
  'sub-1191': [issues[25]],
  'sub-1194': [issues[29]],
  'blocker-1101': [],
  'blocker-1103': [],
  'blocker-1106': [],
  'blocker-1111': [],
  'blocker-1112': [],
  'blocker-1121': [],
  'blocker-1122': [],
  'blocker-1131': [],
  'blocker-1133': [],
  'blocker-1141': [],
  'blocker-1142': [],
  'blocker-1151': [issues[30]],
  'blocker-1152': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_source_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$SOURCE_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_source_status "$WORK/source-only.out"
expect_exit 0 "source-only scan succeeds"
for number in 1100 1102 1105 1110 1120; do
  expect_section_without '可以实现' "#${number} " \
    "source-only spec #${number} is not implementable" "$WORK/source-only.out"
done
expect_has '- #1100 Source-only spec → to-tickets' \
  'a source-only Spec is listed under 有规格、未拆票' "$WORK/source-only.out"
expect_has '- #1102 Two-source spec → to-tickets' \
  'two sources on one line are still source-only' "$WORK/source-only.out"
expect_has '- #1105 Closed beside source spec → to-tickets' \
  'a closed Ticket beside the source does not make the Spec implementable' "$WORK/source-only.out"
expect_has '- #1110 Source plus shelved spec → to-tickets' \
  'a shelved Ticket beside the source leaves the Spec source-only' "$WORK/source-only.out"
expect_has '- #1120 Source plus human spec → to-tickets' \
  'a human Ticket beside the source leaves the Spec source-only' "$WORK/source-only.out"
expect_section_without '散票' '#1101 ' 'the source of a source-only Spec is not loose' "$WORK/source-only.out"
expect_without '人工票待做' 'default output omits the human-only hygiene line' "$WORK/source-only.out"
expect_has '- #1130 0/2 空闲 Mixed source and execution spec [票：#1131 #1133] → /implement-spec-split 1130' \
  'a mixed Spec with an execution Ticket beside the source stays implementable' "$WORK/source-only.out"
expect_has '- #1140 0/2 空闲 Mixed childless spec [票：#1141 #1142] → /implement-spec-split 1140' \
  'a source beside a childless map implementation ticket stays implementable' "$WORK/source-only.out"
expect_has '- #1150 0/2 空闲 Mixed blocked source spec [票：#1151 #1152] → /implement-spec-split 1150' \
  'a mixed Spec with one blocked and one free Ticket is not stuck as a whole (unchanged)' "$WORK/source-only.out"
expect_section_without '可以实现' '被卡住：#1153' \
  'a mixed Spec is only stuck when every open Ticket is blocked (unchanged)' "$WORK/source-only.out"
for number in 1130 1140 1150; do
  expect_section_without '有规格、未拆票' "#${number} " \
    "mixed spec #${number} is not listed under 有规格、未拆票" "$WORK/source-only.out"
done

run_source_status "$WORK/source-only-all.out" --all
expect_exit 0 "source-only --all scan succeeds"
for number in 1100 1102 1105 1110 1120; do
  expect_has "- #${number} " "source-only spec #${number} is listed under --all too" "$WORK/source-only-all.out"
  expect_section_without '状态没收尾' "#${number} " \
    "source-only spec #${number} is not reported under 状态没收尾" "$WORK/source-only-all.out"
done
expect_section_without '状态没收尾' '#1121 ' \
  'the human Ticket beside a source is not reported as 人工票待做 (the two rules exclude each other)' "$WORK/source-only-all.out"
expect_section_without '散票' '#1101 ' 'the source of a source-only Spec is not loose under --all' "$WORK/source-only-all.out"
expect_section_without '规格已落地、源票未关' '#1101 ' \
  'the source of an open source-only Spec is not listed to close' "$WORK/source-only-all.out"

run_source_status "$WORK/source-only-order.out" --order --parallel 20 --cmd-suffix ''
expect_exit 0 "source-only order succeeds"
expect_has ' 1. #1130 Mixed source and execution spec → /implement-spec-split 1130' \
  'the mixed Spec enters the order' "$WORK/source-only-order.out"
expect_has ' 3. #1150 Mixed blocked source spec → /implement-spec-split 1150（另需 #1153）' \
  'the mixed Spec with a blocked source keeps that blocker as a standalone note in the order' "$WORK/source-only-order.out"
for number in 1100 1102 1105 1110 1120; do
  expect_without "#${number}" "source-only spec #${number} is absent from the order" "$WORK/source-only-order.out"
done

run_source_status "$WORK/source-only-order.json" --order --parallel 20 --json
expect_exit 0 "source-only order JSON succeeds"
node - "$WORK/source-only-order.json" > "$WORK/source-only-order-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
// The mixed blocked Spec is in wave 1 with a `另需` note: its extra blocker
// is a standalone issue, not a Spec it must wait for.
assert.deepStrictEqual(plan.wave1.map((item) => [item.spec, item.note]), [[1130, ''], [1140, ''], [1150, '另需 #1153']]);
assert.deepStrictEqual(plan.later, []);
assert.deepStrictEqual(plan.standalone, [1153]);
for (const number of [1100, 1102, 1105, 1110, 1120]) {
  if (JSON.stringify(plan).includes(`"spec": ${number}`)) throw new Error(`source-only spec ${number} entered the order`);
}
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON holds the mixed Specs and no source-only Spec"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/source-only-order-check.txt"

run_source_status "$WORK/source-only-graph.json" --graph
expect_exit 0 "source-only graph succeeds"
node - "$WORK/source-only-graph.json" > "$WORK/source-only-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
// Source-only Specs: `needs_tickets` / `source_only`, never `ready`, their
// source tickets kept and flagged, no claim, no blockers of their own.
for (const n of [1100, 1102, 1105, 1110, 1120]) {
  assert.strictEqual(spec(n).status, 'needs_tickets', `#${n} status`);
  assert.strictEqual(spec(n).source_only, true, `#${n} source_only`);
  assert.strictEqual(spec(n).pending_only, false, `#${n} pending_only`);
  assert.strictEqual(spec(n).human_only, false, `#${n} human_only`);
  assert.strictEqual(spec(n).state, 'open');
  assert.strictEqual(spec(n).has_tickets, true, `#${n} has_tickets`);
  assert.strictEqual(spec(n).claim, null);
  assert.deepStrictEqual(spec(n).depends_on, []);
  assert.deepStrictEqual(spec(n).extra_blockers, []);
}
assert.deepStrictEqual(spec(1100).tickets.map((t) => [t.number, t.state, t.source, t.ready_for_agent]), [[1101, 'open', true, true]]);
assert.strictEqual(spec(1100).tickets_total, 1);
assert.strictEqual(spec(1100).tickets_closed, 0);
// A closed source is no implementation (#83 registers open Tickets only), so
// it is not a Ticket of its Spec: the Spec is still source-only.
assert.deepStrictEqual(spec(1102).tickets.map((t) => [t.number, t.state, t.source]), [[1103, 'open', true]]);
assert.strictEqual(spec(1102).tickets_total, 1);
assert.strictEqual(spec(1102).tickets_closed, 0);
assert.deepStrictEqual(spec(1105).tickets.map((t) => [t.number, t.state, t.source]), [[1106, 'open', true]]);
assert.deepStrictEqual(spec(1110).tickets.map((t) => [t.number, t.shelved, t.source]), [[1111, false, true], [1112, true, false]]);
assert.deepStrictEqual(spec(1120).tickets.map((t) => [t.number, t.human, t.source]), [[1121, false, true], [1122, true, false]]);
// A source is flagged whether or not it carries ready-for-agent: the label
// does not make it an execution Ticket.
assert.strictEqual(spec(1100).tickets[0].source, true);
// Mixed Specs stay `ready` with no flag; their map ticket is not a source.
for (const n of [1130, 1140, 1150]) {
  assert.strictEqual(spec(n).status, 'ready', `#${n} status`);
  assert.strictEqual(spec(n).source_only, false, `#${n} source_only`);
  assert.strictEqual(spec(n).human_only, false);
  assert.strictEqual(spec(n).pending_only, false);
}
assert.deepStrictEqual(spec(1130).tickets.map((t) => [t.number, t.source]), [[1131, true], [1133, false]]);
// A Spec hangs under a map through its 地图 line or as a map's child, not
// through a map implementation its 实现票 line names.
assert.strictEqual(spec(1130).map, null);
assert.deepStrictEqual(spec(1140).tickets.map((t) => [t.number, t.source]), [[1141, true], [1142, false]]);
assert.strictEqual(spec(1140).map, 1191);
assert.deepStrictEqual(spec(1150).tickets.map((t) => [t.number, t.source]), [[1151, true], [1152, false]]);
assert.deepStrictEqual(spec(1150).extra_blockers, [1153]);
// A source-only Spec hangs under no map.
for (const n of [1100, 1102, 1105, 1110, 1120, 1150]) assert.strictEqual(spec(n).map, null, `#${n} map`);
assert.deepStrictEqual(graph.counts.specs, {
  total: 8, landed: 0, needs_tickets: 5, ready: 3, running: 0, interrupted: 0, shelved: 0, pending: 0,
});
// next_wave is the order's (two concurrent Specs by default): no source-only
// Spec, the third mixed Spec after the first two.
assert.deepStrictEqual(graph.next_wave.wave1.map((item) => item.spec), [1130, 1140]);
assert.deepStrictEqual(graph.next_wave.later.map((item) => [item.spec, item.note]), [[1150, '另需 #1153']]);
assert.deepStrictEqual(graph.next_wave.standalone, [1153]);
NODE
RUN_EXIT=$?
expect_exit 0 "graph marks source-only specs needs_tickets and keeps their source tickets"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/source-only-graph-check.txt"
expect_has 'all loose source tickets is in neither' \
  'help says a source-only Spec is in neither 可以实现 nor --order' "$WORK/help.out"
expect_has 'it is `needs_tickets`' \
  'help says a source-only Spec is needs_tickets in the graph' "$WORK/help.out"
expect_has 'and is listed under 有规格、未拆票' \
  'help says a source-only Spec is listed under 有规格、未拆票' "$WORK/help.out"
expect_has '(a Spec whose open tickets are all Pending tickets, or all loose' \
  'help says a source-only Spec is not in the --order' "$WORK/help.out"
expect_has 'source tickets is in neither' \
  'help says a source-only Spec is in neither 可以实现 nor --order under --all' "$WORK/help.out"

# A `shared-counter` execution ticket bumps a shared counter (GLOSSARY.md).
# The graph carries the label as a ticket-level flag so that frontier.sh reads
# the same judgement on every path that builds ticket records: an open Spec, a
# landed Spec, a shelved-only Spec and a legacy parent. The board renders only
# `human` and `shelved`, not this flag.
COUNTER_FIXTURE=$WORK/counter-fixture
mkdir -p "$COUNTER_FIXTURE" || exit 1

COUNTER_FIXTURE=$COUNTER_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.COUNTER_FIXTURE;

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

const issues = [
  issue(700, 'Mixed counter spec', 'open', [], '## Problem Statement\nMixed counter.', sub(3, 0)),
  issue(701, 'Plain ticket', 'open', ['ready-for-agent']),
  issue(702, 'Counter ticket', 'open', ['ready-for-agent', 'shared-counter']),
  issue(703, 'Human counter ticket', 'open', ['ready-for-human', 'shared-counter']),
  issue(710, 'Landed counter spec', 'closed', [], '## Problem Statement\nLanded counter.', sub(1, 1)),
  issue(711, 'Done counter ticket', 'closed', ['ready-for-agent', 'shared-counter']),
  issue(720, 'Shelved counter spec', 'open', [], '## Problem Statement\nShelved counter.', sub(1, 0)),
  issue(721, '【搁置】Shelved counter ticket', 'open', ['ready-for-agent', 'shared-counter']),
  issue(730, 'Legacy counter spec', 'open', [], 'Old parent shape', sub(1, 0)),
  issue(731, 'Legacy counter ticket', 'open', ['ready-for-agent', 'shared-counter']),
];

const responses = {
  'sub-700': [issues[1], issues[2], issues[3]],
  'sub-710': [issues[5]],
  'sub-720': [issues[7]],
  'sub-730': [issues[9]],
  'blocker-701': [],
  'blocker-702': [],
  'blocker-703': [],
  'blocker-731': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_counter_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$COUNTER_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_counter_status "$WORK/counter-graph.json" --graph
expect_exit 0 "shared-counter graph succeeds"
node - "$WORK/counter-graph.json" > "$WORK/counter-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
const ticket = (n, t) => spec(n).tickets.find((item) => item.number === t);
// Every ticket record carries the flag; it is the `shared-counter` label.
assert.strictEqual(ticket(700, 701).shared_counter, false);
assert.strictEqual(ticket(700, 702).shared_counter, true);
assert.strictEqual(ticket(700, 703).shared_counter, true);
assert.strictEqual(ticket(700, 703).human, true);
assert.deepStrictEqual(
  spec(700).tickets.map((t) => [t.number, t.shared_counter]),
  [[701, false], [702, true], [703, true]],
);
assert.strictEqual(ticket(710, 711).shared_counter, true);
assert.strictEqual(ticket(720, 721).shared_counter, true);
assert.strictEqual(ticket(720, 721).shelved, true);
assert.strictEqual(ticket(730, 731).shared_counter, true);
assert.strictEqual(spec(730).kind, 'legacy');
// None of these Tickets is a loose source ticket (the fixtures are Specs with
// sub-issues, a landed Spec and a legacy parent): the flag is false on every path.
for (const t of [...spec(700).tickets, ...spec(710).tickets, ...spec(720).tickets, ...spec(730).tickets]) {
  assert.strictEqual(t.source, false);
}
NODE
RUN_EXIT=$?
expect_exit 0 "graph carries shared-counter as a ticket-level flag on every path"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/counter-graph-check.txt"
expect_has 'shared_counter' 'help documents the shared_counter graph flag' "$WORK/help.out"
expect_has 'shelved, human, ready_for_agent, on_hold, shared_counter, source}' 'help lists the source graph flag among the ticket fields' "$WORK/help.out"
expect_has 'not an execution Ticket.' 'help says a source flag marks a ticket that is not an execution Ticket' "$WORK/help.out"

# An open Ticket without `ready-for-agent` waits for a person's triage (票 #86).
# The graph carries the label as a ticket-level flag, `ready_for_agent`, on
# every path that builds ticket records — an open Spec, a landed Spec, a
# shelved-only Spec, a legacy parent and a map — so that frontier.sh and
# landing-check.sh read one judgement. The flag is the label and nothing else:
# it does not follow the state, `ready-for-human`, or another triage label
# beside it. The board renders neither it nor `shared_counter`.
# So does a Ticket that carries one of `needs-info`, `needs-triage` or `wontfix`
# beside `ready-for-agent` (票 #86, review r2): the graph reports those three
# labels as one flag, `on_hold`, on the same five paths. It is the labels and
# nothing else either — it does not follow `ready-for-human`, which a human
# Ticket keeps to itself, or the state — and which of the two flags wins is not
# the graph's to decide: scripts/lib-graph.sh reads a Ticket with either reason
# as one that waits for triage.
LABEL_FIXTURE=$WORK/label-fixture
mkdir -p "$LABEL_FIXTURE" || exit 1

LABEL_FIXTURE=$LABEL_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.LABEL_FIXTURE;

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

const openTickets = [
  issue(951, 'Ready ticket', 'open', ['ready-for-agent']),
  issue(952, 'Unlabelled ticket', 'open', []),
  issue(953, 'Needs info ticket', 'open', ['needs-info']),
  issue(954, 'Human ticket', 'open', ['ready-for-human']),
  issue(955, 'Ready ticket that needs info', 'open', ['ready-for-agent', 'needs-info']),
  issue(956, 'Ready ticket that needs triage', 'open', ['ready-for-agent', 'needs-triage']),
  issue(957, 'Ready ticket marked wontfix', 'open', ['ready-for-agent', 'wontfix']),
  issue(958, 'Human ticket that needs info', 'open', ['ready-for-human', 'needs-info']),
  // Shelved by the body alone (第 62 条遗留 ②, 票 #91): an open Spec's ticket
  // record carries no body, so the graph must keep the verdict it was given.
  issue(959, 'Body-shelved ready ticket', 'open', ['ready-for-agent'], '状态：搁置'),
];
const doneTickets = [
  issue(961, 'Done ready ticket', 'closed', ['ready-for-agent']),
  issue(962, 'Done unlabelled ticket', 'closed', []),
  issue(963, 'Done needs info ticket', 'closed', ['needs-info']),
];
const shelvedTickets = [
  issue(971, '【搁置】Shelved ready ticket', 'open', ['ready-for-agent']),
  issue(972, '【搁置】Shelved unlabelled ticket', 'open', []),
  issue(973, '【搁置】Shelved needs info ticket', 'open', ['needs-info']),
];
const legacyTickets = [
  issue(981, 'Legacy ready ticket', 'open', ['ready-for-agent']),
  issue(982, 'Legacy unlabelled ticket', 'open', []),
  issue(983, 'Legacy ticket that needs info', 'open', ['ready-for-agent', 'needs-info']),
  // The English status line shelves too; a body that only mentions shelving
  // in prose does not (第 62 条遗留 ②).
  issue(984, 'Legacy body-shelved ticket', 'open', [], 'Status: shelved until the map is drawn.'),
  issue(985, 'Legacy ticket mentioning shelving in prose', 'open', ['ready-for-agent'], 'The map was 搁置 once.\n状态：进行中'),
];
const mapTickets = [
  issue(991, 'Map ready ticket', 'open', ['ready-for-agent']),
  issue(992, 'Map unlabelled ticket', 'open', []),
  issue(993, 'Map ticket that needs triage', 'open', ['ready-for-agent', 'needs-triage']),
];

const issues = [
  issue(950, 'Triaged spec', 'open', [], '## Problem Statement\nLabels.', sub(openTickets.length, 0)),
  ...openTickets,
  issue(960, 'Landed triaged spec', 'closed', [], '## Problem Statement\nLanded.', sub(doneTickets.length, doneTickets.length)),
  ...doneTickets,
  issue(970, 'Shelved triaged spec', 'open', [], '## Problem Statement\nShelved.', sub(shelvedTickets.length, 0)),
  ...shelvedTickets,
  issue(980, 'Legacy triaged spec', 'open', [], 'Old parent shape', sub(legacyTickets.length, 0)),
  ...legacyTickets,
  issue(990, 'Ticket map', 'open', ['wayfinder:map'], 'Destination.', sub(mapTickets.length, 0)),
  ...mapTickets,
];

const responses = {
  'sub-950': openTickets,
  'sub-960': doneTickets,
  'sub-970': shelvedTickets,
  'sub-980': legacyTickets,
  'sub-990': mapTickets,
  'blocker-951': [],
  'blocker-952': [],
  'blocker-953': [],
  'blocker-954': [],
  'blocker-955': [],
  'blocker-956': [],
  'blocker-957': [],
  'blocker-958': [],
  'blocker-959': [],
  'blocker-981': [],
  'blocker-982': [],
  'blocker-983': [],
  'blocker-984': [],
  'blocker-985': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_label_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$LABEL_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_label_status "$WORK/label-graph.json" --graph
expect_exit 0 "ready-for-agent graph succeeds"
node - "$WORK/label-graph.json" > "$WORK/label-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
const flags = (tickets) => tickets.map((t) => [t.number, t.ready_for_agent]);
// Every ticket record carries the flag; it is the `ready-for-agent` label.
assert.deepStrictEqual(flags(spec(950).tickets), [
  [951, true], [952, false], [953, false], [954, false], [955, true], [956, true], [957, true], [958, false],
  [959, true]]);
assert.strictEqual(spec(960).status, 'landed');
assert.deepStrictEqual(flags(spec(960).tickets), [[961, true], [962, false], [963, false]]);
assert.strictEqual(spec(970).status, 'shelved');
assert.deepStrictEqual(flags(spec(970).tickets), [[971, true], [972, false], [973, false]]);
assert.strictEqual(spec(980).kind, 'legacy');
assert.deepStrictEqual(flags(spec(980).tickets), [[981, true], [982, false], [983, true], [984, false], [985, true]]);
assert.deepStrictEqual(flags(graph.maps.find((map) => map.number === 990).tickets), [[991, true], [992, false], [993, true]]);
// The flag is the label alone. It does not follow `ready-for-human`, which is
// read apart, or a triage label held beside `ready-for-agent`: #955, #956 and
// #957 carry one and keep the flag; #954 and #958 are human Tickets.
assert.strictEqual(spec(950).tickets.find((t) => t.number === 954).human, true);
assert.strictEqual(spec(950).tickets.find((t) => t.number === 955).human, false);
// Reading the label changes no classification of this script: the Spec with
// unlabelled Tickets is listed as before.
assert.strictEqual(spec(950).status, 'ready');
assert.strictEqual(spec(950).human_only, false);
NODE
RUN_EXIT=$?
expect_exit 0 "graph carries ready-for-agent as a ticket-level flag on every path"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/label-graph-check.txt"
node - "$WORK/label-graph.json" > "$WORK/hold-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
const mapTickets = (n) => graph.maps.find((map) => map.number === n).tickets;
const holds = (tickets) => tickets.map((t) => [t.number, t.on_hold]);
// Every ticket record carries the flag on the same five paths; it is one of
// the three labels that hold a Ticket for a person, whichever of them it is.
assert.deepStrictEqual(holds(spec(950).tickets), [
  [951, false], [952, false], [953, true], [954, false], [955, true], [956, true], [957, true], [958, true],
  [959, false]]);
assert.deepStrictEqual(holds(spec(960).tickets), [[961, false], [962, false], [963, true]]);
assert.deepStrictEqual(holds(spec(970).tickets), [[971, false], [972, false], [973, true]]);
assert.deepStrictEqual(holds(spec(980).tickets), [[981, false], [982, false], [983, true], [984, false], [985, false]]);
assert.deepStrictEqual(holds(mapTickets(990)), [[991, false], [992, false], [993, true]]);
// The flag is the labels alone: it stays on a Ticket that is `ready-for-human`
// or shelved as well, and on a closed one; which of `ready_for_agent` and
// `on_hold` a reader lets win is left to scripts/lib-graph.sh, not the graph.
assert.strictEqual(spec(950).tickets.find((t) => t.number === 958).human, true);
assert.strictEqual(spec(970).tickets.find((t) => t.number === 973).shelved, true);
assert.strictEqual(spec(960).tickets.find((t) => t.number === 963).state, 'closed');
assert.strictEqual(spec(960).status, 'landed');
// Reading the labels changes no classification of this script: the open Spec
// is listed as before, whatever its Tickets carry beside `ready-for-agent`.
assert.strictEqual(spec(950).status, 'ready');
assert.strictEqual(spec(950).human_only, false);
NODE
RUN_EXIT=$?
expect_exit 0 "graph carries on_hold as a ticket-level flag on every path"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/hold-graph-check.txt"
# 第 62 条遗留 ② (票 #91): an open Spec's and a legacy parent's ticket records
# carry no body, so a Ticket shelved by its body alone (状态：搁置 / Status:
# shelved) used to lose the verdict on the way into the graph — it showed as
# not shelved, went into a frontier and counted against a landing. The verdict
# `ticketRecord` read is kept; the title/body test still serves the raw-issue
# paths. Positive and negative cases, both paths.
node - "$WORK/label-graph.json" > "$WORK/shelved-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
const ticket = (n, t) => spec(n).tickets.find((item) => item.number === t);
// Positive: shelved by the body alone, on the open-Spec path and on the legacy path.
assert.strictEqual(ticket(950, 959).shelved, true);
assert.strictEqual(ticket(980, 984).shelved, true);
// The flag does not follow: a ready Ticket with nothing shelved about it, and one
// whose body mentions shelving in prose only, stay unshelved.
assert.strictEqual(ticket(950, 951).shelved, false);
assert.strictEqual(ticket(980, 985).shelved, false);
assert.strictEqual(ticket(980, 981).shelved, false);
// Reading the body changes no other flag: #959 is still `ready-for-agent`, and
// the Spec that holds it stays a mixed, implementable Spec.
assert.strictEqual(ticket(950, 959).ready_for_agent, true);
assert.strictEqual(spec(950).status, 'ready');
NODE
RUN_EXIT=$?
expect_exit 0 "graph keeps a body-shelved Ticket shelved on the record paths"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/shelved-graph-check.txt"
expect_has '`ready-for-agent` label, `on_hold` one of the labels that hold a' \
  'help documents the ready_for_agent and on_hold graph flags' "$WORK/help.out"
expect_has 'or when `on_hold` is set whatever else it' \
  'help says a Ticket held by a triage label beside ready-for-agent waits for triage too' "$WORK/help.out"
expect_has '`# decision`' 'help says a Ticket without ready-for-agent is listed under # decision' "$WORK/help.out"

# A 实现票 line may name a loose ticket (#83): the source ticket a Spec was
# drafted from. It is covered like a map implementation ticket — the Ticket of
# a single-ticket Spec, in the graph, out of 散票 — and once every Spec naming
# it has closed, --all lists it under 规格已落地、源票未关 for find-next to close.
# A Spec left with nothing but its source has no execution Ticket (票 #99, 第
# 56 条遗留 ①): it is listed under 有规格、未拆票, not 可以实现, and is
# `needs_tickets` / `source_only` in the graph.
LOOSE_FIXTURE=$WORK/loose-source-fixture
mkdir -p "$LOOSE_FIXTURE" || exit 1

LOOSE_FIXTURE=$LOOSE_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.LOOSE_FIXTURE;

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

const issues = [
  issue(800, 'Open loose-source spec', 'open', [], '## Problem Statement\n实现票：#801。'),
  issue(801, 'Loose source of an open spec', 'open', [], ''),
  issue(810, 'Landed loose-source spec', 'closed', [], '## Problem Statement\n实现票：#811、#812。'),
  issue(811, 'Loose source covered by a landed spec', 'open', ['needs-triage'], ''),
  issue(812, 'Closed loose source of a landed spec', 'closed', [], ''),
  issue(820, 'Landed spec that split its source', 'closed', [], '## Problem Statement\n来自散票的迷雾。\n实现票：#821。', sub(1, 1)),
  issue(821, 'Split loose source covered by a landed spec', 'open', [], ''),
  issue(822, 'Execution ticket of the landed spec', 'closed', [], ''),
  issue(830, 'Landed spec sharing a source', 'closed', [], '## Problem Statement\n实现票：#841。'),
  issue(840, 'Open spec sharing a source', 'open', [], '## Problem Statement\n实现票：#841。'),
  issue(841, 'Loose source shared by an open and a landed spec', 'open', [], ''),
  issue(850, 'Loose ticket without a spec', 'open', ['needs-triage'], ''),
];

const responses = {
  'sub-820': [issues[7]],
  'blocker-801': [],
  'blocker-841': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_loose_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$LOOSE_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_loose_status "$WORK/loose-source.out"
expect_exit 0 "loose-source scan succeeds"
expect_section_without '可以实现' '#800 ' \
  'a Spec naming nothing but a loose ticket is not implementable (票 #99)' "$WORK/loose-source.out"
expect_section_without '可以实现' '#840 ' \
  'a loose source shared with a landed Spec does not make its open Spec implementable either' "$WORK/loose-source.out"
expect_has '- #800 Open loose-source spec → to-tickets' \
  'a Spec naming a loose ticket is a single-ticket Spec under 有规格、未拆票' "$WORK/loose-source.out"
expect_has '- #840 Open spec sharing a source → to-tickets' \
  'the Spec sharing a source with a landed Spec is listed under 有规格、未拆票 too' "$WORK/loose-source.out"
expect_without '规格已落地、源票未关' 'default output omits the landed-source section' "$WORK/loose-source.out"
expect_without '散票' 'default output omits the loose section' "$WORK/loose-source.out"

run_loose_status "$WORK/loose-source-all.out" --all
expect_exit 0 "loose-source --all scan succeeds"
expect_has '规格已落地、源票未关' 'all output includes the landed-source heading' "$WORK/loose-source-all.out"
expect_has '- 散票 #811 Loose source covered by a landed spec 的规格 #810 已关闭，源票还开着 → 关票并留言' \
  'a loose source named only by a landed Spec is listed to close' "$WORK/loose-source-all.out"
expect_has '- 散票 #821 Split loose source covered by a landed spec 的规格 #820 已关闭，源票还开着 → 关票并留言' \
  'a landed Spec that split its own tickets still counts for its source' "$WORK/loose-source-all.out"
expect_section_without '规格已落地、源票未关' '#841 ' \
  'a source still named by an open Spec is not listed to close' "$WORK/loose-source-all.out"
expect_section_without '规格已落地、源票未关' '#812 ' \
  'a closed source is not listed to close' "$WORK/loose-source-all.out"
expect_has '- #850 [needs-triage] Loose ticket without a spec' \
  'a loose ticket named by no Spec is still listed as loose' "$WORK/loose-source-all.out"
expect_section_without '散票' '#801 ' 'the source of an open Spec is not loose' "$WORK/loose-source-all.out"
expect_section_without '散票' '#811 ' 'the source of a landed Spec is not loose' "$WORK/loose-source-all.out"
expect_section_without '散票' '#841 ' 'a source shared with a landed Spec is not loose' "$WORK/loose-source-all.out"
expect_section_without '状态没收尾' '#811 ' \
  'a loose source is not reported as a map implementation ticket' "$WORK/loose-source-all.out"

run_loose_status "$WORK/loose-source-graph.json" --graph
expect_exit 0 "loose-source graph succeeds"
node - "$WORK/loose-source-graph.json" > "$WORK/loose-source-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
// A loose source is its Spec's Ticket in the graph, open and landed alike.
assert.deepStrictEqual(spec(800).tickets.map((t) => [t.number, t.state]), [[801, 'open']]);
// A Spec left with nothing but its source has no execution Ticket (票 #99):
// `needs_tickets` / `source_only`, not `ready`, its source ticket still counted.
assert.strictEqual(spec(800).status, 'needs_tickets');
assert.strictEqual(spec(800).source_only, true);
assert.strictEqual(spec(800).pending_only, false);
assert.strictEqual(spec(800).human_only, false);
assert.strictEqual(spec(800).has_tickets, true);
assert.strictEqual(spec(800).tickets_total, 1);
assert.strictEqual(spec(800).tickets_closed, 0);
assert.strictEqual(spec(800).claim, null);
assert.deepStrictEqual(spec(840).tickets.map((t) => [t.number, t.state]), [[841, 'open']]);
assert.strictEqual(spec(840).status, 'needs_tickets');
assert.strictEqual(spec(840).source_only, true);
// While its Spec is open, a loose source carries the `source` flag, which
// frontier.sh and landing-check.sh read: it is the Spec's Ticket but not an
// execution Ticket (票 #78).
assert.deepStrictEqual(spec(800).tickets.map((t) => [t.number, t.source]), [[801, true]]);
assert.deepStrictEqual(spec(840).tickets.map((t) => [t.number, t.source]), [[841, true]]);
assert.deepStrictEqual(spec(810).tickets.map((t) => [t.number, t.state]), [[811, 'open'], [812, 'closed']]);
assert.strictEqual(spec(810).tickets_closed, 1);
assert.strictEqual(spec(810).source_only, false);
assert.deepStrictEqual(spec(820).tickets.map((t) => [t.number, t.state]), [[822, 'closed']]);
assert.deepStrictEqual(spec(830).tickets.map((t) => [t.number, t.state]), [[841, 'open']]);
for (const n of [800, 810, 820, 830, 840]) assert.strictEqual(spec(n).map, null);
assert.deepStrictEqual(graph.counts.specs, {total: 5, landed: 3, needs_tickets: 2, ready: 0, running: 0, interrupted: 0, shelved: 0, pending: 0});
assert.deepStrictEqual(graph.counts.tickets, {total: 5, closed: 2});
assert.deepStrictEqual(graph.loose_specs, [800, 810, 820, 830, 840]);
// next_wave is the order's: a source-only Spec enters no wave.
assert.deepStrictEqual(graph.next_wave.wave1, []);
assert.deepStrictEqual(graph.next_wave.later, []);
NODE
RUN_EXIT=$?
expect_exit 0 "graph counts a loose source as its Spec's Ticket and marks its Spec source-only"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/loose-source-graph-check.txt"

run_loose_status "$WORK/loose-source-order.json" --order --parallel 20 --json
expect_exit 0 "loose-source order JSON succeeds"
node - "$WORK/loose-source-order.json" > "$WORK/loose-source-order-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
assert.deepStrictEqual(plan.wave1, []);
assert.deepStrictEqual(plan.later, []);
NODE
RUN_EXIT=$?
expect_exit 0 "order JSON keeps both loose-source Specs out of the waves (票 #99)"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/loose-source-order-check.txt"

# The loose-source rule (#83) has guards, and the source ticket's own flags
# decide where its Spec lands. Only a line that starts with the 实现票 label
# names a source ticket: prose that mentions the label mid-line changes
# nothing, whether that Spec is open or landed, and a landed Spec that only
# narrates a source is not named when the source is listed to close. A line
# that names another issue's child (here an open Spec's execution tickets)
# names no source either. A source with unfinished children keeps the role
# the scanner gave it, a legacy parent; a shelved or ready-for-human source
# keeps its Spec out of 可以实现.
LOOSE_GUARD_FIXTURE=$WORK/loose-guard-fixture
mkdir -p "$LOOSE_GUARD_FIXTURE" || exit 1

LOOSE_GUARD_FIXTURE=$LOOSE_GUARD_FIXTURE node > /dev/null <<'NODE'
const fs = require('fs');
const directory = process.env.LOOSE_GUARD_FIXTURE;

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

const issues = [
  issue(860, 'Loose ticket narrated mid-line', 'open', ['needs-triage'], ''),
  issue(861, 'Loose ticket narrated by a landed spec', 'open', [], ''),
  issue(862, 'Spec narrating a loose ticket', 'open', [], '## Problem Statement\n这个功能拆成 实现票：#860 之后再做。'),
  issue(863, 'Landed spec narrating loose tickets', 'closed', [], '## Problem Statement\n当时讨论过 实现票：#861 的拆法，也提到 实现票：#865。'),
  issue(864, 'Landed spec owning a narrated source', 'closed', [], '## Problem Statement\n实现票：#865。'),
  issue(865, 'Source owned by one landed spec, narrated by another', 'open', [], ''),
  issue(870, 'Spec owning the misnamed tickets', 'open', [], '## Problem Statement\nOwn children.', sub(2, 0)),
  issue(871, 'Execution ticket misnamed by an open spec', 'open', ['ready-for-agent'], ''),
  issue(872, 'Execution ticket misnamed by a landed spec', 'open', ['ready-for-agent'], ''),
  issue(873, 'Spec misnaming an execution ticket', 'open', [], '## Problem Statement\n实现票：#871。'),
  issue(874, 'Landed spec misnaming an execution ticket', 'closed', [], '## Problem Statement\n实现票：#872。'),
  issue(880, 'Spec of a source with children', 'open', [], '## Problem Statement\n实现票：#881。'),
  issue(881, 'Source with unfinished children', 'open', [], '', sub(1, 0)),
  issue(882, 'Child of the source', 'open', ['ready-for-agent'], ''),
  issue(883, 'Spec of a shelved source', 'open', [], '## Problem Statement\n实现票：#884。'),
  issue(884, '【搁置】Shelved source', 'open', [], ''),
  issue(885, 'Spec of a human source', 'open', [], '## Problem Statement\n实现票：#886。'),
  issue(886, 'Human source', 'open', ['ready-for-human'], ''),
];

const responses = {
  'sub-870': [
    issue(871, 'Execution ticket misnamed by an open spec', 'open', ['ready-for-agent'], ''),
    issue(872, 'Execution ticket misnamed by a landed spec', 'open', ['ready-for-agent'], ''),
  ],
  'sub-881': [issue(882, 'Child of the source', 'open', ['ready-for-agent'], '')],
  'blocker-871': [],
  'blocker-872': [],
  'blocker-882': [],
  'blocker-886': [],
};

fs.writeFileSync(`${directory}/issues.json`, JSON.stringify(issues, null, 2));
for (const [name, value] of Object.entries(responses)) {
  fs.writeFileSync(`${directory}/${name}.json`, JSON.stringify(value, null, 2));
}
NODE

run_loose_guard_status() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env FIXTURE_DIR="$LOOSE_GUARD_FIXTURE" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

run_loose_guard_status "$WORK/loose-guard.out"
expect_exit 0 "loose-guard scan succeeds"
expect_has '- #862 Spec narrating a loose ticket → to-tickets' \
  'a 实现票 label mentioned mid-line leaves the Spec needing tickets' "$WORK/loose-guard.out"
expect_has '- #873 Spec misnaming an execution ticket → to-tickets' \
  "a 实现票 line naming another Spec's execution ticket leaves the Spec needing tickets" "$WORK/loose-guard.out"
expect_has '- #880 Spec of a source with children → to-tickets' \
  'a source with children of its own leaves the Spec needing tickets' "$WORK/loose-guard.out"
expect_has '- #881 0/1 空闲 Source with unfinished children [票：#882] → /implement-spec-split 881' \
  'a source with unfinished children keeps its legacy parent role' "$WORK/loose-guard.out"
expect_section_without '可以实现' '#862 ' 'a Spec narrating a loose ticket is not implementable' "$WORK/loose-guard.out"
expect_section_without '可以实现' '#873 ' "a Spec misnaming an execution ticket is not implementable" "$WORK/loose-guard.out"
expect_section_without '可以实现' '#880 ' 'a Spec of a source with children is not implementable' "$WORK/loose-guard.out"
expect_section_without '可以实现' '#883 ' 'a Spec whose only source is shelved is not implementable' "$WORK/loose-guard.out"
expect_section_without '可以实现' '#885 ' 'a Spec whose only source is ready-for-human is not implementable' "$WORK/loose-guard.out"

run_loose_guard_status "$WORK/loose-guard-all.out" --all
expect_exit 0 "loose-guard --all scan succeeds"
expect_has '- #860 [needs-triage] Loose ticket narrated mid-line' \
  'a ticket the prose mentions mid-line is still loose' "$WORK/loose-guard-all.out"
expect_has '- #861 Loose ticket narrated by a landed spec' \
  'a ticket a landed Spec narrates mid-line is still loose' "$WORK/loose-guard-all.out"
expect_section_without '规格已落地、源票未关' '#861 ' \
  'a ticket only a landed Spec narrates is not listed to close' "$WORK/loose-guard-all.out"
expect_has '- 散票 #865 Source owned by one landed spec, narrated by another 的规格 #864 已关闭，源票还开着 → 关票并留言' \
  'a landed Spec that only narrates a source is not named as its Spec' "$WORK/loose-guard-all.out"
expect_section_without '规格已落地、源票未关' '#87' \
  "another Spec's execution ticket is never listed to close, landed Spec or not" "$WORK/loose-guard-all.out"
expect_has '- 规格 #883 Spec of a shelved source：未关执行票只剩搁置票 #884，可关闭规格（核对后由用户确认）' \
  'a Spec whose only source is shelved is reported as closable' "$WORK/loose-guard-all.out"
expect_has '- 规格 #885 Spec of a human source：人工票待做：#886 → 由人工完成，agent 不派发' \
  'a Spec whose only source is ready-for-human is reported human-only' "$WORK/loose-guard-all.out"

run_loose_guard_status "$WORK/loose-guard-graph.json" --graph
expect_exit 0 "loose-guard graph succeeds"
node - "$WORK/loose-guard-graph.json" > "$WORK/loose-guard-graph-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const graph = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const spec = (n) => graph.specs.find((item) => item.number === n);
assert.strictEqual(spec(862).status, 'needs_tickets');
assert.strictEqual(spec(873).status, 'needs_tickets');
// The source with children is a legacy Spec of its own, not a Ticket of #880.
assert.strictEqual(spec(880).status, 'needs_tickets');
assert.strictEqual(spec(880).has_tickets, false);
assert.deepStrictEqual(spec(880).tickets, []);
assert.strictEqual(spec(881).kind, 'legacy');
assert.deepStrictEqual(spec(881).tickets.map((t) => t.number), [882]);
assert.deepStrictEqual(spec(870).tickets.map((t) => t.number), [871, 872]);
assert.strictEqual(spec(883).status, 'shelved');
assert.deepStrictEqual(spec(883).tickets.map((t) => [t.number, t.shelved]), [[884, true]]);
assert.strictEqual(spec(885).status, 'human');
assert.strictEqual(spec(885).human_only, true);
assert.deepStrictEqual(spec(885).tickets.map((t) => [t.number, t.human]), [[886, true]]);
// The flag follows the path that made the Ticket, not the issue: #884 and
// #886 are the sources of Specs without sub-issues (shelved-only and
// human-only, both open), so each is flagged; #871 and #872 are execution
// tickets of #870 that other Specs' lines misname, and #882 a legacy parent's
// child, so none of them is.
assert.deepStrictEqual(spec(883).tickets.map((t) => [t.number, t.source]), [[884, true]]);
assert.deepStrictEqual(spec(885).tickets.map((t) => [t.number, t.source]), [[886, true]]);
assert.deepStrictEqual(spec(870).tickets.map((t) => [t.number, t.source]), [[871, false], [872, false]]);
assert.strictEqual(spec(881).tickets[0].source, false);
NODE
RUN_EXIT=$?
expect_exit 0 "graph keeps guarded Specs unimplemented and flags shelved and human sources"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/loose-guard-graph-check.txt"

run_loose_guard_status "$WORK/loose-guard-order.json" --order --parallel 20 --json
expect_exit 0 "loose-guard order JSON succeeds"
node - "$WORK/loose-guard-order.json" > "$WORK/loose-guard-order-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const plan = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
assert.deepStrictEqual(plan.wave1.map((item) => item.spec), [870, 881]);
assert.deepStrictEqual(plan.later, []);
NODE
RUN_EXIT=$?
expect_exit 0 "order enters only the Spec with own tickets and the legacy parent"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/loose-guard-order-check.txt"

(
  cd "$REPO" || exit 125
  env FIXTURE_DIR="$FIXTURE" FAKE_GH_FAIL=1 PATH="$BIN:$PATH" \
    bash "$SCRIPT" --repo test/repo
) > "$WORK/gh-failure.out" 2> "$WORK/gh-failure.err"
RUN_EXIT=$?
expect_exit 1 "gh failure exits nonzero"
expect_has 'gh api failed while listing issues' 'gh failure names the failing stage' "$WORK/gh-failure.err"

# 票 #231 审查 P2: every successful pipeline_node mode writes through emit(),
# which exits from the write callback. A call site that went back to "write,
# then exit at once" would add a second process.stdout.write( inside the
# heredoc, so this structural pin reddens without needing a payload large
# enough to drop bytes.
node - "$SCRIPT" > "$WORK/pipeline-node-heredoc.js" 2> "$WORK/pipeline-node-heredoc.err" <<'NODE'
const fs = require('fs');
const lines = fs.readFileSync(process.argv[2], 'utf8').split('\n');
const start = lines.findIndex((line) => /<<'NODE'\s*$/.test(line));
if (start < 0) throw new Error('pipeline_node heredoc start not found');
const end = lines.findIndex((line, index) => index > start && line === 'NODE');
if (end < 0) throw new Error('pipeline_node heredoc end not found');
process.stdout.write(lines.slice(start + 1, end).join('\n'));
NODE
RUN_EXIT=$?
expect_exit 0 "the pipeline_node heredoc is found"

node - "$WORK/pipeline-node-heredoc.js" > "$WORK/pipeline-node-check.txt" 2>&1 <<'NODE'
const fs = require('fs');
const assert = require('assert');
const heredoc = fs.readFileSync(process.argv[2], 'utf8');
const writes = heredoc.split('\n').filter((line) => line.includes('process.stdout.write('));
assert.strictEqual(writes.length, 1,
  `the heredoc must hold one process.stdout.write(, found ${writes.length}`);
const emitStart = heredoc.indexOf('function emit(text) {');
assert.ok(emitStart >= 0, 'function emit is not in the heredoc');
const emitEnd = heredoc.indexOf('\n}', emitStart);
assert.ok(emitEnd > emitStart, 'function emit has no closing brace on its own line');
assert.ok(heredoc.slice(emitStart, emitEnd).includes(writes[0]),
  'process.stdout.write( is not inside function emit');
NODE
RUN_EXIT=$?
expect_exit 0 "the only stdout write in pipeline_node sits inside emit()"
[ "$RUN_EXIT" -eq 0 ] || cat "$WORK/pipeline-node-check.txt"

# Every run above put the refusing `orca` on PATH; none may have reached it.
if [ -s "$ORCA_GUARD_LOG" ]; then
  record FAIL 'no run calls the orca on PATH instead of ISS_ORCA' "$(cat "$ORCA_GUARD_LOG")"
else
  record PASS 'no run calls the orca on PATH instead of ISS_ORCA'
fi

summary
exit "$FAILED"
