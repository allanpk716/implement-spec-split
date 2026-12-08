#!/usr/bin/env bash
# Isolated fake-gh tests for find-next/scripts/make-batch-briefs.sh.

set -u

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT=$ROOT/find-next/scripts/make-batch-briefs.sh
# The module builds the paths it prints and writes with node's path.resolve and
# path.join, the OS-native separator (backslash on Windows); compare against
# that same form, platform_win_path off Windows is the path unchanged.
# shellcheck source=../../scripts/lib-platform.sh
source "$ROOT/scripts/lib-platform.sh"
TMP_BASE=${TMPDIR:-/tmp}
WORK=$(mktemp -d "${TMP_BASE%/}/make-batch-briefs-test.XXXXXX")
WORK=${WORK%/}
REPO=$WORK/repo
BIN=$WORK/bin
SKILLS=$WORK/skills-root
LOG=$WORK/gh.log
# The shared-counter rule and its label clause as the Brief templates word them
# (MAINTAINING 第 46 条); every drafted Brief is checked for both.
COUNTER_RULE='会改同一处计数器的执行票按顺序挂 `blocked_by` 链，本组内写 `T<n>`，后一张等前一张，不是全部等第一张'
COUNTER_LABEL_RULE='并给这些票在清单 `labels` 里写上 `shared-counter`'
# The ops-ticket entry of the three drafting templates (MAINTAINING 第 61 条, 规格
# #58 票 #68) as they word it: an execution ticket that needs this machine, a real
# environment, a remote server or a real device is not a human ticket but an ops
# ticket, and a step that would need a loosened permission is a loosening that
# is only recorded. Every drafted Brief is checked for these sentences, and the
# entry itself is compared across the three kinds of Brief (see the end).
OPS_RULE_LOCAL='在本机执行 → 本机运维票：正文写明「在本机执行」，带一节 `## 护栏`'
OPS_RULE_SMOKE='真实环境验证（含规格 Testing Decisions 的「真实冒烟」）→ agent 驱动冒烟运维票：正文写明 Orca 操作序列'
OPS_RULE_LOOSEN='需要放宽权限 → 不写「本票由 Opus 执行」'
OPS_RULE_HUMAN='只有真的不能交给实现者的——需要用户本人身份或凭据的外部操作（首次登录授权、付款、验证码）、物理动作——才在正文里写明「本票由 Opus 执行」'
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
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record PASS "$name"
  else
    record FAIL "$name" "missing [$text]; $(tail -n 5 "$file" 2>/dev/null)"
  fi
}

expect_without() {
  text=$1
  name=$2
  file=$3
  if grep -Fq -- "$text" "$file" 2>/dev/null; then
    record FAIL "$name" "unexpected [$text]"
  else
    record PASS "$name"
  fi
}

expect_pattern_without() {
  pattern=$1
  name=$2
  file=$3
  if grep -Eq -- "$pattern" "$file" 2>/dev/null; then
    record FAIL "$name" "unexpected pattern [$pattern]"
  else
    record PASS "$name"
  fi
}

expect_first_line() {
  text=$1
  name=$2
  file=$3
  first=$(head -n 1 "$file" 2>/dev/null)
  if [ "$first" = "$text" ]; then
    record PASS "$name"
  else
    record FAIL "$name" "first line is [$first]"
  fi
}

expect_no_directory() {
  path=$1
  name=$2
  if [ -e "$path" ]; then
    record FAIL "$name" "unexpected path exists: $path"
  else
    record PASS "$name"
  fi
}

# expect_ops_rules <brief> <label>: the ops-ticket rule sentences of 规格 #58
# 票 #68, as the drafting templates word them.
expect_ops_rules() {
  brief=$1
  label=$2
  expect_has "$OPS_RULE_LOCAL" "$label brief maps this machine to a local ops ticket" \
    "$brief"
  expect_has "$OPS_RULE_SMOKE" "$label brief maps a real-environment check to an agent-driven smoke ops ticket" \
    "$brief"
  expect_has "$OPS_RULE_LOOSEN" "$label brief makes a loosened permission a recorded loosening" \
    "$brief"
  expect_has "$OPS_RULE_HUMAN" "$label brief keeps the human ticket to identity, credentials and physical action" \
    "$brief"
}

# ops_entry <brief>: the ops-ticket entry of a drafted Brief -- its parent bullet
# and the sub-bullets under it, up to the next top-level bullet of 写作要求.
ops_entry() {
  awk '/^- 执行票要用到本机、真实环境、远程服务器或真机的，都不算人工票/ { entry = 1 }
       /^- 用中文，遵守目标仓库的写作规范/ { entry = 0 }
       entry' "$1"
}

mkdir -p "$BIN" "$REPO" || exit 1
git -C "$REPO" init -q || exit 1
: > "$LOG"

for version in 1.3.1 1.10.0; do
  for skill in to-spec to-tickets; do
    directory=$SKILLS/$version/skills/engineering/$skill
    mkdir -p "$directory"
    printf '%s %s\n' "$version" "$skill" > "$directory/SKILL.md"
  done
done

cat > "$BIN/gh" <<EOF
#!/usr/bin/env bash
exec node "$WORK/fake-gh.js" "\$@"
EOF
chmod +x "$BIN/gh"

cat > "$WORK/fake-gh.js" <<'EOF'
const fs = require('fs');
const args = process.argv.slice(2);
const logFile = process.env.MAKE_BATCH_BRIEFS_GH_LOG;
const issues = new Map([
  [22, {number: 22, title: 'Map twenty-two'}],
  [23, {number: 23, title: 'Map twenty-three'}],
  [62, {number: 62, title: 'Ticket alpha', parent: 22}],
  [63, {number: 63, title: 'Ticket beta', parent: 22}],
  [64, {number: 64, title: 'Ticket other map', parent: 23}],
  [74, {number: 74, title: 'Ticket gamma', parent: 23}],
  [75, {number: 75, title: 'Loose ticket alpha'}],
  [76, {number: 76, title: 'Loose ticket beta'}],
  [65, {number: 65, title: 'Existing spec implementation', parent: 22}],
  [66, {number: 66, title: 'Blocked spec implementation', parent: 22}],
  [224, {
    number: 224,
    title: 'Existing spec twenty-four',
    state: 'open',
    body: '## Problem Statement\n\n实现票：#65\n地图：#22\n',
  }],
  [225, {
    number: 225,
    title: 'Existing spec with children',
    state: 'open',
    body: '## Problem Statement\n\n实现票：#66\n地图：#22\n',
  }],
  [226, {
    number: 226,
    title: 'Closed existing spec',
    state: 'closed',
    body: '## Problem Statement\n\n实现票：#65\n地图：#22\n',
  }],
  [227, {
    number: 227,
    title: 'Issue without spec heading',
    state: 'open',
    body: '实现票：#65\n地图：#22\n',
  }],
  [228, {
    number: 228,
    title: 'Hand-written spec',
    state: 'open',
    body: '## Problem Statement\n\nNo map, no implementation ticket.\n',
  }],
  [229, {
    number: 229,
    title: 'Hand-written spec with children',
    state: 'open',
    body: '## Problem Statement\n\nNo map, but already has children.\n',
  }],
  [230, {
    number: 230,
    title: 'Map-linked spec',
    state: 'open',
    body: '## Problem Statement\n\n地图：#22\n',
  }],
]);
fs.appendFileSync(logFile, `${JSON.stringify({args})}\n`);
if (args[0] === 'repo' && args[1] === 'view') {
  process.stdout.write('test/repo\n');
  process.exit(0);
}
if (args[0] === 'api' && args[1].endsWith('/sub_issues')) {
  process.stdout.write(/^repos\/test\/repo\/issues\/(225|229)\//.test(args[1]) ? '1\n' : '0\n');
  process.exit(0);
}
if (args[0] !== 'issue' || args[1] !== 'view') {
  process.stderr.write(`fake gh: unexpected command: ${args.join(' ')}\n`);
  process.exit(2);
}
const number = Number(args[2]);
const issue = issues.get(number);
if (!issue) {
  process.stderr.write(`fake gh: unknown issue #${number}\n`);
  process.exit(1);
}
const fieldsArgument = args[args.indexOf('--json') + 1];
const fields = fieldsArgument.split(',');
const result = {number: issue.number};
if (fields.includes('title')) result.title = issue.title;
  if (fields.includes('state')) result.state = issue.state || 'open';
  if (fields.includes('body')) result.body = issue.body || '';
if (fields.includes('parent')) result.parent = issue.parent === undefined
  ? null
  : {number: issue.parent, title: `Map ${issue.parent}`};
process.stdout.write(`${JSON.stringify(result)}\n`);
EOF

run_brief() {
  output=$1
  shift
  (
    cd "$REPO" || exit 125
    env MAKE_BATCH_BRIEFS_GH_LOG="$LOG" \
      FIND_NEXT_SKILLS_ROOT="$SKILLS" PATH="$BIN:$PATH" \
      bash "$SCRIPT" --repo test/repo "$@"
  ) > "$output" 2> "${output}.err"
  RUN_EXIT=$?
}

SUCCESS=$WORK/success
NOTE=$WORK/s2-note.md
printf '%s\n' 'S2-only supplementary material.' > "$NOTE"
run_brief "$WORK/success.out" --example 205 --note "S2=$NOTE" \
  "$SUCCESS" S1=62,63 S2=74
expect_exit 0 "two groups generate successfully"
expect_has "$(platform_win_path "$SUCCESS/S1/brief.md")" "S1 brief path is printed" "$WORK/success.out"
expect_has "$(platform_win_path "$SUCCESS/S2/brief.md")" "S2 brief path is printed" "$WORK/success.out"
expect_has "--brief $(platform_win_path "$SUCCESS/S1/brief.md") --run-dir $(platform_win_path "$SUCCESS/S1")" \
  "S1 worker command is printed" "$WORK/success.out"
expect_has "--brief $(platform_win_path "$SUCCESS/S2/brief.md") --run-dir $(platform_win_path "$SUCCESS/S2")" \
  "S2 worker command is printed" "$WORK/success.out"

expect_pattern_without '@@[A-Z_]+@@' 'S1 has no variable left' "$SUCCESS/S1/brief.md"
expect_pattern_without '@@[A-Z_]+@@' 'S2 has no variable left' "$SUCCESS/S2/brief.md"
expect_first_line '# 任务：为地图实现票 #62、#63 起草一份规格和它的执行票（只写草稿，不发布）' \
  'opening HTML comment is removed' "$SUCCESS/S1/brief.md"
expect_has '地图 #22「Map twenty-two」下的实现票 #62「Ticket alpha」、#63「Ticket beta」' \
  'S1 map and tickets are substituted' "$SUCCESS/S1/brief.md"
expect_has '地图 #23「Map twenty-three」下的实现票 #74「Ticket gamma」' \
  'S2 map and tickets are substituted' "$SUCCESS/S2/brief.md"
expect_has "$(platform_win_path "$SUCCESS/S1/spec.md")" 'S1 group directory is absolute' "$SUCCESS/S1/brief.md"
expect_has '- S1 · 地图 #22 · 覆盖 #62「Ticket alpha」、#63「Ticket beta」' \
  'S1 appears in every groups list' "$SUCCESS/S2/brief.md"
expect_has '- S2 · 地图 #23 · 覆盖 #74「Ticket gamma」' \
  'S2 appears in every groups list' "$SUCCESS/S1/brief.md"
expect_has '本组是 S1。' 'S1 key is substituted' "$SUCCESS/S1/brief.md"
expect_has '#{{S1}}' 'original template placeholder remains' "$SUCCESS/S1/brief.md"
expect_has "$(platform_win_path "$SKILLS/1.10.0/skills/engineering/to-spec/SKILL.md")" \
  'latest to-spec wins numeric version sort' "$SUCCESS/S1/brief.md"
expect_has "$(platform_win_path "$SKILLS/1.10.0/skills/engineering/to-tickets/SKILL.md")" \
  'latest to-tickets wins numeric version sort' "$SUCCESS/S1/brief.md"
expect_has '## 本组补充' 'S2 note heading is inserted' "$SUCCESS/S2/brief.md"
expect_has 'S2-only supplementary material.' 'S2 note content is inserted' "$SUCCESS/S2/brief.md"
expect_without 'S2-only supplementary material.' \
  'S2 note is absent from S1' "$SUCCESS/S1/brief.md"
expect_has "${COUNTER_RULE}" \
  'spec-group brief carries the shared-counter rule' "$SUCCESS/S1/brief.md"
expect_has "${COUNTER_LABEL_RULE}" \
  'spec-group brief tells the drafter to label shared-counter tickets' "$SUCCESS/S1/brief.md"
expect_ops_rules "$SUCCESS/S1/brief.md" 'spec-group'

EXISTING_SPEC=$WORK/existing-spec
run_brief "$WORK/existing-spec.out" --example 205 "$EXISTING_SPEC" \
  S1=62,63 S2=spec:224
expect_exit 0 'mixed groups generate successfully'
expect_first_line '# 任务：为已有规格 #224 起草执行票（只写草稿，不发布）' \
  'existing-spec template opening is used' "$EXISTING_SPEC/S2/brief.md"
expect_has '规格 #224「Existing spec twenty-four」已经写好' \
  'existing spec identity is substituted' "$EXISTING_SPEC/S2/brief.md"
expect_has '#65「Existing spec implementation」' \
  'existing spec implementation tickets are substituted' "$EXISTING_SPEC/S2/brief.md"
expect_has '它覆盖地图 #22「Map twenty-two」下的实现票 #65「Existing spec implementation」。' \
  'existing spec origin names its map and implementation ticket' "$EXISTING_SPEC/S2/brief.md"
expect_has '必要时读地图 #22「Map twenty-two」（`gh issue view 22 --comments`）' \
  'existing spec map guidance is kept' "$EXISTING_SPEC/S2/brief.md"
expect_has '"existing_spec": 224' \
  'existing-spec manifest format is documented' "$EXISTING_SPEC/S2/brief.md"
expect_has '- S2：已有规格 #224 Existing spec twenty-four（只拆票）' \
  'existing-spec group appears in every groups list' "$EXISTING_SPEC/S1/brief.md"
expect_has '- S1 · 地图 #22 · 覆盖 #62「Ticket alpha」、#63「Ticket beta」' \
  'new-spec group appears in existing-spec brief' "$EXISTING_SPEC/S2/brief.md"
expect_without '@@' 'existing-spec brief has no variable left' "$EXISTING_SPEC/S2/brief.md"
expect_has '不要写 `body`' 'existing-spec manifest omits spec body' \
  "$EXISTING_SPEC/S2/brief.md"
expect_has '不要生成 `spec.md`' 'existing-spec brief does not draft a spec' \
  "$EXISTING_SPEC/S2/brief.md"
expect_has "${COUNTER_RULE}" \
  'existing-spec brief carries the shared-counter rule' "$EXISTING_SPEC/S2/brief.md"
expect_has "${COUNTER_LABEL_RULE}" \
  'existing-spec brief tells the drafter to label shared-counter tickets' "$EXISTING_SPEC/S2/brief.md"
expect_ops_rules "$EXISTING_SPEC/S2/brief.md" 'existing-spec'

MAP_SPEC=$WORK/map-spec
run_brief "$WORK/map-spec.out" "$MAP_SPEC" S1=map:22
expect_exit 0 'map group generates without an example'
expect_has "$(platform_win_path "$MAP_SPEC/S1/brief.md")" 'map brief path is printed' "$WORK/map-spec.out"
expect_first_line '# 任务：为地图 #22 起草一份规格和它的执行票（只写草稿，不发布）' \
  'map-spec template opening is used' "$MAP_SPEC/S1/brief.md"
expect_has '地图 #22「Map twenty-two」的子票全部是已关闭的决策票' \
  'map-spec target is substituted' "$MAP_SPEC/S1/brief.md"
expect_has '- S1：地图 #22 Map twenty-two（地图级规格）' \
  'map-spec group is substituted' "$MAP_SPEC/S1/brief.md"
expect_has '仓库里还没有规格。执行票标题参考地图下已有票的标题格式' \
  'missing example becomes map-ticket style guidance' "$MAP_SPEC/S1/brief.md"
expect_has '`地图：#22`' 'map-spec body line is fixed' "$MAP_SPEC/S1/brief.md"
expect_has '"map_number": 22' 'map-spec manifest field is documented' \
  "$MAP_SPEC/S1/brief.md"
expect_pattern_without '@@[A-Z_]+@@' 'map-spec brief has no variable left' \
  "$MAP_SPEC/S1/brief.md"
expect_has "${COUNTER_RULE}" \
  'map-spec brief carries the shared-counter rule' "$MAP_SPEC/S1/brief.md"
expect_has "${COUNTER_LABEL_RULE}" \
  'map-spec brief tells the drafter to label shared-counter tickets' "$MAP_SPEC/S1/brief.md"
expect_ops_rules "$MAP_SPEC/S1/brief.md" 'map-spec'

DUPLICATE_MAP=$WORK/duplicate-map
run_brief "$WORK/duplicate-map.out" "$DUPLICATE_MAP" S1=map:22 S2=map:22
expect_exit 1 'a map in two map groups is rejected'
expect_has 'map #22 appears in more than one map group' \
  'duplicate-map error is explained' "$WORK/duplicate-map.out.err"
expect_no_directory "$DUPLICATE_MAP" 'duplicate-map failure writes no files' "$DUPLICATE_MAP"

CHILDREN=$WORK/existing-spec-children
run_brief "$WORK/existing-spec-children.out" --example 205 "$CHILDREN" \
  S1=spec:225
expect_exit 1 'existing spec with children is rejected'
expect_has 'existing spec #225 already has sub-issues' \
  'existing-spec children error is explained' "$WORK/existing-spec-children.out.err"
expect_no_directory "$CHILDREN" 'existing-spec children failure writes no files'

CLOSED_SPEC=$WORK/closed-spec
run_brief "$WORK/closed-spec.out" --example 205 "$CLOSED_SPEC" S1=spec:226
expect_exit 1 'closed existing spec is rejected'
expect_has 'existing spec #226 is not open (state: closed)' \
  'closed-spec error is explained' "$WORK/closed-spec.out.err"
expect_no_directory "$CLOSED_SPEC" 'closed-spec failure writes no files'

NO_HEADING=$WORK/no-spec-heading
run_brief "$WORK/no-spec-heading.out" --example 205 "$NO_HEADING" S1=spec:227
expect_exit 1 'existing issue without Problem Statement is rejected'
expect_has 'existing spec #227 has no ## Problem Statement section' \
  'missing-heading error is explained' "$WORK/no-spec-heading.out.err"
expect_no_directory "$NO_HEADING" 'missing-heading failure writes no files'

HAND_WRITTEN=$WORK/hand-written-spec
run_brief "$WORK/hand-written-spec.out" --example 205 "$HAND_WRITTEN" \
  S1=62,63 S2=spec:228
expect_exit 0 'existing spec without 实现票 line generates'
expect_first_line '# 任务：为已有规格 #228 起草执行票（只写草稿，不发布）' \
  'hand-written spec uses the existing-spec template' "$HAND_WRITTEN/S2/brief.md"
expect_has '规格 #228「Hand-written spec」' \
  'hand-written spec identity is substituted' "$HAND_WRITTEN/S2/brief.md"
expect_has '它没有地图实现票（没挂地图的手写规格），只读规格正文与相关代码。' \
  'hand-written spec origin is stated' "$HAND_WRITTEN/S2/brief.md"
expect_has '这份规格没有「实现票：」行，也没有「地图：」/「来源地图：」行，没有地图实现票可读；拆票只以规格正文为依据，不要去找实现票。' \
  'hand-written spec has no implementation ticket to read' "$HAND_WRITTEN/S2/brief.md"
expect_has '没有地图可读；相关代码按需读，只为了确认拆分边界、测试切入点、已有可复用模块和命名习惯。' \
  'hand-written spec has no map to read' "$HAND_WRITTEN/S2/brief.md"
expect_has 'hand-written spec without a map' \
  'hand-written spec notice is printed to stderr' "$WORK/hand-written-spec.out.err"
expect_without 'undefined' 'hand-written spec brief has no undefined map title' \
  "$HAND_WRITTEN/S2/brief.md"
expect_without '「Map twenty-two」' 'hand-written spec brief names no map' \
  "$HAND_WRITTEN/S2/brief.md"
expect_pattern_without '@@[A-Z_]+@@' 'hand-written spec brief has no variable left' \
  "$HAND_WRITTEN/S2/brief.md"
expect_has '- S2：已有规格 #228 Hand-written spec（只拆票）' \
  'hand-written spec appears in every groups list' "$HAND_WRITTEN/S1/brief.md"

HAND_WRITTEN_CHILDREN=$WORK/hand-written-spec-children
run_brief "$WORK/hand-written-spec-children.out" --example 205 "$HAND_WRITTEN_CHILDREN" \
  S1=spec:229
expect_exit 1 'hand-written spec with children is rejected'
expect_has 'existing spec #229 already has sub-issues' \
  'hand-written children error is explained' "$WORK/hand-written-spec-children.out.err"
expect_no_directory "$HAND_WRITTEN_CHILDREN" 'hand-written children failure writes no files'

MAP_LINKED=$WORK/map-linked-spec
run_brief "$WORK/map-linked-spec.out" --example 205 "$MAP_LINKED" S1=spec:230
expect_exit 0 'existing spec with only a 地图： line generates'
expect_has '它不挂在任何地图实现票下，正文用「地图：」/「来源地图：」行指回地图 #22「Map twenty-two」。' \
  'map-linked spec origin names its map' "$MAP_LINKED/S1/brief.md"
expect_has '这份规格没有「实现票：」行，没有地图实现票可读；拆票只以规格正文和下面的地图为依据，不要去找实现票。' \
  'map-linked spec has no implementation ticket to read' "$MAP_LINKED/S1/brief.md"
expect_has '必要时读地图 #22「Map twenty-two」（`gh issue view 22 --comments`）' \
  'map-linked spec keeps the map guidance' "$MAP_LINKED/S1/brief.md"
expect_without 'hand-written spec without a map' \
  'map-linked spec is not reported as hand-written' "$WORK/map-linked-spec.out.err"
expect_pattern_without '@@[A-Z_]+@@' 'map-linked spec brief has no variable left' \
  "$MAP_LINKED/S1/brief.md"

LOOSE=$WORK/loose-spec
run_brief "$WORK/loose-spec.out" --example 205 "$LOOSE" S1=62,63 S2=loose:75
expect_exit 0 'loose group generates alongside a map group'
expect_first_line '# 任务：为散票 #75 起草一份规格和它的执行票（只写草稿，不发布）' \
  'loose-spec template opening is used' "$LOOSE/S2/brief.md"
expect_has '散票 #75「Loose ticket alpha」 不属于任何地图，也还没有规格' \
  'loose ticket is substituted' "$LOOSE/S2/brief.md"
expect_has '  实现票：#75' 'loose-spec brief fixes the 实现票 line to the source ticket' \
  "$LOOSE/S2/brief.md"
expect_has '**不写 `地图：` / `来源地图：` 行**' 'loose-spec brief forbids a map line' \
  "$LOOSE/S2/brief.md"
expect_without '地图：#' 'loose-spec brief names no map line' "$LOOSE/S2/brief.md"
expect_has '- S2 · 散票 #75「Loose ticket alpha」' 'loose group appears in every groups list' \
  "$LOOSE/S1/brief.md"
expect_has '- S1 · 地图 #22 · 覆盖 #62「Ticket alpha」、#63「Ticket beta」' \
  'map group appears in the loose-spec brief' "$LOOSE/S2/brief.md"
expect_has '规格：<标题>（源票 #75）' 'loose-spec report line names the source ticket' \
  "$LOOSE/S2/brief.md"
expect_has '源票本身不是执行票' 'loose-spec brief keeps the source ticket out of tickets' \
  "$LOOSE/S2/brief.md"
expect_has "${COUNTER_RULE}" 'loose-spec brief carries the shared-counter rule' "$LOOSE/S2/brief.md"
expect_has "${COUNTER_LABEL_RULE}" \
  'loose-spec brief tells the drafter to label shared-counter tickets' "$LOOSE/S2/brief.md"
expect_pattern_without '@@[A-Z_]+@@' 'loose-spec brief has no variable left' "$LOOSE/S2/brief.md"

LOOSE_TWO=$WORK/loose-spec-two
run_brief "$WORK/loose-spec-two.out" --example 205 "$LOOSE_TWO" S1=loose:75,76
expect_exit 0 'two loose tickets in one group generate'
expect_first_line '# 任务：为散票 #75、#76 起草一份规格和它的执行票（只写草稿，不发布）' \
  'loose group lists every source ticket' "$LOOSE_TWO/S1/brief.md"
expect_has '  实现票：#75、#76' 'loose-spec 实现票 line lists every source ticket' \
  "$LOOSE_TWO/S1/brief.md"

NOT_LOOSE=$WORK/loose-with-map-ticket
run_brief "$WORK/loose-with-map-ticket.out" "$NOT_LOOSE" S1=loose:62
expect_exit 1 'a map implementation ticket in a loose group is rejected'
expect_has 'issue #62 in loose group S1 has parent #22; pass map implementation tickets as S1=62' \
  'loose-with-map-ticket error is explained' "$WORK/loose-with-map-ticket.out.err"
expect_no_directory "$NOT_LOOSE" 'loose-with-map-ticket failure writes no files' "$NOT_LOOSE"

LOOSE_OVERLAP=$WORK/loose-overlap
run_brief "$WORK/loose-overlap.out" "$LOOSE_OVERLAP" S1=loose:75 S2=75
expect_exit 1 'a loose ticket in two groups is rejected'
expect_has 'ticket #75 appears in more than one group' 'loose-overlap error is explained' \
  "$WORK/loose-overlap.out.err"

LOOSE_EMPTY=$WORK/loose-empty
run_brief "$WORK/loose-empty.out" "$LOOSE_EMPTY" S1=loose:
expect_exit 1 'an empty loose group is rejected'
expect_has 'group S1 has no tickets' 'loose-empty error is explained' "$WORK/loose-empty.out.err"

MISMATCH=$WORK/mismatch
run_brief "$WORK/mismatch.out" --example 205 "$MISMATCH" S1=62,64
expect_exit 1 'mixed parents are rejected'
expect_has 'different parent maps' 'mixed-parent error is explained' \
  "$WORK/mismatch.out.err"
expect_no_directory "$MISMATCH" 'mixed-parent failure writes no files'

DUPLICATE=$WORK/duplicate-key
run_brief "$WORK/duplicate-key.out" --example 205 "$DUPLICATE" S1=62 S1=63
expect_exit 1 'duplicate group keys are rejected'
expect_has 'duplicate group key: S1' 'duplicate-key error is explained' \
  "$WORK/duplicate-key.out.err"
expect_no_directory "$DUPLICATE" 'duplicate-key failure writes no files'

OVERLAP=$WORK/overlap
run_brief "$WORK/overlap.out" --example 205 "$OVERLAP" S1=62 S2=62
expect_exit 1 'a ticket in two groups is rejected'
expect_has 'ticket #62 appears in more than one group' \
  'overlapping-ticket error is explained' "$WORK/overlap.out.err"
expect_no_directory "$OVERLAP" 'overlapping-ticket failure writes no files'

EXISTING=$WORK/existing
mkdir -p "$EXISTING/S1"
printf '%s\n' 'existing brief' > "$EXISTING/S1/brief.md"
run_brief "$WORK/existing.out" --example 205 "$EXISTING" S1=62 S2=74
expect_exit 1 'an existing brief is rejected without --force'
expect_has 'brief already exists' 'existing-brief error is explained' \
  "$WORK/existing.out.err"
if [ "$(cat "$EXISTING/S1/brief.md")" = 'existing brief' ]; then
  record PASS 'existing brief is not replaced'
else
  record FAIL 'existing brief was replaced'
fi
expect_no_directory "$EXISTING/S2" 'existing-brief failure writes no later group'

run_brief "$WORK/existing-force.out" --example 205 --force "$EXISTING" S1=62 S2=74
expect_exit 0 'an existing brief is replaced with --force'
expect_first_line '# 任务：为地图实现票 #62 起草一份规格和它的执行票（只写草稿，不发布）' \
  'the placeholder brief is overwritten with --force' "$EXISTING/S1/brief.md"
expect_has "$(platform_win_path "$EXISTING/S2/brief.md")" 'the later group is written too with --force' \
  "$WORK/existing-force.out"

FORCE_RERUN=$WORK/force-rerun
run_brief "$WORK/force-first.out" --example 205 "$FORCE_RERUN" S1=62
expect_exit 0 'brief generates before a --force rerun'
run_brief "$WORK/force-rerun.out" --example 205 --force "$FORCE_RERUN" S1=63
expect_exit 0 '--force rerun over a generated brief succeeds'
expect_has '#63「Ticket beta」' '--force rerun rewrites the brief from the new group' \
  "$FORCE_RERUN/S1/brief.md"
expect_without '#62「Ticket alpha」' '--force rerun leaves nothing of the old group' \
  "$FORCE_RERUN/S1/brief.md"

FORCE_FRESH=$WORK/force-fresh
run_brief "$WORK/force-fresh.out" --example 205 --force "$FORCE_FRESH" S1=62
expect_exit 0 '--force without an existing brief generates normally'
expect_first_line '# 任务：为地图实现票 #62 起草一份规格和它的执行票（只写草稿，不发布）' \
  '--force fresh run writes the brief' "$FORCE_FRESH/S1/brief.md"

# The environment-constraints section is pasted verbatim into every Brief template;
# fail as soon as one copy drifts or goes missing.
env_first=
env_identical=1
for template in "$ROOT"/find-next/templates/*.md; do
  section_file=$WORK/env-section-$(basename "$template")
  awk '/^## 环境约束（找文件与子进程）$/ { section = 1; next }
       section && /^## / { section = 0 }
       section' "$template" > "$section_file"
  [ -s "$section_file" ] || env_identical=0
  if [ -z "$env_first" ]; then
    env_first=$section_file
  elif ! cmp -s "$env_first" "$section_file"; then
    env_identical=0
  fi
done
[ -n "$env_first" ] || env_identical=0
if [ "$env_identical" -eq 1 ]; then
  record PASS 'environment-constraints section is identical in every Brief template'
else
  record FAIL 'environment-constraints section is identical in every Brief template' \
    'a template lacks the section or differs from the others'
fi

# The ops-ticket entry (规格 #58 票 #68) is one text shared by the three drafting
# templates: fail as soon as one copy drifts or goes missing. It is compared in
# the drafted Briefs of the three kinds of group, which is where a drafting
# worker reads it.
ops_first=
ops_identical=1
ops_index=0
for brief in "$SUCCESS/S1/brief.md" "$EXISTING_SPEC/S2/brief.md" "$MAP_SPEC/S1/brief.md"; do
  ops_index=$((ops_index + 1))
  entry_file=$WORK/ops-entry-$ops_index.md
  ops_entry "$brief" > "$entry_file"
  [ -s "$entry_file" ] || ops_identical=0
  if [ -z "$ops_first" ]; then
    ops_first=$entry_file
  elif ! cmp -s "$ops_first" "$entry_file"; then
    ops_identical=0
  fi
done
[ -n "$ops_first" ] || ops_identical=0
if [ "$ops_identical" -eq 1 ]; then
  record PASS 'ops-ticket entry is identical in the three drafted Briefs'
else
  record FAIL 'ops-ticket entry is identical in the three drafted Briefs' \
    'a Brief lacks the entry or its entry differs from the others'
fi

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
printf 'MAKE_BATCH_BRIEFS_COUNT=%d\n' "$PASSED"
[ "$FAILED" -eq 0 ] || printf 'MAKE_BATCH_BRIEFS_FAILED=%d\n' "$FAILED"
if [ "$FAILED" -ne 0 ]; then
  exit 1
fi
