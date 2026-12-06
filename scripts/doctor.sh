#!/usr/bin/env bash
# Read-only environment doctor for implement-spec-split.
#
# The local install state (规格 #58 票 #65) is judged by install.sh --check,
# which is read-only too: doctor hands it the settings.json and skills
# directory it reads itself and translates what it reports (see 本机安装状态
# below). doctor never runs the install mode.

set -u

LANG_MODE=${DOCTOR_LANG:-zh}
JSON_MODE=0
WITH_GLM=0
while [ $# -gt 0 ]; do
  case "$1" in
    --lang)
      [ $# -ge 2 ] || { echo "usage: scripts/doctor.sh [--lang zh|en] [--json] [--with-glm] [--help]" >&2; exit 64; }
      case "$2" in zh|en) LANG_MODE=$2 ;; *) echo "--lang must be zh or en" >&2; exit 64 ;; esac
      shift 2
      ;;
    --json) JSON_MODE=1; shift ;;
    --with-glm) WITH_GLM=1; shift ;;
    -h|--help)
      cat <<'EOF'
Usage: scripts/doctor.sh [options]

Options:
  --lang zh|en  Output language (default: zh, or DOCTOR_LANG=en)
  --json        Output one JSON object only
  --with-glm    Also run scripts/selftest-codex.sh --only L1
  -h, --help    Show this help

--with-glm makes a real model request and consumes a small number of tokens.
The doctor never modifies user configuration.
EOF
      exit 0
      ;;
    *) echo "unknown argument: $1" >&2; echo "usage: scripts/doctor.sh [--lang zh|en] [--json] [--with-glm] [--help]" >&2; exit 64 ;;
  esac
done

for tool in node git mktemp; do
  command -v "$tool" >/dev/null 2>&1 || { echo "required command not found: $tool" >&2; exit 1; }
done

SKILL_DIR=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=lib-platform.sh
. "$SKILL_DIR/scripts/lib-platform.sh"
CLAUDE_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
CODEX_DIR=${CODEX_HOME:-$HOME/.codex}
CONFIG_TOML=$CODEX_DIR/config.toml
SETTINGS_JSON=$CLAUDE_DIR/settings.json
GLOBAL_CLAUDE_MD=$CLAUDE_DIR/CLAUDE.md
EXPECTED_SKILL_DIR=$HOME/.claude/skills/implement-spec-split
TMP_ROOT=$(mktemp -d)
CHECKS=$TMP_ROOT/checks.jsonl
HOOKS_TSV=$TMP_ROOT/hooks.tsv
SUBAGENT_TSV=$TMP_ROOT/subagent.tsv
PREFLIGHT_TSV=$TMP_ROOT/preflight.tsv
SMOKE_OUT=$TMP_ROOT/smoke.out
GLM_OUT=$TMP_ROOT/glm.out
INSTALL_OUT=$TMP_ROOT/install.json
INSTALL_ERR=$TMP_ROOT/install.err
INSTALL_ROWS=$TMP_ROOT/install.rows
: > "$CHECKS"

cleanup() {
  for file in "$CHECKS" "$HOOKS_TSV" "$SUBAGENT_TSV" "$PREFLIGHT_TSV" "$SMOKE_OUT" "$GLM_OUT" "$INSTALL_OUT" "$INSTALL_ERR" "$INSTALL_ROWS"; do
    [ -e "$file" ] && rm -f "$file"
  done
  rmdir "$TMP_ROOT" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

add() {
  CHECK_GROUP=$1 CHECK_LEVEL=$2 CHECK_ZH=$3 CHECK_EN=$4 HINT_ZH=${5:-} HINT_EN=${6:-} CHECK_FILE=$CHECKS \
    node -e '
      const fs = require("fs");
      const row = {
        group: process.env.CHECK_GROUP,
        level: process.env.CHECK_LEVEL,
        message: process.env.CHECK_ZH,
        messageEn: process.env.CHECK_EN,
        hint: process.env.HINT_ZH,
        hintEn: process.env.HINT_EN,
      };
      fs.appendFileSync(process.env.CHECK_FILE, JSON.stringify(row) + "\n");
    '
}

same_path() {
  local a=$1 b=$2
  if command -v cygpath >/dev/null 2>&1; then
    a=$(cygpath -m "$a" 2>/dev/null || printf '%s' "$a")
    b=$(cygpath -m "$b" 2>/dev/null || printf '%s' "$b")
  fi
  a=${a//\\//}
  b=${b//\\//}
  a=$(printf '%s' "$a" | tr '[:upper:]' '[:lower:]')
  b=$(printf '%s' "$b" | tr '[:upper:]' '[:lower:]')
  [ "$a" = "$b" ]
}

toml_custom_value() {
  CONFIG_TOML=$CONFIG_TOML TOML_KEY=$1 node - <<'NODE'
const fs = require('fs');
const lines = fs.readFileSync(process.env.CONFIG_TOML, 'utf8').split(/\r?\n/);
let inSection = false;
for (const line of lines) {
  if (/^\s*\[\s*model_providers\.custom\s*\]\s*$/.test(line)) { inSection = true; continue; }
  if (/^\s*\[/.test(line)) inSection = false;
  if (!inSection) continue;
  const match = line.match(new RegExp(`^\\s*${process.env.TOML_KEY}\\s*=\\s*(.*)$`));
  if (match) {
    console.log(match[1].trim().replace(/^['"]|['"]$/g, ''));
    process.exit(0);
  }
}
NODE
}

# 基础
if command -v node >/dev/null 2>&1; then
  add basic PASS "node 可用 ($(node --version))" "node is available ($(node --version))"
else
  add basic FAIL "node 不可用" "node is unavailable" "安装 Node.js" "Install Node.js"
fi
if command -v git >/dev/null 2>&1; then
  add basic PASS "git 可用 ($(git --version))" "git is available ($(git --version))"
else
  add basic FAIL "git 不可用" "git is unavailable" "安装 Git" "Install Git"
fi

case "$(platform_name)" in
  windows) add basic PASS "Git Bash" "Git Bash" ;;
  macos) add basic PASS "macOS" "macOS" ;;
  *) add basic WARN "未验证的平台，进程管理路径可能有问题" "Unverified platform; process-management paths may not work" "优先使用 Windows + Git Bash" "Prefer Windows with Git Bash" ;;
esac

if same_path "$SKILL_DIR" "$EXPECTED_SKILL_DIR"; then
  add basic PASS "技能目录在期望位置" "The skill directory is in the expected location"
else
  add basic WARN "技能目录不在 $EXPECTED_SKILL_DIR" "The skill directory is not at $EXPECTED_SKILL_DIR" "全局规则和 hook 按 ~/.claude/skills/implement-spec-split 引用，位置不同需要改路径；运行 install.sh 建链" "Global rules and hooks reference ~/.claude/skills/implement-spec-split; adjust paths if this location differs; run install.sh to create the link"
fi

# 本机安装状态（规格 #58 票 #65）。install.sh --check --json 只读：不建链、不改
# settings.json、不建备份。两处位置透传 doctor 自己的解析（ISS_CLAUDE_SETTINGS 与
# 上面的 SETTINGS_JSON、ISS_SKILLS_DIR 与 EXPECTED_SKILL_DIR 的父目录同一口径），外层
# 环境里的同名变量不作数。它的每一行非 PASS 结果翻成 doctor 的一行：
#   技能链缺 / 指错 / 悬空 / 是真实目录（install.sh --check 把前三类记 FAIL）
#       → WARN，同「技能目录不在 …」；前三类提示统一「运行 install.sh（落地时会自动运行）」
#   tighten 期望项未满足 → FAIL，同「未覆盖 Bash」，提示同上
#   放宽项未执行、真实目录、Windows 上没能自动建 junction 的手工步骤 → WARN，提示写明要手工做
#   install.sh 自己出的错（技能清单 / 期望项清单坏、settings.json 不是 JSON）→ FAIL
#   → 原话带上，提示去 install.sh --check 看详情
# 全部就位记一条 PASS。退出码不是 0 / 1 或输出不是 JSON = 跑不起来：一条 WARN，stderr 原
# 样转给 doctor 的 stderr，doctor 照常往下走。
ISS_CLAUDE_SETTINGS=$SETTINGS_JSON ISS_SKILLS_DIR=$HOME/.claude/skills \
  bash "$SKILL_DIR/install.sh" --check --json > "$INSTALL_OUT" 2> "$INSTALL_ERR"
INSTALL_EXIT=$?
if [ "$INSTALL_EXIT" -ne 0 ] && [ "$INSTALL_EXIT" -ne 1 ]; then
  cat "$INSTALL_ERR" >&2
  add basic WARN "install.sh --check 跑不起来（退出码 ${INSTALL_EXIT}），无法核对本机安装状态" "install.sh --check could not run (exit code ${INSTALL_EXIT}); the local install state is unknown" "在技能目录里运行 bash install.sh --check 看原因" "Run bash install.sh --check in the skill directory to see why"
elif ! INSTALL_OUT=$INSTALL_OUT INSTALL_ROWS=$INSTALL_ROWS node <<'NODE'
const fs = require('fs');
let out;
try { out = JSON.parse(fs.readFileSync(process.env.INSTALL_OUT, 'utf8')); } catch { process.exit(3); }
if (!out || !Array.isArray(out.checks)) process.exit(3);
const sep = '\x1f';
// What install.sh --check fixes by itself when it runs at landing: one hint for all.
const RUN_ZH = '运行 install.sh（落地时会自动运行）';
const RUN_EN = 'Run install.sh (it runs automatically at landing)';
// What it never does by itself: the row says so and points at the manual step.
const MANUAL_ZH = '需要的话手工改（安装脚本不放宽配置）';
const MANUAL_EN = 'Change it by hand if intended (install.sh never loosens the configuration)';
const DETAILS_ZH = '在技能目录里运行 bash install.sh --check 看详情';
const DETAILS_EN = 'Run bash install.sh --check in the skill directory for details';
// A link's own text (not resolved), or nothing when it is not a link.
const readlink = link => { try { return fs.readlinkSync(link); } catch { return ''; } };
const rows = [];
for (const row of out.checks) {
  // 票 #109: install.sh's launcher rows are judged by doctor's own launcher
  // checks below, never translated here (an unknown status would become a FAIL).
  if (row.group === 'launchers') continue;
  if (row.level === 'PASS') continue;
  const name = row.name || '', link = row.link || '', target = row.target || '';
  const where = readlink(link);
  let level = row.level, zh, en, hintZh = RUN_ZH, hintEn = RUN_EN;
  if (row.group === 'skills') {
    // A skill not in place is a WARN here whatever --check calls it: the
    // same drift as「技能目录不在 …」, and install.sh repairs it by itself.
    level = 'WARN';
    switch (row.status) {
      case 'missing':
        zh = `技能 ${name} 未安装：${link} 缺链`;
        en = `Skill ${name} is not installed: ${link} is missing`;
        break;
      case 'wrong':
        zh = `技能 ${name} 软链指错：${link}${where ? ` 指向 ${where}` : ''}（主 checkout 是 ${target}）`;
        en = `Skill ${name} links elsewhere: ${link}${where ? ` points at ${where}` : ''} (the main checkout is ${target})`;
        break;
      case 'dangling':
        zh = `悬空链 ${name}：${link} 指向已不存在的 ${where || target}`;
        en = `Dangling link ${name}: ${link} points at ${where || target}, which no longer exists`;
        break;
      case 'real-dir':
        hintZh = '另一份 clone？确认后改名或删除后运行 install.sh（安装脚本不动真实目录）';
        hintEn = 'Another clone? Rename or remove it, then run install.sh (install.sh never touches a real directory)';
        zh = `技能 ${name} 是真实目录不是软链：${link}（主 checkout 是 ${target}）`;
        en = `Skill ${name} is a real directory, not a link: ${link} (the main checkout is ${target})`;
        break;
      case 'manual':
        // 票 #110: on Windows install.sh makes the junction by itself; this row
        // means it could not (cmd missing, mklink failed) and hands over the one
        // manual step it prints.
        hintZh = row.hint || '';
        hintEn = `Do by hand what install.sh prints for ${name} (mklink /J in cmd.exe, or copy the directory)`;
        zh = `技能 ${name} 未能自动建 junction，需手工处理：${link}`;
        en = `Skill ${name} could not be made a junction automatically; it needs the manual step: ${link}`;
        break;
      default:
        level = 'FAIL';
        hintZh = DETAILS_ZH; hintEn = DETAILS_EN;
        zh = `install.sh 核对技能时出错（它自己修不了）：${row.message || ''}`;
        en = `install.sh could not check a skill (${name || 'the skill list'}) and cannot fix it by itself`;
    }
  } else {
    switch (row.status) {
      case 'unmet':
        zh = `配置期望项 ${name} 未满足：本机 settings.json 与仓库期望不一致`;
        en = `Configuration expectation ${name} is not met: settings.json differs from what the repository expects`;
        break;
      case 'loosen':
        level = 'WARN';
        hintZh = MANUAL_ZH; hintEn = MANUAL_EN;
        zh = `放宽项 ${name} 未执行：本机配置比仓库期望严`;
        en = `Loosening ${name} is not applied: the local configuration is stricter than the repository expects`;
        break;
      default:
        level = 'FAIL';
        hintZh = DETAILS_ZH; hintEn = DETAILS_EN;
        zh = `install.sh 核对配置期望项时出错：${row.message || ''}`;
        en = `install.sh could not check configuration expectation ${name || 'list'} and cannot fix it by itself`;
    }
  }
  rows.push([level, zh, en, hintZh, hintEn].map(field => String(field).replace(/[\r\n\x1f]/g, ' ')).join(sep));
}
if (!rows.length) {
  const skills = out.checks.filter(row => row.group === 'skills').length;
  const config = out.checks.filter(row => row.group === 'config').length;
  rows.push(['PASS',
    `本机安装与仓库期望一致（${skills} 个技能就位${config ? `，${config} 项配置期望项满足` : ''}）`,
    `The local install matches the repository (${skills} skills in place${config ? `, ${config} configuration expectation${config === 1 ? '' : 's'} met` : ''})`,
    '', ''].join(sep));
}
fs.writeFileSync(process.env.INSTALL_ROWS, rows.join('\n') + '\n');
NODE
then
  add basic WARN "install.sh --check 的输出无法解析，无法核对本机安装状态" "install.sh --check produced output doctor could not parse; the local install state is unknown" "在技能目录里运行 bash install.sh --check 看原因" "Run bash install.sh --check in the skill directory to see why"
else
  while IFS=$'\x1f' read -r level zh en hint_zh hint_en; do
    [ -n "$level" ] || continue
    add basic "$level" "$zh" "$en" "$hint_zh" "$hint_en"
  done < "$INSTALL_ROWS"
fi

# 启动器与密钥（规格 #104 票 #109）。The launchers are installed by install.sh
# into ~/.local/bin (ISS_BIN_DIR overrides it) and claude-flash is what Orca's
# OpenClaude slot should run; the key of claude-glm / claude-flash comes from
# ZHIPU_API_KEY or the conventional file. doctor only looks and points at the
# repair: install.sh's own launcher rows are skipped above, so this is the one
# place they are judged. The DeepSeek key is optional and only an INFO row.
LAUNCHER_NAMES="claude-glm claude-flash claude-deepseek"
MISSING_LAUNCHERS=
for name in $LAUNCHER_NAMES; do
  command -v "$name" >/dev/null 2>&1 || MISSING_LAUNCHERS="${MISSING_LAUNCHERS:+${MISSING_LAUNCHERS}、}$name"
done
LAUNCHER_BIN=${ISS_BIN_DIR:-$HOME/.local/bin}
if [ -z "$MISSING_LAUNCHERS" ]; then
  add basic PASS "启动器都在 PATH 上（claude-glm / claude-flash / claude-deepseek）" "The launchers are on PATH (claude-glm / claude-flash / claude-deepseek)"
else
  add basic WARN "启动器不在 PATH 上：缺 ${MISSING_LAUNCHERS}" "Launchers are not on PATH: ${MISSING_LAUNCHERS} missing" "运行 install.sh（装到 ${LAUNCHER_BIN}）；目录不在 PATH 上时按它打印的方法加" "Run install.sh (it installs them into ${LAUNCHER_BIN}); add that directory to PATH the way it prints"
fi

OPENCLAUDE_BIN=$(command -v openclaude 2>/dev/null || true)
if [ -z "$OPENCLAUDE_BIN" ]; then
  add basic WARN "openclaude 不在 PATH 上" "openclaude is not on PATH" "运行 install.sh 生成指向 claude-flash 的垫片" "Run install.sh; it installs a shim pointing at claude-flash"
elif grep -Fq 'installed by implement-spec-split' "$OPENCLAUDE_BIN" 2>/dev/null && grep -Fq 'claude-flash' "$OPENCLAUDE_BIN" 2>/dev/null; then
  add basic PASS "openclaude 接到 claude-flash（${OPENCLAUDE_BIN}）" "openclaude points at claude-flash (${OPENCLAUDE_BIN})"
else
  add basic WARN "openclaude 没有接到 claude-flash：${OPENCLAUDE_BIN}（不是本仓库装的，未动）" "openclaude does not point at claude-flash: ${OPENCLAUDE_BIN} (not installed by this repository; left alone)" "Orca 设置 → Agents → OpenClaude 的命令覆盖填 claude-flash 的绝对路径（或者删掉旧的 openclaude，再运行 install.sh）" "Set Orca Settings → Agents → OpenClaude's command override to the absolute path of claude-flash (or remove the old openclaude and run install.sh)"
fi

KEY_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/implement-spec-split/keys
if [ -n "${ZHIPU_API_KEY:-}" ]; then
  add basic PASS "claude-glm / claude-flash 的密钥来自 ZHIPU_API_KEY" "The claude-glm / claude-flash key comes from ZHIPU_API_KEY"
elif [ -r "$KEY_DIR/zhipu" ] && [ -s "$KEY_DIR/zhipu" ]; then
  add basic PASS "claude-glm / claude-flash 的密钥来自 ${KEY_DIR}/zhipu" "The claude-glm / claude-flash key comes from ${KEY_DIR}/zhipu"
else
  add basic WARN "claude-glm / claude-flash 没有可用密钥：ZHIPU_API_KEY 未设，${KEY_DIR}/zhipu 也没有" "claude-glm / claude-flash has no key: ZHIPU_API_KEY is unset and ${KEY_DIR}/zhipu is missing" "export ZHIPU_API_KEY=<key>，或把 key 写进 ${KEY_DIR}/zhipu（文件 600，目录 700，放在仓库外）" "export ZHIPU_API_KEY=<key>, or write the key into ${KEY_DIR}/zhipu (file 600, directory 700, outside the repository)"
fi
if [ -z "${DEEPSEEK_API_KEY:-}" ] && ! { [ -r "$KEY_DIR/deepseek" ] && [ -s "$KEY_DIR/deepseek" ]; }; then
  add basic INFO "claude-deepseek 没有配置密钥（可选档案；DEEPSEEK_API_KEY 或 ${KEY_DIR}/deepseek）" "claude-deepseek has no key (an optional profile; DEEPSEEK_API_KEY or ${KEY_DIR}/deepseek)" "只在用 DeepSeek 路由时需要：export DEEPSEEK_API_KEY=<key>，或写进 ${KEY_DIR}/deepseek" "Needed only for a DeepSeek route: export DEEPSEEK_API_KEY=<key>, or write it into ${KEY_DIR}/deepseek"
fi

# keeper（规格 #104 票 #111；脚本路径核对见规格 #197 票 #201）：无人值守落地用它
# 定时拉起 Run，选装。doctor 先查有没有装：macOS 是本用户的 launchd plist
# （$HOME/Library/LaunchAgents/<label>.plist，install.sh --keeper 写的那个），
# Windows 是 schtasks 里的同名计划任务。没装只报 WARN 并给出安装命令，不报 FAIL
# ——没装 keeper 不影响手动跑；别的平台 install.sh 没有安装方式，记 INFO。
# 装了就解析任务里登记的 keeper 脚本路径并判存在性：路径不存在报 FAIL，读不出
# 路径报 WARN（不报假 PASS），两者都附上从主 checkout 重装 keeper 的命令。
KEEPER_LABEL=io.github.implement-spec-split.keeper

# keeper_decode_js: the XML entity decoder both keeper parsers below run, one
# copy so the plist parser and the task-XML parser cannot drift (规格 #197 审查
# 机械项). A character reference outside Unicode makes decode return null
# instead of letting String.fromCodePoint throw a stack onto stderr; the caller
# turns that into the usual parse failure (exit 1, doctor WARN).
keeper_decode_js() {
  cat <<'JS'
const decode = s => {
  let bad = false;
  const cp = n => {
    if (!(n >= 0 && n <= 0x10ffff)) { bad = true; return ""; }
    return String.fromCodePoint(n);
  };
  const out = s
    .replace(/&#x([0-9a-fA-F]+);/g, (_, n) => cp(parseInt(n, 16)))
    .replace(/&#([0-9]+);/g, (_, n) => cp(Number(n)))
    .replace(/&quot;/g, "\"").replace(/&apos;/g, "\x27")
    .replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&");
  return bad ? null : out;
};
JS
}

# keeper_script_from_plist <plist>：打印 launchd plist 的 ProgramArguments 里
# basename 为 keeper.sh 的脚本路径。文件读不出、没有 ProgramArguments、数组为空、
# 实体解码失败或找不到 keeper.sh 都以退出码 1 表示解析失败。用 node 而不用
# plutil：CI 在 Linux 上伪造 macOS 跑本套测试，那里没有 plutil。
keeper_script_from_plist() {
  PLIST_FILE=$1 node -e "$(keeper_decode_js)"'
    const fs = require("fs");
    let text;
    try { text = fs.readFileSync(process.env.PLIST_FILE, "utf8"); } catch (e) { process.exit(1); }
    const block = text.match(/<key>\s*ProgramArguments\s*<\/key>\s*<array>([\s\S]*?)<\/array>/);
    if (!block) process.exit(1);
    const values = [...block[1].matchAll(/<string>([\s\S]*?)<\/string>/g)].map(m => decode(m[1]));
    if (values.some(v => v === null)) process.exit(1);
    const keeper = values.find(v => v.split(/[\\/]/).pop() === "keeper.sh");
    if (!keeper) process.exit(1);
    process.stdout.write(keeper);
  '
}

# keeper_script_from_task_xml：从 stdin 读 `schtasks /Query /XML` 的输出，打印
# <Arguments> 里 basename 为 keeper.sh 的 token（XML 实体解码、按引号拆 token）。
# 没有 <Arguments>、实体解码失败或找不到 keeper.sh 都以退出码 1 表示解析失败。
# 退出码 2 专门表示「<Arguments> 不是合法的 UTF-8」：中文 Windows 的 schtasks
# 可能输出控制台代码页（GBK）而不是 XML 头声明的 UTF-16，调用方把 1 和 2 都落到
# 同一个 WARN「无法核对」，但 2 不假装路径不存在（规格 #197 审查取舍项 3 结论 D）。
keeper_script_from_task_xml() {
  node -e "$(keeper_decode_js)"'
    // Collect every chunk as a Buffer first: `data += chunk` decodes each chunk
    // on its own and can split a multibyte character at a chunk boundary.
    const chunks = [];
    process.stdin.on("data", chunk => { chunks.push(chunk); });
    process.stdin.on("end", () => {
      const buf = Buffer.concat(chunks);
      // Locate the tag on the latin1 reading of the bytes: a GBK second byte
      // (0x40-0xFE) is never `<`, `/` or `>`, so byte-by-byte tag matching is
      // safe even when the content is not UTF-8. Only the Arguments fragment is
      // decoded strictly as UTF-8 -- never the whole XML: <Author>/<UserId>
      // carry the user name, and a non-ASCII name would wrongly degrade a
      // machine whose repository path is pure ASCII.
      const block = buf.toString("latin1").match(/<Arguments>([\s\S]*?)<\/Arguments>/i);
      if (!block) process.exit(1);
      let text;
      try {
        text = new TextDecoder("utf-8", { fatal: true }).decode(Buffer.from(block[1], "latin1"));
      } catch (e) {
        process.exit(2);
      }
      text = decode(text);
      if (text === null) process.exit(1);
      const tokens = [];
      let cur = "", quoted = false;
      for (const ch of text) {
        if (ch === "\"") { quoted = !quoted; continue; }
        if (!quoted && /\s/.test(ch)) { if (cur) { tokens.push(cur); cur = ""; } continue; }
        cur += ch;
      }
      if (cur) tokens.push(cur);
      const keeper = tokens.find(t => t.split(/[\\/]/).pop() === "keeper.sh");
      if (!keeper) process.exit(1);
      process.stdout.write(keeper);
    });
  '
}

# 从物理化的 git-common-dir 推主 checkout。推导收在 scripts/lib-platform.sh
# 的 platform_main_checkout（规格 #197 审查取舍项 2），和 install.sh 的护栏
# 共用一套，两处不会再给出不同答案；推不出（bare 仓库、--separate-git-dir、
# git 失败）时留空，重装提示退回字面写法。install JSON 里的 mainCheckout 在
# linked worktree 里指向 worktree 本身，不能当依据。
KEEPER_MAIN=$(platform_main_checkout "$SKILL_DIR") || KEEPER_MAIN=
# The rerun command is spelled one way everywhere: `bash "<main>/install.sh"
# --keeper`, the `bash` so it works even when install.sh is not executable and
# the quotes so a path with a space still runs. When the main checkout cannot be
# told, both hints fall back to the literal relative command.
if [ -n "$KEEPER_MAIN" ]; then
  KEEPER_RERUN_CMD="bash \"$KEEPER_MAIN/install.sh\" --keeper"
  KEEPER_REINSTALL_HINT_ZH="在主 checkout 重装 keeper：$KEEPER_RERUN_CMD"
  KEEPER_REINSTALL_HINT_EN="Reinstall keeper from the main checkout: $KEEPER_RERUN_CMD"
else
  KEEPER_RERUN_CMD="./install.sh --keeper"
  KEEPER_REINSTALL_HINT_ZH="在主 checkout 里运行 ./install.sh --keeper"
  KEEPER_REINSTALL_HINT_EN="Run ./install.sh --keeper in the main checkout"
fi
KEEPER_MISSING_HINT_ZH="在主 checkout 里运行 ${KEEPER_RERUN_CMD}（每 10 分钟跑一轮 scripts/keeper.sh；状态与日志在 ~/.local/state/implement-spec-split/）"
KEEPER_MISSING_HINT_EN="Run ${KEEPER_RERUN_CMD} in the main checkout (one scripts/keeper.sh round every 10 minutes; state and log in ~/.local/state/implement-spec-split/)"
KEEPER_UNREADABLE_ZH="无法核对 keeper 登记的脚本路径"
KEEPER_UNREADABLE_EN="cannot verify the script path registered by keeper"
KEEPER_MISSING_SCRIPT_ZH="keeper 定时任务登记的脚本不存在："
KEEPER_MISSING_SCRIPT_EN="keeper's scheduled task points at a missing script: "

case "$(platform_name)" in
  macos)
    keeper_plist=$HOME/Library/LaunchAgents/$KEEPER_LABEL.plist
    if [ -f "$keeper_plist" ]; then
      if keeper_script=$(keeper_script_from_plist "$keeper_plist"); then
        if [ -f "$keeper_script" ]; then
          add basic PASS "keeper 定时任务已安装（launchd：${KEEPER_LABEL}）" "keeper's scheduled task is installed (launchd: $KEEPER_LABEL)"
        else
          add basic FAIL "${KEEPER_MISSING_SCRIPT_ZH}${keeper_script}" "${KEEPER_MISSING_SCRIPT_EN}${keeper_script}" "$KEEPER_REINSTALL_HINT_ZH" "$KEEPER_REINSTALL_HINT_EN"
        fi
      else
        add basic WARN "$KEEPER_UNREADABLE_ZH" "$KEEPER_UNREADABLE_EN" "$KEEPER_REINSTALL_HINT_ZH" "$KEEPER_REINSTALL_HINT_EN"
      fi
    else
      add basic WARN "无人值守落地建议装 keeper：./install.sh --keeper" "For unattended landing, install keeper: ./install.sh --keeper" "$KEEPER_MISSING_HINT_ZH" "$KEEPER_MISSING_HINT_EN"
    fi
    ;;
  windows)
    if MSYS2_ARG_CONV_EXCL='*' schtasks /Query /TN "$KEEPER_LABEL" >/dev/null 2>&1; then
      keeper_xml=$(MSYS2_ARG_CONV_EXCL='*' schtasks /Query /TN "$KEEPER_LABEL" /XML 2>/dev/null) || keeper_xml=
      if [ -n "$keeper_xml" ] && keeper_native=$(printf '%s' "$keeper_xml" | keeper_script_from_task_xml); then
        keeper_script=$(platform_msys_path "$keeper_native")
        if [ -f "$keeper_script" ]; then
          add basic PASS "keeper 定时任务已安装（计划任务：${KEEPER_LABEL}）" "keeper's scheduled task is installed (schtasks: $KEEPER_LABEL)"
        elif printf '%s' "$keeper_script" | LC_ALL=C grep -q '[^ -~]'; then
          # A non-ASCII path that does not exist is not reliably a missing
          # script: GBK double-byte characters (lead 0xC0-0xDF, trail
          # 0x80-0xBF) are also valid UTF-8 two-byte sequences, so strict
          # decoding "succeeds" on a garbled path and `[ -f ]` fails for the
          # wrong reason. A false FAIL hurts more than a missed one, so this
          # degrades to the unreadable WARN with the reinstall hint; only a
          # pure-ASCII path that is gone stays a FAIL (规格 #197 审查取舍项 1A).
          add basic WARN "$KEEPER_UNREADABLE_ZH" "$KEEPER_UNREADABLE_EN" "$KEEPER_REINSTALL_HINT_ZH" "$KEEPER_REINSTALL_HINT_EN"
        else
          add basic FAIL "${KEEPER_MISSING_SCRIPT_ZH}${keeper_script}" "${KEEPER_MISSING_SCRIPT_EN}${keeper_script}" "$KEEPER_REINSTALL_HINT_ZH" "$KEEPER_REINSTALL_HINT_EN"
        fi
      else
        add basic WARN "$KEEPER_UNREADABLE_ZH" "$KEEPER_UNREADABLE_EN" "$KEEPER_REINSTALL_HINT_ZH" "$KEEPER_REINSTALL_HINT_EN"
      fi
    else
      add basic WARN "无人值守落地建议装 keeper：./install.sh --keeper" "For unattended landing, install keeper: ./install.sh --keeper" "$KEEPER_MISSING_HINT_ZH" "$KEEPER_MISSING_HINT_EN"
    fi
    ;;
  *)
    add basic INFO "keeper 只在 macOS 和 Windows 上有安装方式，本机不检查" "keeper can only be installed on macOS and Windows; not checked here"
    ;;
esac

# 阶段 1
PLUGIN_FILE=$CLAUDE_DIR/plugins/installed_plugins.json
if PLUGIN_FILE=$PLUGIN_FILE node -e 'const f=process.env.PLUGIN_FILE;try{const p=JSON.parse(require("fs").readFileSync(f,"utf8")).plugins;process.exit(Object.keys(p||{}).some(k=>k.startsWith("mattpocock-skills@"))?0:1)}catch{process.exit(1)}'; then
  add stage1 PASS "mattpocock-skills 插件已安装" "The mattpocock-skills plugin is installed"
else
  add stage1 WARN "未找到 mattpocock-skills 插件" "The mattpocock-skills plugin was not found" "只影响 /implement-spec-split；在 Claude Code 运行 /plugin marketplace add mattpocock/skills 和 /plugin install mattpocock-skills@mattpocock" "Only affects /implement-spec-split; run /plugin marketplace add mattpocock/skills and /plugin install mattpocock-skills@mattpocock in Claude Code"
fi

# 阶段 3 配置状态先判定，用于决定阶段 2 缺失是 WARN 还是 FAIL。
HOOK_REGISTERED=0
RULE_INSTALLED=0

# The PreToolUse entries of settings.json whose hook command names the script:
# one matcher<US>command row each, joined with the unit separator. Not a tab:
# read folds a leading one, and an entry without a matcher (Claude Code reads
# that as every tool) starts with an empty column, which would put the command
# in the matcher's place and read the hook as not registered (MAINTAINING 第 51 条).
hooks_registered() { # script out-file
  SETTINGS_JSON=$SETTINGS_JSON HOOK_SCRIPT=$1 node - > "$2" <<'NODE'
const fs = require('fs');
let root;
try { root = JSON.parse(fs.readFileSync(process.env.SETTINGS_JSON, 'utf8')); } catch { process.exit(0); }
const entries = root?.hooks?.PreToolUse;
if (!Array.isArray(entries)) process.exit(0);
for (const entry of entries) {
  const hooks = Array.isArray(entry?.hooks) ? entry.hooks : [];
  for (const hook of hooks) {
    if (String(hook?.command || '').includes(process.env.HOOK_SCRIPT)) {
      console.log([String(entry.matcher || ''), String(hook.command || '')].join('\x1f'));
    }
  }
}
NODE
}

if [ -f "$SETTINGS_JSON" ]; then
  hooks_registered delegate-guard.js "$HOOKS_TSV"
  hooks_registered subagent-guard.js "$SUBAGENT_TSV"
  [ -s "$HOOKS_TSV" ] && HOOK_REGISTERED=1
fi
TEMPLATE_VERSION=$(sed -n 's/.*opus-codex-division: v\([0-9][0-9]*\).*/\1/p' "$SKILL_DIR/templates/global-claude-md.md" | tail -n 1)
if [ -f "$GLOBAL_CLAUDE_MD" ]; then
  INSTALLED_VERSION=$(sed -n 's/.*opus-codex-division: v\([0-9][0-9]*\).*/\1/p' "$GLOBAL_CLAUDE_MD" | tail -n 1)
  [ -n "$INSTALLED_VERSION" ] && RULE_INSTALLED=1
fi
# The No-subscription preset (规格 #104 票 #106; stage-route.sh preset
# no-claude-subscription). The table is read here, raw: stage-route.sh --print
# would migrate and write, and doctor is read-only. The two preset-target
# literals below (`claude-glm/glm-5.3` and the old `claude-glm/glm-5.4`) are
# the second place a model bump must change, after `stage-route.sh`'s
# `preset_routes` (MAINTAINING 第 27 条). The preset is on when
# design, review and diagnosis all resolve to claude-glm / glm-5.3; the preset
# never writes an expiry, so a timed line is a manual setting and does not
# count, and a table that does not parse counts as no preset. A table the
# preset wrote before 规格 #167 (the same three untimed lines on claude-glm /
# glm-5.4) is the old form: it no longer counts as the preset, the
# half-configured check below stands as it would without one, and one warning
# names it and gives the command that switches it. Then no route runs the
# official claude profile, so a global CLAUDE.md without the official division
# marker (or with a GLM one such as train3060's `glm-agent-division: v2`) is
# not half-configured.
# The preset target routes, shared by the detection and its warning below.
PRESET_CURRENT_ROUTE="claude-glm/glm-5.3"
PRESET_OLD_ROUTE="claude-glm/glm-5.4"
STAGE_ROUTE_FILE=${ISS_STAGE_ROUTE_FILE:-$HOME/.claude/state/stage-route}
NO_SUBSCRIPTION_PRESET=0
PRESET_TABLE=absent
if [ -f "$STAGE_ROUTE_FILE" ] && [ -r "$STAGE_ROUTE_FILE" ]; then
  PRESET_TABLE=$(ROUTE_FILE=$STAGE_ROUTE_FILE PRESET_CURRENT_ROUTE=$PRESET_CURRENT_ROUTE PRESET_OLD_ROUTE=$PRESET_OLD_ROUTE node -e '
    const fs = require("fs");
    const stages = ["design", "review", "diagnosis"];
    const routes = {};
    for (const raw of fs.readFileSync(process.env.ROUTE_FILE, "utf8").split(/\r?\n/)) {
      const line = raw.replace(/\s+/g, "");
      if (!line) continue;
      const match = line.match(/^([a-z]+)=([A-Za-z0-9._-]+)\/([A-Za-z0-9._-]+)\/([a-z]+)(?:@(\d+))?$/);
      if (!match) { console.log("broken"); process.exit(0); }
      const [, stage, profile, model, , until] = match;
      if (!stages.includes(stage)) continue;
      // The preset never writes an expiry: a timed line is a manual setting, so
      // it counts as neither the preset on nor the old preset form.
      if (until) continue;
      routes[stage] = `${profile}/${model}`;
    }
    const every = want => stages.every(stage => routes[stage] === want);
    console.log(every(process.env.PRESET_CURRENT_ROUTE) ? "current" : every(process.env.PRESET_OLD_ROUTE) ? "old" : "none");
  ' 2>/dev/null) || PRESET_TABLE=broken
fi
if [ "$PRESET_TABLE" = current ]; then
  NO_SUBSCRIPTION_PRESET=1
fi
if [ "$PRESET_TABLE" = old ]; then
  add stage3 WARN "无订阅预设是旧版：design、review、diagnosis 三行都是 ${PRESET_OLD_ROUTE}，不算预设已开；手工设置的 ${PRESET_OLD_ROUTE##*/} 三行（任意 effort、未写到期字段）也会触发本告警" "The No-subscription preset is the old form: design, review and diagnosis all resolve to ${PRESET_OLD_ROUTE}, so it no longer counts as the preset; three manually set ${PRESET_OLD_ROUTE##*/} lines (any effort, no expiry field) trigger this warning too" "运行 stage-route.sh preset no-claude-subscription 切到 ${PRESET_CURRENT_ROUTE##*/}" "Run stage-route.sh preset no-claude-subscription to move it to ${PRESET_CURRENT_ROUTE##*/}"
fi
if [ "$HOOK_REGISTERED" -eq 1 ] || [ "$RULE_INSTALLED" -eq 1 ]; then STAGE3_CONFIGURED=1; else STAGE3_CONFIGURED=0; fi

# 阶段 2
CODEX_BIN=$(command -v codex 2>/dev/null || true)
CODEX_VERSION=""
if [ -n "$CODEX_BIN" ]; then
  CODEX_VERSION=$(codex --version 2>/dev/null | head -n 1 | grep -o '[0-9][0-9.]*' | head -n 1 || true)
  if [ -n "$CODEX_VERSION" ]; then
    if [[ "$CODEX_VERSION" == 0.163.* || "$CODEX_VERSION" == 0.164.* ]]; then
      add stage2 PASS "codex 可用 (${CODEX_VERSION})" "codex is available (${CODEX_VERSION})"
    else
      add stage2 WARN "codex 版本为 ${CODEX_VERSION}，未经验证" "codex version is ${CODEX_VERSION} and is unverified" "先跑 scripts/selftest-codex.sh --only V1" "First run scripts/selftest-codex.sh --only V1"
    fi
  elif [ "$STAGE3_CONFIGURED" -eq 1 ]; then
    add stage2 FAIL "codex --version 无法运行" "codex --version could not run" "重装 npm i -g @openai/codex" "Reinstall with npm i -g @openai/codex"
  else
    add stage2 WARN "codex --version 无法运行" "codex --version could not run" "阶段 2/3 不可用；安装 npm i -g @openai/codex" "Stages 2/3 are unavailable; install with npm i -g @openai/codex"
  fi
elif [ "$STAGE3_CONFIGURED" -eq 1 ]; then
  add stage2 FAIL "codex 未安装" "codex is not installed" "阶段 3 已配置但后端缺失；安装 npm i -g @openai/codex" "Stage 3 is configured but its backend is missing; install with npm i -g @openai/codex"
else
  add stage2 WARN "codex 未安装" "codex is not installed" "阶段 2/3 不可用；安装 npm i -g @openai/codex" "Stages 2/3 are unavailable; install with npm i -g @openai/codex"
fi

BASE_URL=""
CONFIG_PROBLEM=""
if [ ! -f "$CONFIG_TOML" ]; then
  CONFIG_PROBLEM="config.toml 不存在"
elif ! grep -q '^\[model_providers\.custom\]' "$CONFIG_TOML"; then
  CONFIG_PROBLEM="config.toml 缺少 [model_providers.custom]"
else
  BASE_URL=$(toml_custom_value base_url)
  [ -n "$BASE_URL" ] || CONFIG_PROBLEM="config.toml 缺少 base_url"
fi
if [ -n "$CONFIG_PROBLEM" ]; then
  config_problem_en() {
    case "$CONFIG_PROBLEM" in
      *"不存在"*) printf '%s' "config.toml does not exist" ;;
      *"缺少 [model_providers.custom]"*) printf '%s' "config.toml is missing [model_providers.custom]" ;;
      *) printf '%s' "config.toml is missing base_url" ;;
    esac
  }
  CONFIG_PROBLEM_EN=$(config_problem_en)
  if [ "$STAGE3_CONFIGURED" -eq 1 ]; then
    add stage2 FAIL "$CONFIG_PROBLEM" "$CONFIG_PROBLEM_EN" "按 docs/setup.md 阶段 2 配置 custom provider" "Configure the custom provider as described in docs/setup.md stage 2"
  else
    add stage2 WARN "$CONFIG_PROBLEM" "$CONFIG_PROBLEM_EN" "阶段 2/3 不可用；按 docs/setup.md 阶段 2 配置" "Stages 2/3 are unavailable; follow docs/setup.md stage 2"
  fi
else
  add stage2 PASS "custom provider base_url 已配置" "The custom provider base_url is configured"
  WIRE_API=$(toml_custom_value wire_api)
  if [ -n "$WIRE_API" ] && [ "$WIRE_API" != "responses" ]; then
    add stage2 WARN "wire_api 是 \"$WIRE_API\"，不是 responses" "wire_api is \"$WIRE_API\", not responses" "改为 wire_api = \"responses\"" "Change it to wire_api = \"responses\""
  fi
fi

PREFLIGHT_HOST=""
PREFLIGHT_PORT=""
PREFLIGHT_STATE=skip
if [ "${CODEX_WORKER_PREFLIGHT:-}" = "off" ] || [ "${CODEX_WORKER_SKIP_PREFLIGHT:-}" = "1" ]; then
  PREFLIGHT_STATE=disabled
elif [ -n "${CODEX_WORKER_PREFLIGHT:-}" ]; then
  PREFLIGHT_HOST=${CODEX_WORKER_PREFLIGHT%:*}
  PREFLIGHT_PORT=${CODEX_WORKER_PREFLIGHT##*:}
  PREFLIGHT_STATE=address
elif [ -n "$BASE_URL" ]; then
  PREFLIGHT_URL=$BASE_URL PREFLIGHT_TSV=$PREFLIGHT_TSV node - > "$PREFLIGHT_TSV" <<'NODE'
let url;
try { url = new URL(process.env.PREFLIGHT_URL); } catch { process.exit(0); }
const host = url.hostname.replace(/^\[|\]$/g, '');
const port = url.port ? Number(url.port) : (url.protocol === 'https:' ? 443 : 80);
console.log([host, port, url.protocol.replace(':', '')].join('\t'));
NODE
  if IFS=$'\t' read -r PREFLIGHT_HOST PREFLIGHT_PORT _ < "$PREFLIGHT_TSV"; then
    PREFLIGHT_STATE=address
  else
    PREFLIGHT_STATE=invalid
  fi
fi

case "$PREFLIGHT_STATE" in
  disabled)
    add stage2 INFO "预检已通过环境变量关闭" "Preflight is disabled by an environment variable"
    ;;
  invalid)
    add stage2 WARN "无法解析预检地址" "Could not resolve the preflight address" "检查 CODEX_WORKER_PREFLIGHT 或 config.toml 的 base_url" "Check CODEX_WORKER_PREFLIGHT or base_url in config.toml"
    ;;
  address)
    case "$PREFLIGHT_HOST" in
      localhost|::1|127.*)
        if PREFLIGHT_HOST=$PREFLIGHT_HOST PREFLIGHT_PORT=$PREFLIGHT_PORT node - <<'NODE'
const net = require('net');
const socket = net.createConnection({host: process.env.PREFLIGHT_HOST, port: Number(process.env.PREFLIGHT_PORT)});
const stop = code => { socket.destroy(); process.exit(code); };
socket.once('connect', () => stop(0));
socket.once('error', () => stop(1));
setTimeout(() => stop(1), 3000);
NODE
        then
          add stage2 PASS "本地代理 $PREFLIGHT_HOST:$PREFLIGHT_PORT 可达" "Local proxy $PREFLIGHT_HOST:$PREFLIGHT_PORT is reachable"
        else
          add stage2 FAIL "本地代理 $PREFLIGHT_HOST:$PREFLIGHT_PORT 没开" "Local proxy $PREFLIGHT_HOST:$PREFLIGHT_PORT is not running" "启动本地代理，或修正 base_url 端口" "Start the local proxy or correct the base_url port"
        fi
        ;;
      *)
        add stage2 INFO "预检地址 $PREFLIGHT_HOST:$PREFLIGHT_PORT 是远程地址，跳过 TCP 探测" "Preflight address $PREFLIGHT_HOST:$PREFLIGHT_PORT is remote; TCP probing is skipped"
        ;;
    esac
    ;;
esac

# 阶段 3
if [ "$STAGE3_CONFIGURED" -eq 0 ]; then
  add stage3 INFO "阶段 3 未配置" "Stage 3 is not configured"
else
  matcher_covers() {
    local matcher=$1 tool=$2 item
    # A blank matcher is every tool (Claude Code reads "" or a missing matcher
    # as *), and it must return here: an empty pattern list is an empty array,
    # which set -u in bash 3.2 refuses to expand.
    [ -n "$matcher" ] || return 0
    IFS='|' read -ra items <<< "$matcher"
    for item in "${items[@]}"; do
      [[ $item == "$tool" ]] && return 0
    done
    return 1
  }

  # The path of <script> in a `node <path>` hook command, or nothing. A path
  # written `~/…` (hooks/README.md's snippets) comes back with the ~ expanded:
  # the shell that runs the hook expands it, so doctor judges the same file.
  hook_command_path() { # command script
    local path
    path=$(HOOK_COMMAND=$1 HOOK_SCRIPT=$2 node -e '
      const command = process.env.HOOK_COMMAND;
      const match = command.match(/(?:^|[|;&\s\/\\"])(?:node(?:\.exe)?)"?\s+(?:"([^"]+)"|\x27([^\x27]+)\x27|(\S+))/i);
      const path = match ? (match[1] || match[2] || match[3] || "") : "";
      console.log(path.includes(process.env.HOOK_SCRIPT) ? path : "");
    ')
    printf '%s' "${path/#\~\//$HOME/}"
  }

  if [ "$HOOK_REGISTERED" -eq 0 ]; then
    add stage3 FAIL "阶段 3 只配置了一半：缺少 delegate-guard hook" "Stage 3 is half-configured: the delegate-guard hook is missing" "按 docs/setup.md 阶段 3 注册 hook" "Register the hook as described in docs/setup.md stage 3"
  elif [ "$RULE_INSTALLED" -eq 0 ] && [ "$NO_SUBSCRIPTION_PRESET" -ne 1 ]; then
    add stage3 FAIL "阶段 3 只配置了一半：缺少全局 CLAUDE.md 分工标记" "Stage 3 is half-configured: the global CLAUDE.md division marker is missing" "按 docs/setup.md 阶段 3 同步模板" "Sync the template as described in docs/setup.md stage 3"
  fi

  if [ "$HOOK_REGISTERED" -eq 1 ]; then
    HOOK_MATCHER=""
    HOOK_COMMAND=""
    HOOK_PATH=""
    while IFS=$'\x1f' read -r matcher command; do
      HOOK_MATCHER=$matcher
      HOOK_COMMAND=$command
      HOOK_PATH=$(hook_command_path "$command" delegate-guard.js)
      break
    done < "$HOOKS_TSV"

    if matcher_covers "$HOOK_MATCHER" Edit && matcher_covers "$HOOK_MATCHER" Write; then
      add stage3 PASS "hook matcher 覆盖 Edit 和 Write" "The hook matcher covers Edit and Write"
    else
      add stage3 FAIL "hook matcher \"$HOOK_MATCHER\" 未同时覆盖 Edit 和 Write" "The hook matcher \"$HOOK_MATCHER\" does not cover both Edit and Write" "参考 docs/setup.md 使用 Edit|Write|NotebookEdit" "Use Edit|Write|NotebookEdit as shown in docs/setup.md"
    fi
    if matcher_covers "$HOOK_MATCHER" Bash; then
      add stage3 PASS "hook matcher 覆盖 Bash" "The hook matcher covers Bash"
    else
      add stage3 FAIL "hook matcher \"$HOOK_MATCHER\" 未覆盖 Bash" "The hook matcher \"$HOOK_MATCHER\" does not cover Bash" "flash 模式拦不住 sed -i、heredoc、> / >> 重定向和 tee；参考 hooks/README.md 和 docs/setup.md 第 3 阶段，把 Bash 加进 matcher（Edit|Write|NotebookEdit|Bash）" "Flash mode cannot block sed -i, heredocs, > / >> redirects or tee; add Bash to the matcher as shown in hooks/README.md and docs/setup.md stage 3 (Edit|Write|NotebookEdit|Bash)"
    fi

    if [ -z "$HOOK_PATH" ]; then
      add stage3 FAIL "无法从 hook command 解析 delegate-guard.js 路径" "Could not parse the delegate-guard.js path from the hook command" "使用 node <绝对路径>/delegate-guard.js" "Use node <absolute-path>/delegate-guard.js"
    elif [ ! -f "$HOOK_PATH" ]; then
      add stage3 FAIL "delegate-guard.js 不存在：$HOOK_PATH" "delegate-guard.js does not exist: $HOOK_PATH" "hook 会静默失效；修正 settings.json 里的路径" "The hook fails silently; fix the path in settings.json"
    else
      add stage3 PASS "delegate-guard.js 存在" "delegate-guard.js exists"
      EXPECTED_HOOK=$SKILL_DIR/hooks/delegate-guard.js
      if same_path "$HOOK_PATH" "$EXPECTED_HOOK"; then
        add stage3 PASS "hook 指向本技能的 delegate-guard.js" "The hook points to this skill's delegate-guard.js"
      else
        add stage3 WARN "hook 指向另一个 delegate-guard.js：$HOOK_PATH" "The hook points to a different delegate-guard.js: $HOOK_PATH" "确认这是刻意保留的副本，否则改指本技能目录" "Confirm this copy is intentional; otherwise point it at this skill directory"
      fi
      SMOKE_HOME=$TMP_ROOT/guard-home
      mkdir -p "$SMOKE_HOME"
      DELEGATE_GUARD_HOME=$SMOKE_HOME node "$HOOK_PATH" <<'JSON' >> "$SMOKE_OUT" 2>&1 || true
{"tool_name":"Write","tool_input":{"file_path":"doctor-smoke.py","content":"line\nline\nline\nline\nline\nline\nline\nline\nline\nline\nline\nline\nline\nline\nline\n"}}
JSON
      if grep -q '"permissionDecision":"deny"' "$SMOKE_OUT"; then
        add stage3 PASS "delegate-guard 冒烟测试拒绝 15 行 Write" "The delegate-guard smoke test denies a 15-line Write"
      else
        add stage3 FAIL "delegate-guard 冒烟测试未拒绝 15 行 Write" "The delegate-guard smoke test did not deny a 15-line Write" "hook 会静默失效；运行 hooks/test-delegate-guard.js 并检查配置" "The hook fails silently; run hooks/test-delegate-guard.js and inspect the configuration"
      fi
      rmdir "$SMOKE_HOME" 2>/dev/null || true
    fi
  fi

  # subagent-guard (规格 #26) keeps the flash main thread from opening a
  # code-writing subagent. Not registered is a WARN -- the rules still say not
  # to, and delegate-guard denies the subagent's writes -- but registered wrong
  # is a FAIL: then it silently does nothing.
  SUBAGENT_MATCHER=
  SUBAGENT_COMMAND=
  [ -s "$SUBAGENT_TSV" ] && IFS=$'\x1f' read -r SUBAGENT_MATCHER SUBAGENT_COMMAND < "$SUBAGENT_TSV"
  if [ -z "$SUBAGENT_COMMAND" ]; then
    add stage3 WARN "未注册 subagent-guard hook：flash 主线程仍能开会话内子代理" "The subagent-guard hook is not registered: the flash main thread can still open an in-session subagent" "按 docs/setup.md 阶段 3「同时注册 subagent-guard」注册" "Register it as described in docs/setup.md stage 3 (Register subagent-guard as well)"
  else
    add stage3 PASS "已注册 subagent-guard hook" "The subagent-guard hook is registered"
    if matcher_covers "$SUBAGENT_MATCHER" Agent; then
      add stage3 PASS "subagent-guard matcher 覆盖 Agent" "The subagent-guard matcher covers Agent"
    else
      add stage3 FAIL "subagent-guard matcher \"$SUBAGENT_MATCHER\" 未覆盖 Agent" "The subagent-guard matcher \"$SUBAGENT_MATCHER\" does not cover Agent" "参考 hooks/README.md 使用 Agent|Task" "Use Agent|Task as shown in hooks/README.md"
    fi
    SUBAGENT_PATH=$(hook_command_path "$SUBAGENT_COMMAND" subagent-guard.js)
    if [ -z "$SUBAGENT_PATH" ]; then
      add stage3 FAIL "无法从 hook command 解析 subagent-guard.js 路径" "Could not parse the subagent-guard.js path from the hook command" "使用 node <绝对路径>/subagent-guard.js" "Use node <absolute-path>/subagent-guard.js"
    elif [ ! -f "$SUBAGENT_PATH" ]; then
      add stage3 FAIL "subagent-guard.js 不存在：$SUBAGENT_PATH" "subagent-guard.js does not exist: $SUBAGENT_PATH" "hook 会静默失效；修正 settings.json 里的路径" "The hook fails silently; fix the path in settings.json"
    else
      add stage3 PASS "subagent-guard.js 存在" "subagent-guard.js exists"
      : > "$SMOKE_OUT"
      FLASH_ORCHESTRATOR=1 node "$SUBAGENT_PATH" <<'JSON' >> "$SMOKE_OUT" 2>&1 || true
{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"write the code"}}
JSON
      if grep -q '"permissionDecision":"deny"' "$SMOKE_OUT"; then
        add stage3 PASS "subagent-guard 冒烟测试拒绝 flash 主线程开子代理" "The subagent-guard smoke test denies a subagent from the flash main thread"
      else
        add stage3 FAIL "subagent-guard 冒烟测试未拒绝 flash 主线程开子代理" "The subagent-guard smoke test did not deny a subagent from the flash main thread" "hook 会静默失效；运行 hooks/test-subagent-guard.js 并检查配置" "The hook fails silently; run hooks/test-subagent-guard.js and inspect the configuration"
      fi
    fi
  fi

  if [ "$RULE_INSTALLED" -eq 1 ]; then
    if [ "$INSTALLED_VERSION" = "$TEMPLATE_VERSION" ]; then
      add stage3 PASS "全局分工规则版本为 v$INSTALLED_VERSION" "The global division rules are version v$INSTALLED_VERSION"
    else
      add stage3 WARN "全局分工规则是 v${INSTALLED_VERSION:-缺失}，模板是 v${TEMPLATE_VERSION:-缺失}" "Global division rules are v${INSTALLED_VERSION:-missing}; the template is v${TEMPLATE_VERSION:-missing}" "模板已更新，请按 docs/setup.md 第 3 阶段同步" "The template changed; sync it as described in docs/setup.md stage 3"
    fi
  fi

  OVERRIDE_FILE=$CLAUDE_DIR/state/allow-direct-edit
  if [ -f "$OVERRIDE_FILE" ]; then
    OVERRIDE_RESULT=$(OVERRIDE_FILE=$OVERRIDE_FILE node -e '
      const fs=require("fs"); const raw=fs.readFileSync(process.env.OVERRIDE_FILE,"utf8").trim();
      const at=/^\d+$/.test(raw)?Number(raw)*1000:Date.parse(raw);
      if(Number.isFinite(at)&&at>Date.now()) console.log("valid\t"+new Date(at).toISOString()); else console.log("expired\t");
    ')
    if [[ $OVERRIDE_RESULT == valid* ]]; then
      EXPIRES=${OVERRIDE_RESULT#valid$'\t'}
      add stage3 WARN "hook 当前被例外开关绕过，到 $EXPIRES 失效" "The hook is currently bypassed by the override until $EXPIRES" "如需恢复拦截，删除 $OVERRIDE_FILE" "Delete $OVERRIDE_FILE to restore enforcement"
    else
      add stage3 PASS "例外开关不存在或已过期" "The override is absent or expired"
    fi
  else
    add stage3 PASS "例外开关不存在" "The override is absent"
  fi

  GUARD_LOG=$CLAUDE_DIR/state/delegate-guard.log
  if [ -f "$GUARD_LOG" ]; then
    LAST_ERROR=$(GUARD_LOG=$GUARD_LOG node -e '
      const fs=require("fs"); const cutoff=Date.now()-7*86400000;
      let last=""; for(const line of fs.readFileSync(process.env.GUARD_LOG,"utf8").split(/\r?\n/)){
        if(!line.includes(" error ")) continue; const match=line.match(/^(\S+)/); const at=match?Date.parse(match[1]):NaN; if(Number.isFinite(at)&&at>=cutoff) last=line;
      } console.log(last);
    ')
    if [ -n "$LAST_ERROR" ]; then
      add stage3 WARN "delegate-guard.log 最近 7 天有 error：$LAST_ERROR" "delegate-guard.log has an error in the last 7 days: $LAST_ERROR" "运行 hooks/test-delegate-guard.js 并检查 hook 路径" "Run hooks/test-delegate-guard.js and check the hook path"
    else
      add stage3 PASS "delegate-guard.log 最近 7 天没有 error" "delegate-guard.log has no errors in the last 7 days"
    fi
  fi
fi

if [ "$WITH_GLM" -eq 1 ]; then
  if bash "$SKILL_DIR/scripts/selftest-codex.sh" --only L1 > "$GLM_OUT" 2>&1; then
    add stage2 PASS "GLM 连通性测试通过" "The GLM connectivity test passed"
  else
    add stage2 FAIL "GLM 连通性测试失败" "The GLM connectivity test failed" "查看上方 selftest 输出和本地代理状态" "Check the selftest output above and the local proxy"
  fi
  cat "$GLM_OUT"
fi

CHECK_FILE=$CHECKS LANG_MODE=$LANG_MODE JSON_MODE=$JSON_MODE node <<'NODE'
const fs = require('fs');
const rows = fs.readFileSync(process.env.CHECK_FILE, 'utf8').trim().split('\n')
  .filter(Boolean).map(line => JSON.parse(line));
const summary = {pass: 0, warn: 0, fail: 0, info: 0};
for (const row of rows) summary[row.level.toLowerCase()] += 1;
if (process.env.JSON_MODE === '1') {
  process.stdout.write(JSON.stringify({
    checks: rows.map(({group, level, message, messageEn, hint, hintEn}) => ({
      group,
      level,
      message: process.env.LANG_MODE === 'en' ? messageEn : message,
      hint: process.env.LANG_MODE === 'en' ? (hintEn || '') : (hint || ''),
    })),
    summary,
  }) + '\n');
} else {
  const labels = {zh: ['基础', '阶段 1', '阶段 2', '阶段 3'], en: ['Basic', 'Stage 1', 'Stage 2', 'Stage 3']};
  const language = process.env.LANG_MODE;
  const keys = ['basic', 'stage1', 'stage2', 'stage3'];
  for (const key of keys) {
    const group = rows.filter(row => row.group === key);
    if (!group.length) continue;
    console.log(`## ${labels[language][keys.indexOf(key)]}`);
    for (const row of group) {
      const message = language === 'en' ? row.messageEn : row.message;
      const hint = language === 'en' ? (row.hintEn || '') : (row.hint || '');
      console.log(`[${row.level.toUpperCase()}] ${message}${hint ? ` -> ${hint}` : ''}`);
    }
  }
  console.log(`PASS ${summary.pass} / WARN ${summary.warn} / FAIL ${summary.fail}`);
}
NODE

if grep -q '"level":"FAIL"' "$CHECKS"; then exit 1; fi
exit 0
