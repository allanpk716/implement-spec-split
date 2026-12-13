#!/usr/bin/env bash
# 本机安装脚本（规格 #58、#104），四段：
#   1. 技能软链（票 #63）：扫描 git 跟踪的、含 SKILL.md 的目录（根技能 + 子技能），
#      逐个确保 $ISS_SKILLS_DIR/<name> 是指向运行脚本的 checkout 对应目录的软链；仓库里已
#      不存在的技能留下的悬空链删掉；同名真实目录不动、只警告。
#   2. 本机配置期望项（票 #64）：一张「仓库声明的期望配置项」清单（数据，见下），每项
#      标方向 tighten（收紧）或 loosen（放宽）。tighten 且本机不满足：先把 settings.json
#      备份到 <settings 所在目录>/backups/install-<时间戳>/，用 node 原地改，再校验改后
#      的文件是合法 JSON，不是就用备份还原、记 FAIL。loosen 一律不改，只列进「未执行的
#      放宽项」（人类可读输出的一节，--json 的独立数组）。hook 没注册的期望项不算漂移：
#      不处理、不报告（阶段 3 是用户可选采纳的）。doctor 接入（#65）、落地流程接入（#66）
#      不在这里。
#
# 运行脚本的 checkout 指运行本脚本的那份 checkout（脚本所在目录的仓库根，按物理路径）。
# 经软链调用（bash ~/.claude/skills/implement-spec-split/install.sh）时也以脚本
# 真正所在的目录为准，不猜别的 checkout。「指向正确」按链解析到的物理目录判定，
# 不看链接文字：README 里经 ~/.claude/skills/implement-spec-split/<name> 写的链
# 解析到同一目录，同样算就位。
#
# 用法：./install.sh [--check] [--json] [--allow-worktree] [--help] [--keeper [--uninstall]]
#   （-h 等同 --help；与未知参数时打印的 usage 行同一个写法）
#   默认    安装：建缺的链、改指错的链、删悬空链、补不满足的 tighten 项，每处修改
#           打印一行；重复运行零修改。任意不带 --check 的运行在写任何全局状态前先
#           判定运行脚本的 checkout：linked worktree、当前不在 main 分支、detached
#           HEAD 三者任一命中即以退出码 2 拒绝（规格 #199 票 #205），一行 stderr
#           写明命中原因、从主 checkout 运行的出路命令与 --allow-worktree 的定位
#   --check 只报告不改（各段都是：不写文件、不建备份）；退出码 0 = 全部就位，1 = 还有
#           未就位的
#   --json  只输出一个 JSON 对象，形状沿用 scripts/doctor.sh（checks 数组 + summary）
#   --allow-worktree  仅 owner 可传、代理不得传：只跳过默认安装段的上面这份 checkout
#           判定（linked worktree / 非 main / detached HEAD）；--keeper 不认它，带
#           --keeper 从 linked worktree 跑即使带旗标也拒绝
#   --keeper  选装 keeper（规格 #104 票 #111）：macOS 在本用户下写一份 launchd plist
#           （~/Library/LaunchAgents/io.github.implement-spec-split.keeper.plist，
#           Label 不含作者名，StartInterval 600），Windows 用 schtasks 建每 10 分钟
#           一次的用户级计划任务；两者都跑本 checkout 的 scripts/keeper.sh --once。
#           重复安装零修改（plist / 计划任务一致时不碰 launchctl / schtasks）。
#   --uninstall 只与 --keeper 一起用：卸掉 keeper（launchctl bootout + 删 plist /
#           schtasks /Delete），已经是未安装状态时零修改。
#
# 退出码：0 全部就位；1 仍有未就位的（另一份 clone 的真实目录、建链失败、Windows 上
#   建不出 junction 时的手工步骤、--check 下不满足的 tighten 项、未执行的放宽项、
#   settings.json 解析不了、改后校验不过）；2 跑不起来，按脚本里的先后顺序：缺命令（node、git）、定位不到
#   脚本所在目录、不在 git checkout 里、运行脚本的 checkout 不是可写入的主 checkout
#   （linked worktree、不在 main 分支、detached HEAD；--check 只读豁免）、
#   HOME 未设（也没设 ISS_SKILLS_DIR /
#   ISS_CLAUDE_SETTINGS / CLAUDE_CONFIG_DIR）、期望项清单读不了或不是 JSON 数组、
#   建不出临时目录（mktemp -d）、建不出技能目录、仓库里没有跟踪的 SKILL.md；
#   64 用法错误。
#
# 环境变量：ISS_SKILLS_DIR  软链落点，默认 ~/.claude/skills；测试与冒烟指向临时目录，
#     设了它脚本只改它指向的位置。
#   ISS_CLAUDE_SETTINGS  settings.json 的位置，默认 ${CLAUDE_CONFIG_DIR:-~/.claude}/
#     settings.json（doctor.sh 读的同一个文件）；备份目录从它所在目录推导。测试与冒烟
#     指向临时文件，绝不拿真实的试。
#   ISS_CONFIG_EXPECTATIONS_FILE  换入一份期望项清单（JSON 数组），默认用下面内置的
#     那份；测试用它指夹具。
#   ISS_BIN_DIR  启动器的安装目录，默认 ~/.local/bin；测试与冒烟指向临时目录。
#   ISS_LAUNCHER_DATA_DIR  启动器数据（每档案的 .env、settings、system prompt）的
#     落点，默认 ${XDG_DATA_HOME:-~/.local/share}/implement-spec-split/launchers；
#     测试与冒烟指向临时目录。
#   ISS_INSTALL_FAULT  仅 scripts/test-install.sh 用：corrupt-settings = 写完 settings.json
#     之后、校验之前把文件换成坏 JSON，走一遍「校验不过用备份还原」。
#
# 期望项清单（数据）：JSON 数组，每项
#   {"id": …, "direction": "tighten"|"loosen", "check": {…}, "fix": …}
#   check.type 目前只有 preToolUseMatcher：{"hook": "<脚本名>", "include": [工具…],
#   "exclude": [工具…]}。与 doctor.sh 同口径：取第一条 hooks.PreToolUse[] 里 command 含
#   <脚本名> 的注册，matcher 按 | 切开逐项字面比较，空 matcher 视为全覆盖；include 都在
#   且 exclude 都不在才算满足。
#   fix 是 tighten 项不满足时的修正方式，目前只有 append-matcher-tools：把缺的 include
#   工具按清单顺序追加到 matcher 末尾，已有的（如 NotebookEdit）原样保留。loosen 项
#   不看 fix，永远不修正。
#
# Windows（scripts/lib-platform.sh 的 platform_is_windows 判定，与 doctor.sh 同口径）
# 上技能落点是目录联接（junction），不是软链：Git Bash 的 `[ -L ]` 与 readlink 看不见
# junction，PowerShell 的 `(Get-Item).Target` 才读得出指向。缺的用
# `cmd //c mklink /J` 建（路径经 cygpath -w；mklink /J 不需要管理员权限），已有
# junction 核对指向、指错或悬空就改指（cmd 的 rmdir 删旧的，绝不用 `rm -r`：对
# junction 递归删除可能删到目标目录的内容），仓库里已没有的技能留下的悬空 junction
# 删掉；同名的真实目录照旧不动、只 WARN。建不出 junction（cmd 缺失、mklink 失败）时
# 才打印手工步骤（README 原话：mklink /J，或者直接复制）记 WARN。第二段只经 node
# 读写文件，各平台一样。
#
# 第三段：启动器（规格 #104 票 #109；ADR 0005）。仓库的 launchers/ 里是一个 bash
# 模板（claude-launcher.sh）加每档案一份数据（glm / flash / deepseek 的端点、模型档位、
# 子代理模型、上下文窗口、标记；前两个还有通用版 settings 与 system prompt）。本段把
# 模板渲染成 <bin>/claude-<档案>（默认 <bin> = ~/.local/bin，ISS_BIN_DIR 覆盖），把数据
# 装到 <data>/<档案>（默认 ${XDG_DATA_HOME:-~/.local/share}/implement-spec-split/
# launchers，ISS_LAUNCHER_DATA_DIR 覆盖）；Windows 上另写 .cmd 垫片。settings 里的
# @ISS_HOOKS_DIR@ 换成运行脚本的 checkout 里的 hooks/（仓库文件不带机器路径）。同名文件不是本仓库
# 装的不覆盖，只 WARN。openclaude：PATH 上没有就装一个指向 claude-flash 的垫片；已有且
# 是我们的（垫片里的标记行）算就位；已有但不是我们的不动，WARN 并给出 Orca 设置里命令
# 覆盖的改法。启动器目录不在 PATH 上 WARN。--check 只报告，--json 的结果在这段是
# group launchers 的行（doctor 不转译它们，由它自己的检查判）。
#
# 第四段：keeper（规格 #104 票 #111，选装）。只有给了 --keeper 才跑。macOS 在本用户
# 名下写一份 launchd plist（~/Library/LaunchAgents/io.github.implement-spec-split.keeper.plist：
# Label 不含作者名，StartInterval 600 即每 10 分钟一次，RunAtLoad，PATH 取安装时的，
# 命令是本 checkout 的 /bin/bash scripts/keeper.sh --once），再 launchctl bootstrap
# gui/<uid>；Windows（Git Bash）用 `schtasks /Create /SC MINUTE /MO 10` 建同名的
# 用户级计划任务，命令是本 checkout 的 keeper。--keeper --uninstall 对称地卸掉
# （launchctl bootout + 删 plist / schtasks /Delete）。安装与卸载都幂等：已经一致时
# 不写文件、不调 launchctl / schtasks。--check 只报告（缺了 / 不一致记 FAIL）。不给
# --keeper 时这一段不跑，install 的行为、输出和退出码与加这一段之前逐字相同。
# keeper 的状态和日志默认在 ~/.local/state/implement-spec-split/（scripts/keeper.sh）。
#
# --json 形状（#65 的 doctor 靠它读结果；键序固定，两次运行间稳定）：
#   {"mode":"install"|"check","windows":bool,"mainCheckout":"<物理路径>","skillsDir":"<原样>",
#    "claudeSettings":"<原样>",
#    "checks":[{"group":"skills"|"config"|"launchers"|"keeper","level":"PASS|WARN|FAIL","status":…,"changed":bool,
#               "name":…,"dir":…,"link":…,"target":…,"message":…,"hint":…}],
#    "unexecutedLoosenings":[…checks 里 status 为 loosen 的行…],
#    "summary":{"pass":n,"warn":n,"fail":n,"info":n,"changed":n,"drift":n}}
#   mainCheckout 是历史键名：值为运行脚本的 checkout（脚本实际所在的 checkout）的
#   物理路径，键名、键序与取值都为兼容保留不变。
#   level 是这次运行之后的状态：安装模式下建好的链（Windows 上是 junction）、补好的
#   tighten 项是 PASS，changed=true 的行是修改；status 取 ok | created | relinked |
#   removed | missing | wrong | dangling | real-dir | manual | tightened | unmet |
#   loosen | error（manual = 该建的 junction 建不出来，hint 里是手工步骤）。group config 的行：
#   name 是期望项 id，link 是 settings.json，dir / target 为空；未执行的放宽项是 WARN
#   （机器与期望不一致，只是脚本不替人改）。退出码看 drift（level 不是 PASS 的行数），
#   不只看 FAIL——Windows 的 WARN、放宽项的 WARN 也是漂移。

set -u

# The checkout is where this script lives; never one inherited from the caller.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

CHECK_MODE=0
JSON_MODE=0
ALLOW_WORKTREE=0
KEEPER_MODE=0
KEEPER_UNINSTALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK_MODE=1; shift ;;
    --json) JSON_MODE=1; shift ;;
    --allow-worktree) ALLOW_WORKTREE=1; shift ;;
    --keeper) KEEPER_MODE=1; shift ;;
    --uninstall) KEEPER_UNINSTALL=1; shift ;;
    -h|--help)
      cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --check      Report only; change nothing (no link, no settings.json, no
               backup, no plist, no scheduled task). Exit 1 when anything is
               not in place.
  --json       Output one JSON object only
  --allow-worktree
               Owner-only escape hatch: run the ordinary install from a checkout
               that is not the main one (a linked worktree, a checkout off main,
               or a detached HEAD). Only the owner may pass it; agents must not.
               It never applies to --keeper.
  --keeper     Also install the keeper (规格 #104 票 #111): a per-user launchd
               plist on macOS (~/Library/LaunchAgents/io.github.implement-spec-split.keeper.plist,
               every 10 minutes) or a per-user scheduled task on Windows
               (schtasks, every 10 minutes), either running this checkout's
               scripts/keeper.sh --once. Re-running changes nothing once it is
               in place.
  --uninstall  With --keeper: remove the keeper again (launchctl bootout and
               the plist; schtasks /Delete). Removing an absent one changes
               nothing.
  -h, --help   Show this help

Without --check the install writes global state, so it refuses (exit 2) to run
from a linked worktree, from a checkout that is not on `main`, or from a
detached HEAD, and prints the main checkout's command to run there instead. The
read-only --check forms are exempt; --json alone is not.

For every directory git tracks with a SKILL.md (the root skill and the
sub-skills), makes ~/.claude/skills/<name> a symlink to that directory in the
checkout this script runs from, removes dangling links left by skills the
checkout no longer has, and never touches a real directory of the same name
(it warns instead). Re-running changes nothing once everything is in place.

Then the launchers (票 #109): renders launchers/claude-launcher.sh into
<ISS_BIN_DIR>/claude-<profile> (default ~/.local/bin) with the profile's data
under <ISS_LAUNCHER_DATA_DIR>, writes .cmd shims on Windows, warns when the
directory is not on PATH, and installs an openclaude shim pointing at
claude-flash unless an openclaude is already there (a foreign one is left
alone with a warning).

Then the local configuration: every expectation the checkout declares (v1: the
delegate-guard PreToolUse matcher must cover Edit, Write and Bash; a hook that
is not registered is left alone) is checked against settings.json. A tighten
item not met is applied with node after the file is backed up to
backups/install-<timestamp>/ beside it, and the result is validated as JSON.
A loosen item is never applied: it is listed under unexecuted loosenings.

Environment:
  ISS_BIN_DIR                  Where the launchers go (default ~/.local/bin).
  ISS_LAUNCHER_DATA_DIR        Where the launcher data goes (default
                               ${XDG_DATA_HOME:-~/.local/share}/implement-spec-split/launchers).
  ISS_SKILLS_DIR               Where the links go (default ~/.claude/skills).
  ISS_CLAUDE_SETTINGS          settings.json to check (default
                               ${CLAUDE_CONFIG_DIR:-~/.claude}/settings.json).
  ISS_CONFIG_EXPECTATIONS_FILE A JSON file replacing the built-in expectation
                               list (tests use it).

On Windows (Git Bash) the skill is a directory junction instead of a symlink:
a missing one is made with `cmd //c mklink /J` (no administrator rights), a
present one is read through PowerShell's (Get-Item).Target, re-pointed when it
points elsewhere and removed when the checkout no longer has that skill. A real
directory at the name is left alone with a warning. The manual step (mklink
/J, or copy) is printed only when the junction cannot be made automatically.

Exit codes: 0 all in place; 1 something is not in place; 2 could not run;
64 usage error.
EOF
      exit 0
      ;;
    *) echo "unknown argument: $1" >&2; echo "usage: ./install.sh [--check] [--json] [--allow-worktree] [--help] [--keeper [--uninstall]]" >&2; exit 64 ;;
  esac
done
if [ "$KEEPER_UNINSTALL" -eq 1 ] && [ "$KEEPER_MODE" -eq 0 ]; then
  echo "--uninstall goes with --keeper: ./install.sh --keeper --uninstall" >&2
  echo "usage: ./install.sh [--check] [--json] [--allow-worktree] [--help] [--keeper [--uninstall]]" >&2
  exit 64
fi

for tool in node git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "required command not found: $tool" >&2; exit 2; }
done

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P) || { echo "cannot locate the script directory: $0" >&2; exit 2; }

# shellcheck source=scripts/lib-platform.sh
. "$SCRIPT_DIR/scripts/lib-platform.sh" || { echo "cannot load scripts/lib-platform.sh" >&2; exit 2; }

# The checkout question goes to git with the script directory in the native
# spelling (platform_native_path): on Windows a `git` on PATH that MSYS does
# not convert arguments for -- the suites' tools directories carry git under an
# extension-less copy, where the POSIX `/c/...` form reaches git literally --
# would answer "not a git checkout" for a real checkout (票 #292). A native
# drive-letter path is unambiguous for every git, and the answer is put back
# into this shell's spelling by the cd + pwd -P below.
REPO_ROOT=$(git -C "$(platform_native_path "$SCRIPT_DIR")" rev-parse --show-toplevel 2>/dev/null) || { echo "not a git checkout: ${SCRIPT_DIR}（运行脚本的 checkout 取脚本所在的仓库根）" >&2; exit 2; }
REPO_ROOT=$(cd "$REPO_ROOT" && pwd -P)

# The main checkout this repository belongs to, when it can be told (规格 #197
# 审查取舍项 2、4、5; 规格 #199 票 #205). platform_main_checkout answers for a
# linked worktree's main checkout and for this checkout itself otherwise; only a
# linked worktree whose main cannot be told (a bare repository,
# --separate-git-dir, git's failure) leaves it empty, and every caller below then
# falls back to the literal checkout. Both guards and --check's keeper hints need
# it, so it is asked once here for every run that gets this far -- the read-only
# --check included.
KEEPER_MAIN=
KEEPER_RERUN_INSTALL=
KEEPER_RERUN_UNINSTALL=
KEEPER_MAIN=$(platform_main_checkout "$SCRIPT_DIR") || KEEPER_MAIN=
# The one spelling of the keeper rerun command, shared with doctor.sh (规格 #197
# 审查三轮 Standards 2): it names the main checkout when that can be told, else
# the literal relative command. The main checkout (or empty when it cannot be
# told) is passed in so the git layout is read once, not four times (规格 #197
# 拍板修复 Standards 4、复审收尾 Standards 2). These are the --check hints' plain
# spelling; the refusals below ask the same functions for a reason-aware command
# (规格 #199 审查 round 1 取舍 1A).
KEEPER_RERUN_INSTALL=$(platform_keeper_rerun_cmd "$KEEPER_MAIN" install)
KEEPER_RERUN_UNINSTALL=$(platform_keeper_rerun_cmd "$KEEPER_MAIN" uninstall)

# Without --check this script writes global state -- skill links, settings.json,
# the launchers, and with --keeper a per-user schedule that runs this checkout's
# scripts/keeper.sh (票 #184、#200；规格 #199 票 #205). None of that may point at
# a checkout that is temporary or off the line, so every writing run first judges
# the checkout the script lives in through platform_install_guard_reason, the one
# place the three conditions settle: a linked worktree, a checkout that is not on
# `main`, or a detached HEAD is refused with exit 2 and given a way out -- the
# main checkout's command, or, for a non-main / detached checkout where that is
# this checkout itself, `git -C "<dir>" switch main && bash "<dir>/install.sh"…`
# so following it actually works (规格 #199 审查 round 1 取舍 1A). The read-only
# --check forms write nothing and stay exempt; --json alone is not read-only, so
# it is refused too. --allow-worktree is the owner's escape hatch for the ordinary
# install only; --keeper never reads it (a schedule pointing into a temporary
# worktree has no use). Every keeper refusal names the owner-only flag; the
# linked-worktree one keeps the install/uninstall wording and rerun prefix it had
# (规格 #197), the non-main and detached ones use the three-condition wording.
# This runs before TMP_ROOT and before the skills, settings and launcher segments,
# so a refused run touches nothing and calls no launchctl / schtasks. Exit 2 is
# the script's "could not run".
GUARD_REASON=
if [ "$CHECK_MODE" -eq 0 ]; then
  GUARD_REASON=$(platform_install_guard_reason "$SCRIPT_DIR") || GUARD_REASON=
fi
if [ -n "$GUARD_REASON" ]; then
  case "$GUARD_REASON" in
    linked-worktree) guard_why='运行脚本的 checkout 是 linked worktree' ;;
    non-main-branch) guard_why='运行脚本的 checkout 不在 main 分支上' ;;
    detached-head) guard_why='运行脚本的 checkout 是 detached HEAD' ;;
    *) guard_why='运行脚本的 checkout 不是主 checkout' ;;
  esac
  if [ "$KEEPER_MODE" -eq 1 ]; then
    if [ "$KEEPER_UNINSTALL" -eq 1 ]; then
      verb='卸载'
      keeper_action=uninstall
      why='定时任务属于主 checkout'
    else
      verb='安装'
      keeper_action=install
      why='定时任务会指向这份工作区里将被删除的 scripts/keeper.sh'
    fi
    # The rerun command comes from platform_keeper_rerun_cmd, the same function
    # doctor.sh's hints use, so the spelling is the one the main checkout's guard
    # accepts (规格 #197 审查三轮 Standards 2); the guard reason makes a non-main /
    # detached refusal first switch back to main (规格 #199 审查 round 1 取舍 1A).
    rerun=$(platform_keeper_rerun_cmd "$KEEPER_MAIN" "$keeper_action" "$GUARD_REASON")
    if [ "$GUARD_REASON" = linked-worktree ]; then
      echo "不能从 linked worktree ${verb} keeper：${why}；在主 checkout 里运行 ${rerun}；--allow-worktree 仅 owner 可传、代理不得传（--keeper 不认该旗标）" >&2
    else
      echo "不能${verb} keeper：${guard_why}，定时任务属于主 checkout；在主 checkout 里运行 ${rerun}；--allow-worktree 仅 owner 可传、代理不得传（--keeper 不认该旗标）" >&2
    fi
    exit 2
  fi
  if [ "$ALLOW_WORKTREE" -eq 0 ]; then
    rerun=$(platform_install_rerun_cmd "$KEEPER_MAIN" "$GUARD_REASON")
    echo "不能跑 install.sh：${guard_why}；在主 checkout 里运行 ${rerun}；--allow-worktree 仅 owner 可传、代理不得传（只跳过默认安装段的判定）" >&2
    exit 2
  fi
fi

[ -n "${ISS_SKILLS_DIR:-}" ] || [ -n "${HOME:-}" ] || { echo "HOME is not set; set ISS_SKILLS_DIR" >&2; exit 2; }
SKILLS_DIR=${ISS_SKILLS_DIR:-$HOME/.claude/skills}

# settings.json: the file doctor.sh reads, unless ISS_CLAUDE_SETTINGS says otherwise.
[ -n "${ISS_CLAUDE_SETTINGS:-}" ] || [ -n "${CLAUDE_CONFIG_DIR:-}" ] || [ -n "${HOME:-}" ] || { echo "HOME is not set; set ISS_CLAUDE_SETTINGS" >&2; exit 2; }
SETTINGS_JSON=${ISS_CLAUDE_SETTINGS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json}
SETTINGS_BASE=$(basename -- "$SETTINGS_JSON")

# 期望项清单（数据）：仓库对本机配置的期望，每项 id、direction（tighten 收紧 / loosen
# 放宽）、check（怎么检查）、fix（tighten 不满足时怎么修正；loosen 不看它）。v1 唯一一项：
# delegate-guard 的 PreToolUse matcher 覆盖 Edit、Write、Bash——与 doctor.sh「覆盖 Edit 和
# Write」「覆盖 Bash」两项同口径。NotebookEdit 不要求（README 只把 Bash 写成必须），
# 已有则原样保留。测试用 ISS_CONFIG_EXPECTATIONS_FILE 换入夹具（v1 没有 loosen 项，
# 「loosen 从不修改」只能靠夹具验证）。读不了或不是 JSON 数组 = 跑不起来，退出 2。
DEFAULT_EXPECTATIONS='[
  {
    "id": "delegate-guard-matcher",
    "direction": "tighten",
    "check": {"type": "preToolUseMatcher", "hook": "delegate-guard.js", "include": ["Edit", "Write", "Bash"]},
    "fix": "append-matcher-tools"
  }
]'
if [ -n "${ISS_CONFIG_EXPECTATIONS_FILE:-}" ]; then
  EXPECTATIONS_SOURCE=$ISS_CONFIG_EXPECTATIONS_FILE
  EXPECTATIONS=$(cat "$EXPECTATIONS_SOURCE" 2>/dev/null) || { echo "cannot read the expectation list: ${EXPECTATIONS_SOURCE}" >&2; exit 2; }
else
  EXPECTATIONS_SOURCE='install.sh 内置的期望项清单'
  EXPECTATIONS=$DEFAULT_EXPECTATIONS
fi
EXPECTATIONS=$EXPECTATIONS node -e 'if (!Array.isArray(JSON.parse(process.env.EXPECTATIONS))) process.exit(1);' 2>/dev/null \
  || { echo "the expectation list is not a JSON array: ${EXPECTATIONS_SOURCE}" >&2; exit 2; }

if platform_is_windows; then IS_WINDOWS=1; else IS_WINDOWS=0; fi

TMP_ROOT=$(mktemp -d) || { echo "cannot create a temporary directory" >&2; exit 2; }
ROWS=$TMP_ROOT/rows.tsv
EVAL=$TMP_ROOT/expect.tsv
LOOSEN=$TMP_ROOT/loosen.txt
ERR=$TMP_ROOT/err
cleanup() {
  rm -f "$ROWS" "$EVAL" "$LOOSEN" "$ERR" "$TMP_ROOT/keeper.plist"
  rmdir "$TMP_ROOT" 2>/dev/null || true
}
trap cleanup EXIT INT TERM
: > "$ROWS"
: > "$LOOSEN"

N_PASS=0
N_WARN=0
N_FAIL=0
N_CHANGED=0
N_LOOSEN=0

# add_row <group> <LEVEL> <status> <changed 0|1> <name> <dir> <link> <target> <message> [hint]
# Records one result: a row for --json, a line for the terminal (one line per
# change, as the spec asks). A loosen row (an unexecuted loosening) is also
# collected for the 未执行的放宽项 section and array.
add_row() {
  local group=$1 level=$2 status=$3 changed=$4 name=$5 dir=$6 link=$7 target=$8 message=$9 hint=${10:-} suffix=
  printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' \
    "$group" "$level" "$status" "$changed" "$name" "$dir" "$link" "$target" "$message" "$hint" >> "$ROWS"
  case "$level" in
    PASS) N_PASS=$((N_PASS + 1)) ;;
    WARN) N_WARN=$((N_WARN + 1)) ;;
    FAIL) N_FAIL=$((N_FAIL + 1)) ;;
  esac
  [ "$changed" -eq 1 ] && N_CHANGED=$((N_CHANGED + 1))
  if [ "$status" = loosen ]; then
    N_LOOSEN=$((N_LOOSEN + 1))
    printf '%s\n' "$message" >> "$LOOSEN"
  fi
  if [ "$JSON_MODE" -eq 0 ]; then
    [ -n "$hint" ] && suffix=" -> ${hint}"
    printf '[%s] %s%s\n' "$level" "$message" "$suffix"
  fi
}

# The skills segment's rows (group skills): add <LEVEL> <status> <changed 0|1>
# <name> <dir> <link> <target> <message> [hint].
add() {
  add_row skills "$@"
}

# The physical path of an existing directory (every symlink resolved), or nothing.
phys() {
  (cd "$1" 2>/dev/null && pwd -P)
}

# manual_hint <link> <target> [remove-first]: the Windows manual step, README's
# wording (mklink /J, or copy) with the two paths filled in. Printed only when
# the junction cannot be made automatically (cmd missing, mklink failed).
manual_hint() {
  local step
  step="在 cmd.exe 里执行：mklink /J \"$(platform_win_path "$1")\" \"$(platform_win_path "$2")\"，或者直接复制"
  if [ -n "${3:-}" ]; then
    printf '先删除 "%s"，再%s' "$(platform_win_path "$1")" "$step"
  else
    printf '%s' "$step"
  fi
}

# The directory links are made and read through scripts/lib-platform.sh's
# platform_link_dir / platform_link_target / platform_unlink_dir (ADR 0005), so
# this installer and the tests that read its links agree on what a junction is
# (票 #112). They translate paths with platform_win_path themselves.

# skill_name <SKILL.md>: the frontmatter name, or nothing.
skill_name() {
  local file=$1
  [ "$(head -n 1 "$file" | tr -d '\r')" = "---" ] || return 0
  tr -d '\r' < "$file" | sed -n '2,/^---$/p' | sed -n 's/^name:[[:space:]]*//p' | head -n 1 \
    | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e "s/^['\"]//" -e "s/['\"]$//"
}

# inside_repo <path>: whether <path> lies under the checkout, judged by its
# nearest existing ancestor (the path itself may be gone -- that is the point).
inside_repo() {
  local path=$1 rest= ancestor=
  while [ -n "$path" ] && [ ! -e "$path" ]; do
    rest=/${path##*/}${rest}
    path=${path%/*}
    [ -n "$path" ] || path=/
  done
  [ -n "$path" ] || return 1
  ancestor=$(phys "$path") || return 1
  [ -n "$ancestor" ] || return 1
  case "${ancestor}${rest}/" in "${REPO_ROOT}"/*) return 0 ;; esac
  return 1
}

# relink <dir> <name> <link> <target> <what>: replace a wrong or dangling link;
# <what> describes the old one ("悬空链 <path>" or "指向 <path>"). A symlink is
# never a real directory, so replacing it loses nothing.
relink() {
  local dir=$1 name=$2 link=$3 target=$4 what=$5
  if rm -f "$link" && ln -s "$target" "$link" 2>"$ERR"; then
    add PASS relinked 1 "$name" "$dir" "$link" "$target" "${name} 已改指（原为${what}）" "$target"
  else
    add FAIL error 0 "$name" "$dir" "$link" "$target" "${name} 改指失败：$(tr '\n' ' ' < "$ERR")" ""
  fi
}

# windows_skill <dir> <name> <link> <target>: on Git Bash for Windows the
# skill is a directory junction. A missing one is made (`cmd //c mklink /J`); a
# present one is read through PowerShell's `(Get-Item).Target` -- right is in
# place, pointing elsewhere or dangling is re-pointed (removed with cmd's
# rmdir, then made again). A junction at the name of a skill the checkout no
# longer has is stale_links' to remove. A real directory at the name is never
# touched. The manual step is printed only when the junction cannot be made:
# cmd missing, mklink failed, or the old junction cannot be removed.
windows_skill() {
  local dir=$1 name=$2 link=$3 target=$4 old jt actual what
  # A symlink (made by hand, or by an older installer) is judged by where it
  # resolves; a wrong or dangling one is replaced by a junction. `rm -f` is
  # safe for it: it is a symlink, not a junction.
  if [ -L "$link" ]; then
    old=$(readlink "$link")
    if [ -e "$link" ] && [ "$(phys "$link")" = "$target" ]; then
      add PASS ok 0 "$name" "$dir" "$link" "$target" "${name} 软链已指向运行脚本的 checkout" "$target"
      return
    fi
    if [ "$CHECK_MODE" -eq 1 ]; then
      if [ -e "$link" ]; then
        actual=$(phys "$link"); [ -n "$actual" ] || actual=$old
        add FAIL wrong 0 "$name" "$dir" "$link" "$target" "${name} 指向别处（软链）：${actual}（运行脚本的 checkout 是 ${target}）" "运行 ${REPO_ROOT}/install.sh 改指"
      else
        add FAIL dangling 0 "$name" "$dir" "$link" "$target" "${name} 悬空软链：${old} 不存在" "运行 ${REPO_ROOT}/install.sh 改指"
      fi
      return
    fi
    if rm -f "$link" && platform_link_dir "$target" "$link" 2>"$ERR"; then
      add PASS relinked 1 "$name" "$dir" "$link" "$target" "${name} 已改指（原为软链 ${old}）" "$target"
    else
      add WARN manual 0 "$name" "$dir" "$link" "$target" "${name} 软链改指失败：$(tr '\n' ' ' < "$ERR")" "$(manual_hint "$link" "$target")"
    fi
    return
  fi
  jt=$(platform_link_target "$link")
  if [ -n "$jt" ]; then
    actual=$jt
    actual=${actual%/}
    if [ "$actual" = "${target%/}" ] || { [ -e "$link" ] && [ "$(phys "$link")" = "$target" ]; }; then
      add PASS ok 0 "$name" "$dir" "$link" "$target" "${name} 已指向运行脚本的 checkout（junction）" "$target"
      return
    fi
    if [ -e "$actual" ]; then what="指向 ${actual}"; else what="悬空指向 ${actual}"; fi
    if [ "$CHECK_MODE" -eq 1 ]; then
      if [ -e "$actual" ]; then
        add FAIL wrong 0 "$name" "$dir" "$link" "$target" "${name} 指向别处（junction）：${actual}（运行脚本的 checkout 是 ${target}）" "运行 ${REPO_ROOT}/install.sh 改指"
      else
        add FAIL dangling 0 "$name" "$dir" "$link" "$target" "${name} 悬空链（junction）：${actual} 不存在" "运行 ${REPO_ROOT}/install.sh 改指"
      fi
      return
    fi
    if platform_unlink_dir "$link" 2>"$ERR"; then
      if platform_link_dir "$target" "$link" 2>"$ERR"; then
        add PASS relinked 1 "$name" "$dir" "$link" "$target" "${name} 已改指（原 junction ${what}）" "$target"
      else
        add WARN manual 0 "$name" "$dir" "$link" "$target" "${name} junction 已删除，建新 junction 失败：$(tr '\n' ' ' < "$ERR")" "$(manual_hint "$link" "$target")"
      fi
    else
      add WARN manual 0 "$name" "$dir" "$link" "$target" "${name} 旧 junction 删不掉（${what}）：$(tr '\n' ' ' < "$ERR")" "$(manual_hint "$link" "$target" remove)"
    fi
    return
  fi
  if [ -e "$link" ]; then
    # Not a junction and not a symlink: a real directory (or a file). Never touched.
    actual=$(phys "$link")
    if [ "$actual" = "$target" ]; then
      add PASS ok 0 "$name" "$dir" "$link" "$target" "${name} 是真实目录，就是运行脚本的 checkout 的对应目录，视为已就位" ""
    else
      add WARN real-dir 0 "$name" "$dir" "$link" "$target" "${name} 是真实目录不是软链，未动：${link}（运行脚本的 checkout 是 ${target}）" "另一份 clone？确认后改名或删除，再运行 ${REPO_ROOT}/install.sh"
    fi
    return
  fi
  if [ "$CHECK_MODE" -eq 1 ]; then
    add FAIL missing 0 "$name" "$dir" "$link" "$target" "${name} 缺链（junction）：${link}" "运行 ${REPO_ROOT}/install.sh 建链"
    return
  fi
  if platform_link_dir "$target" "$link" 2>"$ERR"; then
    add PASS created 1 "$name" "$dir" "$link" "$target" "${name} 已建链（junction）" "$target"
  else
    add WARN manual 0 "$name" "$dir" "$link" "$target" "${name} 建链失败（junction）：$(tr '\n' ' ' < "$ERR")" "$(manual_hint "$link" "$target")"
  fi
}

# skill <dir> <name>: the skill in directory <dir> ("." is the root), named
# <name>. Its link is $SKILLS_DIR/<name> and must resolve to $REPO_ROOT/<dir>.
skill() {
  local dir=$1 name=$2 target link old actual
  if [ "$dir" = . ]; then target=$REPO_ROOT; else target=$REPO_ROOT/$dir; fi
  link=$SKILLS_DIR/$name
  if [ "$IS_WINDOWS" -eq 1 ]; then
    windows_skill "$dir" "$name" "$link" "$target"
    return
  fi
  if [ -L "$link" ]; then
    old=$(readlink "$link")
    if [ ! -e "$link" ]; then
      if [ "$CHECK_MODE" -eq 1 ]; then
        add FAIL dangling 0 "$name" "$dir" "$link" "$target" "${name} 悬空链：${old} 不存在" "运行 ${REPO_ROOT}/install.sh 改指"
      else
        relink "$dir" "$name" "$link" "$target" "悬空链 ${old}"
      fi
      return
    fi
    actual=$(phys "$link")
    [ -n "$actual" ] || actual=$old   # a link to a file, which cd cannot enter
    if [ "$actual" = "$target" ]; then
      add PASS ok 0 "$name" "$dir" "$link" "$target" "${name} 软链已指向运行脚本的 checkout" "$target"
    elif [ "$CHECK_MODE" -eq 1 ]; then
      add FAIL wrong 0 "$name" "$dir" "$link" "$target" "${name} 指向别处：${actual}（运行脚本的 checkout 是 ${target}）" "运行 ${REPO_ROOT}/install.sh 改指"
    else
      relink "$dir" "$name" "$link" "$target" "指向 ${actual}"
    fi
    return
  fi
  if [ -e "$link" ]; then
    # Not a symlink: a real directory (or a file). Never touched.
    actual=$(phys "$link")
    if [ "$actual" = "$target" ]; then
      add PASS ok 0 "$name" "$dir" "$link" "$target" "${name} 是真实目录，就是运行脚本的 checkout 的对应目录，视为已就位" ""
    else
      add WARN real-dir 0 "$name" "$dir" "$link" "$target" "${name} 是真实目录不是软链，未动：${link}（运行脚本的 checkout 是 ${target}）" "另一份 clone？确认后改名或删除，再运行 ${REPO_ROOT}/install.sh"
    fi
    return
  fi
  if [ "$CHECK_MODE" -eq 1 ]; then
    add FAIL missing 0 "$name" "$dir" "$link" "$target" "${name} 缺链：${link}" "运行 ${REPO_ROOT}/install.sh 建链"
    return
  fi
  if ln -s "$target" "$link" 2>"$ERR"; then
    add PASS created 1 "$name" "$dir" "$link" "$target" "${name} 已建链" "$target"
  else
    add FAIL error 0 "$name" "$dir" "$link" "$target" "${name} 建链失败：$(tr '\n' ' ' < "$ERR")" ""
  fi
}

# stale_links: dangling links in the skills directory that point into this
# checkout, at a directory it no longer has (the two old switches left some).
# They are not skills any more, so the per-skill pass never sees them. A
# dangling link pointing anywhere else is somebody else's and stays. On Windows
# the dangling entries are junctions: PowerShell says where one points, and it
# is removed with cmd's rmdir (never `rm`, which could reach through it).
stale_links() {
  local entry name target actual jt
  [ -d "$SKILLS_DIR" ] || return 0
  for entry in "$SKILLS_DIR"/* "$SKILLS_DIR"/.[!.]*; do
    name=${entry##*/}
    if printf '%s\n' "$KNOWN" | grep -Fxq -- "$name"; then continue; fi
    if [ -L "$entry" ]; then
      [ -e "$entry" ] && continue
      target=$(readlink "$entry")
      case "$target" in /*) ;; *) target=$SKILLS_DIR/$target ;; esac
      inside_repo "$target" || continue
      if [ "$CHECK_MODE" -eq 1 ]; then
        add FAIL dangling 0 "$name" "" "$entry" "" "${name} 悬空链：仓库里已没有这个技能，${target} 不存在" "运行 ${REPO_ROOT}/install.sh 删除"
      elif rm -f "$entry"; then
        add PASS removed 1 "$name" "" "$entry" "" "${name} 已删除悬空链（原指向 ${target}）" ""
      else
        add FAIL error 0 "$name" "" "$entry" "" "${name} 删除悬空链失败：${entry}" ""
      fi
      continue
    fi
    [ "$IS_WINDOWS" -eq 1 ] || continue
    jt=$(platform_link_target "$entry")
    [ -n "$jt" ] || continue
    target=$jt
    target=${target%/}
    [ -e "$target" ] && continue
    inside_repo "$target" || continue
    if [ "$CHECK_MODE" -eq 1 ]; then
      add FAIL dangling 0 "$name" "" "$entry" "" "${name} 悬空链（junction）：仓库里已没有这个技能，${target} 不存在" "运行 ${REPO_ROOT}/install.sh 删除"
    elif platform_unlink_dir "$entry" 2>"$ERR"; then
      add PASS removed 1 "$name" "" "$entry" "" "${name} 已删除悬空链（junction，原指向 ${target}）" ""
    else
      add FAIL error 0 "$name" "" "$entry" "" "${name} 删除悬空链失败（junction）：${entry}（$(tr '\n' ' ' < "$ERR")）" "$(manual_hint "$entry" "$target" remove)"
    fi
  done
}

# ---- 第二段：本机配置期望项（票 #64） ----

# config_node <op> [item]: the JSON tool of the config segment. settings.json and
# the expectation list come in by environment (the way doctor.sh and
# publish-batch.sh hand values to node), the job by <op>:
#   evaluate  one \x1f-separated row per expectation item, in list order:
#             idx, verdict, id, direction, hook, before, after, missing, want,
#             kept, reason. verdict is ok | unmet | unregistered | unfixable |
#             bad, or parse (one row for the whole file: settings.json is not
#             JSON). An item is judged against the first PreToolUse entry whose
#             command names the hook -- the one doctor.sh judges; without such an
#             entry it is unregistered, which is not drift.
#   fix       tighten item <item>: append its missing tools to that entry's
#             matcher, keep the file's indentation, trailing newline and rwx
#             permission bits, and put the new text in place through a temporary
#             file beside it (rename is atomic on one filesystem). Exit 3 when
#             settings.json is not JSON, 4 when there is nothing to fix, 5 when
#             the write failed.
#   validate  exit 0 when settings.json parses, 1 when it does not.
config_node() {
  SETTINGS_JSON=$SETTINGS_JSON EXPECTATIONS=$EXPECTATIONS ISS_OP=$1 ISS_ITEM=${2:-} node <<'NODE'
const fs = require('fs');
const file = process.env.SETTINGS_JSON;
const sep = '\x1f';
const readText = () => fs.readFileSync(file, 'utf8');
// A blank matcher is every tool, as doctor.sh reads it.
const covers = (matcher, tool) => matcher === '' || matcher.split('|').includes(tool);

// The first PreToolUse entry whose hook command names <script> (doctor.sh's
// hooks_registered, first registration), with its matcher as a string.
function registration(root, script) {
  const entries = root?.hooks?.PreToolUse;
  if (!Array.isArray(entries)) return null;
  for (const entry of entries) {
    const hooks = Array.isArray(entry?.hooks) ? entry.hooks : [];
    for (const hook of hooks) {
      if (String(hook?.command || '').includes(script)) return {entry, matcher: String(entry?.matcher || '')};
    }
  }
  return null;
}

// What the registration lacks of the item's include list, and what it keeps of
// the exclude list.
function judge(check, reg) {
  return {
    missing: (check.include || []).filter(tool => !covers(reg.matcher, tool)),
    kept: (check.exclude || []).filter(tool => covers(reg.matcher, tool)),
  };
}

function evaluate() {
  const list = JSON.parse(process.env.EXPECTATIONS);
  // One row per item, one line each: a field may not hold a line break or the
  // separator (a parse error quotes the input, a matcher may hold anything).
  const clean = value => String(value).replace(/[\r\n\x1f]/g, ' ');
  const emit = row => console.log(row.map(clean).join(sep));
  let root;
  try {
    root = JSON.parse(readText());
  } catch (e) {
    emit(['0', 'parse', '', '', '', '', '', '', '', '', e.message]);
    return;
  }
  list.forEach((item, idx) => {
    // idx, verdict, id, direction, hook, before, after, missing, want, kept, reason
    const row = [String(idx), 'bad', '', '', '', '', '', '', '', '', ''];
    const bad = reason => { row[10] = reason; emit(row); };
    if (!item || typeof item !== 'object' || Array.isArray(item)) return bad('不是对象');
    row[2] = String(item.id ?? '');
    row[3] = String(item.direction ?? '');
    if (item.direction !== 'tighten' && item.direction !== 'loosen') return bad('direction 必须是 tighten 或 loosen');
    const check = item.check;
    if (!check || typeof check !== 'object' || check.type !== 'preToolUseMatcher') return bad('未知的检查方式');
    if (typeof check.hook !== 'string' || !check.hook) return bad('check.hook 必须是 hook 脚本名');
    const include = check.include === undefined ? [] : check.include;
    const exclude = check.exclude === undefined ? [] : check.exclude;
    if (!Array.isArray(include) || !Array.isArray(exclude) || ![...include, ...exclude].every(t => typeof t === 'string' && t)) {
      return bad('check.include / check.exclude 必须是工具名数组');
    }
    row[4] = check.hook;
    const reg = registration(root, check.hook);
    if (!reg) { row[1] = 'unregistered'; emit(row); return; }
    const {missing, kept} = judge(check, reg);
    row[5] = reg.matcher;
    row[8] = (item.direction === 'tighten' ? include : exclude).join('|');
    if (missing.length === 0 && kept.length === 0) {
      row[1] = 'ok';
    } else if (item.direction === 'loosen') {
      row[1] = 'unmet';
    } else if (kept.length > 0 || item.fix !== 'append-matcher-tools') {
      row[1] = 'unfixable';
      row[10] = kept.length > 0 ? '排除工具没有自动修正方法' : '未知的修正方式';
    } else {
      row[1] = 'unmet';
      row[6] = reg.matcher + '|' + missing.join('|');
    }
    row[7] = missing.join('|');
    row[9] = kept.join('|');
    emit(row);
  });
}

function fix() {
  const item = JSON.parse(process.env.EXPECTATIONS)[Number(process.env.ISS_ITEM)];
  let root, orig;
  try {
    orig = readText();
    root = JSON.parse(orig);
  } catch (e) {
    process.stderr.write(String(e.message));
    process.exit(3);
  }
  const reg = registration(root, item.check.hook);
  if (!reg) { process.stderr.write('the hook is no longer registered'); process.exit(4); }
  const {missing} = judge(item.check, reg);
  if (missing.length === 0) { process.stderr.write('the matcher already covers the tools'); process.exit(4); }
  reg.entry.matcher = reg.matcher + '|' + missing.join('|');
  // The indentation of the original: its first indented line, counted in spaces,
  // or a tab when that line starts with one; two spaces when there is none. The
  // trailing newline stays as it was.
  const lead = orig.match(/^[ \t]+(?=\S)/m);
  const indent = !lead ? 2 : lead[0].includes('\t') ? '\t' : lead[0].length;
  const text = JSON.stringify(root, null, indent) + (orig.endsWith('\n') ? '\n' : '');
  JSON.parse(text);                            // what gets written must parse
  const tmp = file + '.install-' + process.pid + '.tmp';
  try {
    fs.writeFileSync(tmp, text);
    // The new file takes the rwx bits of the one it replaces (0600 stays
    // 0600): the backup and the restore keep them (cp -p), so a rewrite must
    // not be the one path that widens the file. A fresh file would get the
    // default mode of the process umask instead.
    fs.chmodSync(tmp, fs.statSync(file).mode & 0o777);
    fs.renameSync(tmp, file);
  } catch (e) {
    try { fs.unlinkSync(tmp); } catch {}
    process.stderr.write(String(e.message));
    process.exit(5);
  }
}

function validate() {
  try {
    JSON.parse(readText());
  } catch {
    process.exit(1);
  }
}

const op = process.env.ISS_OP;
if (op === 'evaluate') evaluate();
else if (op === 'fix') fix();
else if (op === 'validate') validate();
else process.exit(64);
NODE
}

# backup_settings: copy settings.json to <its directory>/backups/install-<time>/
# and echo that directory. Nothing (and a message in $ERR) when the copy could
# not be made and verified byte for byte -- nothing else may happen then.
backup_settings() {
  local base dir
  base=$(dirname -- "$SETTINGS_JSON")
  mkdir -p "$base/backups" 2>"$ERR" || return 1
  dir=$base/backups/install-$(date +%Y%m%d-%H%M%S)
  # A second backup within the same second: the process id tells them apart.
  mkdir "$dir" 2>/dev/null || { dir=$dir-$$; mkdir "$dir" 2>"$ERR" || return 1; }
  if ! cp -p "$SETTINGS_JSON" "$dir/$SETTINGS_BASE" 2>"$ERR"; then
    rmdir "$dir" 2>/dev/null
    return 1
  fi
  if ! cmp -s "$SETTINGS_JSON" "$dir/$SETTINGS_BASE"; then
    rm -f "$dir/$SETTINGS_BASE"
    rmdir "$dir" 2>/dev/null
    echo "the backup differs from ${SETTINGS_JSON}" > "$ERR"
    return 1
  fi
  printf '%s\n' "$dir"
}

# config_fix <idx> <id> <hook> <before> <after> <missing>: tighten one item in
# place. Back settings.json up first, apply, then validate the file as written;
# whatever goes wrong after the backup puts it back, and the row is FAIL.
config_fix() {
  local idx=$1 id=$2 hook=$3 before=$4 after=$5 missing=$6 name backup_dir what
  name=${hook%.*}
  if ! backup_dir=$(backup_settings); then
    add_row config FAIL error 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher \"${before}\" 缺 ${missing}，备份失败，未改：$(tr '\n' ' ' < "$ERR")" ""
    return
  fi
  if config_node fix "$idx" 2>"$ERR"; then
    # Test seam for scripts/test-install.sh: pretend the write produced broken JSON.
    [ "${ISS_INSTALL_FAULT:-}" = corrupt-settings ] && printf '{"broken":\n' > "$SETTINGS_JSON"
    if config_node validate 2>"$ERR"; then
      add_row config PASS tightened 1 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher \"${before}\" 缺 ${missing}，已补为 \"${after}\"" "原文件备份：${backup_dir}/${SETTINGS_BASE}"
      return
    fi
    what='改后的 settings.json 不是合法 JSON'
  else
    what="修改失败：$(tr '\n' ' ' < "$ERR")"
  fi
  if cp -p "$backup_dir/$SETTINGS_BASE" "$SETTINGS_JSON" 2>"$ERR" && cmp -s "$backup_dir/$SETTINGS_BASE" "$SETTINGS_JSON"; then
    add_row config FAIL error 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher \"${before}\" 缺 ${missing}，${what}，已用备份还原（${backup_dir}）" ""
  else
    add_row config FAIL error 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher \"${before}\" 缺 ${missing}，${what}，还原也失败：原文件在 ${backup_dir}/${SETTINGS_BASE}，请手工放回" ""
  fi
}

# config_segment: the expectation list against settings.json, after the skills.
# No settings.json means no hook is registered: nothing to expect. One FAIL row
# when it is not JSON (nothing is touched, in either mode). Items whose hook is
# not registered are neither handled nor reported. In --check an unmet tighten
# item is a FAIL row and nothing is written; otherwise it is fixed one at a
# time. An unexecuted loosening is a WARN row (drift the script will not fix).
config_segment() {
  local idx verdict id direction hook before after missing want kept reason name
  [ -f "$SETTINGS_JSON" ] || return 0
  if ! config_node evaluate > "$EVAL" 2>"$ERR"; then
    add_row config FAIL error 0 "" "" "$SETTINGS_JSON" "" "期望项检查失败：$(tr '\n' ' ' < "$ERR")" "检查 ${EXPECTATIONS_SOURCE}"
    return
  fi
  while IFS=$'\x1f' read -r idx verdict id direction hook before after missing want kept reason; do
    [ -n "$idx" ] || continue
    name=${hook%.*}
    case "$verdict" in
      parse)
        add_row config FAIL error 0 "" "" "$SETTINGS_JSON" "" "settings.json 不是合法 JSON，未改：${SETTINGS_JSON}（${reason}）" "修好后重新运行 ${REPO_ROOT}/install.sh" ;;
      unregistered) ;;   # 阶段 3 是可选采纳的：hook 没注册不算漂移，不处理也不报告
      bad)
        add_row config FAIL error 0 "$id" "" "$SETTINGS_JSON" "" "期望项 ${id:-?} 无法识别：${reason}" "检查 ${EXPECTATIONS_SOURCE}" ;;
      ok)
        if [ "$direction" = loosen ]; then
          add_row config PASS ok 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher 已不含 ${want}（放宽项已满足）" ""
        else
          add_row config PASS ok 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher 已覆盖 ${want}" ""
        fi ;;
      unmet)
        if [ "$direction" = loosen ]; then
          add_row config WARN loosen 0 "$id" "" "$SETTINGS_JSON" "" "放宽项未执行：${name} hook 的 PreToolUse matcher 含 ${kept}（仓库期望不含）" "安装脚本不改放宽项；需要的话手工改"
        elif [ "$CHECK_MODE" -eq 1 ]; then
          add_row config FAIL unmet 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher \"${before}\" 缺 ${missing}（期望覆盖 ${want}）" "运行 ${REPO_ROOT}/install.sh 补上（原文件先备份）"
        else
          config_fix "$idx" "$id" "$hook" "$before" "$after" "$missing"
        fi ;;
      unfixable)
        add_row config FAIL unmet 0 "$id" "" "$SETTINGS_JSON" "" "${name} hook 的 PreToolUse matcher \"${before}\" 缺 ${missing}，但没有自动修正方法（${reason}）" "手工把 ${missing} 加进 matcher" ;;
    esac
  done < "$EVAL"
}

if [ "$JSON_MODE" -eq 0 ]; then
  MODE_TEXT=安装
  [ "$CHECK_MODE" -eq 0 ] || MODE_TEXT='只检查（--check）'
  printf '运行脚本的 checkout：%s\n' "$REPO_ROOT"
  printf '技能目录：%s\n' "$SKILLS_DIR"
  printf '配置文件：%s\n' "$SETTINGS_JSON"
  printf '模式：%s\n' "$MODE_TEXT"
fi

if [ "$CHECK_MODE" -eq 0 ]; then
  mkdir -p "$SKILLS_DIR" || { echo "cannot create the skills directory: ${SKILLS_DIR}" >&2; exit 2; }
fi

# The skills: every git-tracked SKILL.md, root first, in git's order. A file
# merely named like one (upstream/implement-spec.SKILL.md) is not a skill.
# core.quotePath=false: git would otherwise print a non-ASCII path escaped and
# quoted, which the pattern below could not match.
KNOWN=
# The same native spelling as the checkout question above: a git that MSYS does
# not convert arguments for must not read `/c/...` literally here either (票
# #292). The listed paths are repo-relative, so the spelling of -C changes
# nothing about them.
SKILL_FILES=$(git -c core.quotePath=false -C "$(platform_native_path "$REPO_ROOT")" ls-files 2>/dev/null | grep -E '(^|/)SKILL\.md$') || true
[ -n "$SKILL_FILES" ] || { echo "no SKILL.md is tracked in ${REPO_ROOT}" >&2; exit 2; }
while IFS= read -r file; do
  [ -n "$file" ] || continue
  if [ "$file" = SKILL.md ]; then dir=.; else dir=${file%/SKILL.md}; fi
  name=$(skill_name "$REPO_ROOT/$file")
  if [ -z "$name" ]; then
    add FAIL error 0 "" "$dir" "" "" "${file} 没有 frontmatter 的 name，跳过" "在 frontmatter 里补一行 name: <技能名>"
    continue
  fi
  if printf '%s\n' "$KNOWN" | grep -Fxq -- "$name"; then
    add FAIL error 0 "$name" "$dir" "" "" "${file} 与另一个技能重名（${name}），跳过" "frontmatter 的 name 必须唯一"
    continue
  fi
  KNOWN=$KNOWN$name$'\n'
  skill "$dir" "$name"
done <<< "$SKILL_FILES"

stale_links

# 第二段：本机配置期望项。各平台一样，只在 settings.json 存在时做事。
config_segment

# ---- 第三段：启动器（规格 #104 票 #109） ----

# The checkout's launchers: launchers/claude-launcher.sh (the template) plus one
# data file per profile (launchers/<profile>.env, and for a profile that injects
# a settings JSON and a system prompt). install.sh renders the template into
# <bin>/claude-<profile> and copies the data under
# <data>/<profile>; the launcher reads it from there at run time. The
# repository's files carry no machine path: the only one filled in is the
# settings' hook directory, which the repository file carries as
# @ISS_HOOKS_DIR@ and the installed copy names as this checkout's hooks/.

# render_launcher <template> <profile> <data dir>: the launcher for <profile>,
# with @ISS_PROFILE@ and @ISS_DATA_DIR@ filled in. Deterministic, so a reinstall
# compares byte for byte and writes nothing.
render_launcher() {
  ISS_TEMPLATE=$1 ISS_PROFILE_NAME=$2 ISS_LAUNCHER_DATA=$3 node -e '
    const fs = require("fs");
    process.stdout.write(fs.readFileSync(process.env.ISS_TEMPLATE, "utf8")
      .split("@ISS_PROFILE@").join(process.env.ISS_PROFILE_NAME)
      .split("@ISS_DATA_DIR@").join(process.env.ISS_LAUNCHER_DATA));
  '
}

# render_settings <source> <hooks dir>: the settings JSON with @ISS_HOOKS_DIR@
# replaced by this checkout's hooks directory.
render_settings() {
  ISS_TEMPLATE=$1 ISS_HOOKS_DIR=$2 node -e '
    const fs = require("fs");
    process.stdout.write(fs.readFileSync(process.env.ISS_TEMPLATE, "utf8")
      .split("@ISS_HOOKS_DIR@").join(process.env.ISS_HOOKS_DIR));
  '
}

# native_bash_path: the bash this install runs, as cmd.exe spells it -- the
# absolute path resolved now and converted with platform_win_path, so a .cmd shim
# does not assume `bash` is on the user's PATH. keeper_task_command calls it for
# the scheduled task.
native_bash_path() {
  local bash_bin
  bash_bin=$(command -v bash 2>/dev/null) || bash_bin=/bin/bash
  platform_win_path "$bash_bin"
}

# launcher_cmd_text <profile>: the Windows shim beside the bash launcher. Git
# Bash runs the bash file; cmd.exe and PowerShell run this one (ADR 0005). It
# calls the bash path resolved at install time, not whatever `bash` means on the
# user's PATH.
launcher_cmd_text() {
  printf '@echo off\r\nrem installed by implement-spec-split: claude-%s\r\nset "MSYS_NO_PATHCONV=1"\r\nset "MSYS2_ARG_CONV_EXCL=*"\r\n"%s" "%%~dp0claude-%s" %%*\r\n' "$1" "$(native_bash_path)" "$1"
}

# openclaude_text / openclaude_cmd_text: the shim Orca's OpenClaude slot opens.
openclaude_text() {
  cat <<'EOF'
#!/usr/bin/env bash
# installed by implement-spec-split: openclaude -> claude-flash
# Orca's OpenClaude slot opens a flash main session (规格 #104 票 #109).
exec claude-flash "$@"
EOF
}

openclaude_cmd_text() {
  printf '@echo off\r\nrem installed by implement-spec-split: openclaude -> claude-flash\r\nset "MSYS_NO_PATHCONV=1"\r\nset "MSYS2_ARG_CONV_EXCL=*"\r\n"%s" "%%~dp0claude-flash" %%*\r\n' "$(native_bash_path)"
}

# put_file <path> <mode> <source file>: leave the file alone when it is already
# byte for byte the source; otherwise replace it through a temporary file beside
# it and give it <mode>. 0 = written, 1 = already identical, 2 = failed (the
# reason in $ERR).
put_file() {
  local path=$1 mode=$2 source=$3 tmp
  if [ -f "$path" ] && cmp -s "$source" "$path"; then
    chmod "$mode" "$path" 2>/dev/null || true
    return 1
  fi
  tmp=$path.iss-install-$$
  if cp "$source" "$tmp" 2>"$ERR" && chmod "$mode" "$tmp" 2>"$ERR" && mv -f "$tmp" "$path" 2>"$ERR"; then
    return 0
  fi
  rm -f "$tmp"
  return 2
}

# same_dir <a> <b>: whether two existing paths name the same directory,
# compared physically (a symlinked spelling counts).
same_dir() {
  local a b
  a=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  b=$(cd "$2" 2>/dev/null && pwd -P) || return 1
  [ "$a" = "$b" ]
}

# dir_on_path <dir>: whether <dir> is on PATH, compared physically (a trailing
# slash or a different but equivalent spelling still counts).
dir_on_path() {
  local want dirs dir phys
  local -a entries
  want=$(cd "$1" 2>/dev/null && pwd -P) || want=$1
  IFS=: read -r -a entries <<< "${PATH:-}"
  [ ${#entries[@]} -gt 0 ] || return 1
  for dir in "${entries[@]}"; do
    [ -n "$dir" ] || continue
    phys=$(cd "$dir" 2>/dev/null && pwd -P) || phys=$dir
    [ "$phys" = "$want" ] && return 0
  done
  return 1
}

# launcher_profile <profile>: one row for the profile's launcher and data. A
# foreign file at the launcher's name is never overwritten (WARN, the way a real
# openclaude is left alone); ours is kept in step with the checkout. In --check
# a missing or stale file is a FAIL and nothing is written.
launcher_profile() {
  local p=$1 name=claude-$p
  local launcher=$LAUNCHER_BIN_DIR/$name
  local profile_data=$LAUNCHER_DATA_DIR/$p
  local rendered=$TMP_ROOT/launcher-$p
  local cmd_source=$TMP_ROOT/launcher-$p.cmd
  local settings_source=$TMP_ROOT/settings-$p.json
  local inject=0
  local -a sources targets modes
  local i missing=0 stale=0 rc had_launcher=0 status=ok

  if ! render_launcher "$LAUNCHER_TEMPLATE" "$p" "$LAUNCHER_DATA_DIR" > "$rendered" 2>"$ERR"; then
    add_row launchers FAIL error 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "" "$name 的启动器模板渲染失败：$(tr '\n' ' ' < "$ERR")" "检查 ${LAUNCHER_TEMPLATE}"
    return
  fi
  if [ -e "$launcher" ] || [ -L "$launcher" ]; then
    had_launcher=1
    if ! cmp -s "$rendered" "$launcher" && ! grep -Fq 'installed by implement-spec-split' "$launcher" 2>/dev/null; then
      add_row launchers WARN conflict 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "" "$name 已存在但不是本仓库装的，未动：${launcher}" "改名或删除它，或设 ISS_BIN_DIR 指到别的目录，再运行 ${REPO_ROOT}/install.sh"
      return
    fi
  fi
  sources+=("$rendered"); targets+=("$launcher"); modes+=("755")
  if [ "$IS_WINDOWS" -eq 1 ]; then
    launcher_cmd_text "$p" > "$cmd_source"
    sources+=("$cmd_source"); targets+=("$LAUNCHER_BIN_DIR/$name.cmd"); modes+=("644")
  fi
  sources+=("$LAUNCHER_SRC/$p.env"); targets+=("$LAUNCHER_DATA_DIR/$p.env"); modes+=("644")
  inject=$( . "$LAUNCHER_SRC/$p.env" 2>/dev/null; printf '%s' "${inject:-0}" )
  if [ "$inject" = 1 ]; then
    render_settings "$LAUNCHER_SRC/settings-$p.json" "$REPO_ROOT/hooks" > "$settings_source" 2>"$ERR" \
      || { add_row launchers FAIL error 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "" "$name 的 settings 渲染失败：$(tr '\n' ' ' < "$ERR")" "检查 ${LAUNCHER_SRC}/settings-$p.json"; return; }
    sources+=("$settings_source"); targets+=("$profile_data/settings.json"); modes+=("644")
    sources+=("$LAUNCHER_SRC/system-prompt-$p.md"); targets+=("$profile_data/system-prompt.md"); modes+=("644")
  fi
  i=0
  while [ "$i" -lt ${#targets[@]} ]; do
    if [ ! -e "${targets[$i]}" ]; then
      missing=1
    elif ! cmp -s "${sources[$i]}" "${targets[$i]}"; then
      stale=1
    fi
    i=$((i + 1))
  done
  if [ "$CHECK_MODE" -eq 1 ]; then
    if [ "$missing" -eq 1 ]; then
      add_row launchers FAIL missing 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "$name 未安装：缺启动器或数据（--check 只报告）" "运行 ${REPO_ROOT}/install.sh 安装"
    elif [ "$stale" -eq 1 ]; then
      add_row launchers FAIL stale 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "$name 与仓库不一致（--check 不写）：${launcher}" "运行 ${REPO_ROOT}/install.sh 更新"
    else
      add_row launchers PASS ok 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "$name 已就位" ""
    fi
    return
  fi
  if [ "$missing" -eq 0 ] && [ "$stale" -eq 0 ]; then
    add_row launchers PASS ok 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "$name 已就位" ""
    return
  fi
  if ! mkdir -p "$LAUNCHER_BIN_DIR" "$profile_data" 2>"$ERR"; then
    add_row launchers FAIL error 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "$name 安装失败，建目录失败：$(tr '\n' ' ' < "$ERR")" ""
    return
  fi
  i=0
  while [ "$i" -lt ${#targets[@]} ]; do
    put_file "${targets[$i]}" "${modes[$i]}" "${sources[$i]}"
    rc=$?
    if [ "$rc" -eq 2 ]; then
      add_row launchers FAIL error 0 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "$name 安装失败：$(tr '\n' ' ' < "$ERR")" ""
      return
    fi
    i=$((i + 1))
  done
  if [ "$had_launcher" -eq 1 ]; then status=updated; else status=created; fi
  add_row launchers PASS "$status" 1 "$name" "$LAUNCHER_BIN_DIR" "$launcher" "$profile_data" "${name} 已安装（启动器与数据，${LAUNCHER_BIN_DIR}）" ""
}

# launcher_path_row: whether the directory the launchers are installed into is
# on PATH. The ticket asks for a WARN with the way to add it.
launcher_path_row() {
  if dir_on_path "$LAUNCHER_BIN_DIR"; then
    add_row launchers PASS ok 0 launcher-path "$LAUNCHER_BIN_DIR" "" "" "启动器目录 ${LAUNCHER_BIN_DIR} 在 PATH 上" ""
  else
    add_row launchers WARN path 0 launcher-path "$LAUNCHER_BIN_DIR" "" "" "启动器目录 ${LAUNCHER_BIN_DIR} 不在 PATH 上：装上的启动器直接敲名字找不到" "把 export PATH=\"${LAUNCHER_BIN_DIR}:\$PATH\" 加进 shell 的启动文件（Windows：把该目录加进用户 PATH 后重开终端），再运行 ${REPO_ROOT}/install.sh"
  fi
}

# launcher_openclaude_row: the three situations of the openclaude name. Ours (the
# marker line in the shim) counts as in place wherever PATH resolves it; a real
# openclaude is never touched: WARN and the Orca command override. Without one
# anywhere the shim is installed beside the launchers, pointing at claude-flash.
launcher_openclaude_row() {
  local shim=$LAUNCHER_BIN_DIR/openclaude cmd=$LAUNCHER_BIN_DIR/openclaude.cmd found rc
  found=$(command -v openclaude 2>/dev/null) || found=
  if [ -n "$found" ]; then
    if grep -Fq 'installed by implement-spec-split' "$found" 2>/dev/null && grep -Fq 'claude-flash' "$found" 2>/dev/null; then
      # Ours: in place wherever PATH resolves it. On Windows the bash shim also
      # needs the .cmd beside it for cmd.exe and PowerShell; when it lives in the
      # install directory, that half is part of the install.
      if [ "$IS_WINDOWS" -eq 1 ] && same_dir "$(dirname "$found")" "$LAUNCHER_BIN_DIR" && [ ! -e "$cmd" ]; then
        if [ "$CHECK_MODE" -eq 1 ]; then
          add_row launchers FAIL missing 0 openclaude "$LAUNCHER_BIN_DIR" "$found" "" "openclaude 的 .cmd 垫片未安装（--check 只报告）" "运行 ${REPO_ROOT}/install.sh 安装"
        else
          openclaude_cmd_text > "$TMP_ROOT/openclaude.cmd"
          put_file "$cmd" 644 "$TMP_ROOT/openclaude.cmd"; rc=$?
          if [ "$rc" -eq 2 ]; then
            add_row launchers FAIL error 0 openclaude "$LAUNCHER_BIN_DIR" "$found" "" "openclaude 的 .cmd 垫片安装失败：$(tr '\n' ' ' < "$ERR")" ""
          else
            add_row launchers PASS created 1 openclaude "$LAUNCHER_BIN_DIR" "$found" "" "openclaude 的 .cmd 垫片已安装：${cmd}" ""
          fi
        fi
        return
      fi
      add_row launchers PASS ok 0 openclaude "$LAUNCHER_BIN_DIR" "$found" "" "openclaude 已接到 claude-flash：${found}" ""
    else
      add_row launchers WARN conflict 0 openclaude "$LAUNCHER_BIN_DIR" "$found" "" "openclaude 已存在但不是本仓库装的，未动：${found}" "Orca 设置 → Agents → OpenClaude 的命令覆盖填 ${LAUNCHER_BIN_DIR}/claude-flash；或删掉它后重跑 ${REPO_ROOT}/install.sh"
    fi
    return
  fi
  if [ -e "$shim" ] || [ -L "$shim" ]; then
    if grep -Fq 'installed by implement-spec-split' "$shim" 2>/dev/null; then
      add_row launchers PASS ok 0 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude 垫片已就位（目录不在 PATH 上，见上一条）：${shim}" ""
    else
      add_row launchers WARN conflict 0 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude 已存在但不是本仓库装的，未动：${shim}" "Orca 设置 → Agents → OpenClaude 的命令覆盖填 ${LAUNCHER_BIN_DIR}/claude-flash；或删掉它后重跑 ${REPO_ROOT}/install.sh"
    fi
    return
  fi
  if [ "$CHECK_MODE" -eq 1 ]; then
    add_row launchers FAIL missing 0 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude 垫片未安装（--check 只报告）" "运行 ${REPO_ROOT}/install.sh 安装"
    return
  fi
  if ! mkdir -p "$LAUNCHER_BIN_DIR" 2>"$ERR"; then
    add_row launchers FAIL error 0 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude 垫片安装失败，建目录失败：$(tr '\n' ' ' < "$ERR")" ""
    return
  fi
  openclaude_text > "$TMP_ROOT/openclaude"
  put_file "$shim" 755 "$TMP_ROOT/openclaude"; rc=$?
  if [ "$rc" -eq 2 ]; then
    add_row launchers FAIL error 0 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude 垫片安装失败：$(tr '\n' ' ' < "$ERR")" ""
    return
  fi
  if [ "$IS_WINDOWS" -eq 1 ]; then
    openclaude_cmd_text > "$TMP_ROOT/openclaude.cmd"
    put_file "$cmd" 644 "$TMP_ROOT/openclaude.cmd"; rc=$?
    if [ "$rc" -eq 2 ]; then
      add_row launchers FAIL error 0 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude .cmd 垫片安装失败：$(tr '\n' ' ' < "$ERR")" ""
      return
    fi
  fi
  add_row launchers PASS created 1 openclaude "$LAUNCHER_BIN_DIR" "$shim" "" "openclaude 垫片已安装，指向 claude-flash：${shim}" ""
}

# launcher_segment: the launchers, the PATH notice and the openclaude shim,
# after the skills and the configuration. A checkout without launchers/ (such as
# the fixtures of scripts/test-install.sh, which copy install.sh alone) has
# nothing to install here and gets no rows.
launcher_segment() {
  LAUNCHER_SRC=$REPO_ROOT/launchers
  LAUNCHER_TEMPLATE=$LAUNCHER_SRC/claude-launcher.sh
  [ -f "$LAUNCHER_TEMPLATE" ] || return 0
  if [ -z "${ISS_BIN_DIR:-}" ] && [ -z "${HOME:-}" ]; then
    add_row launchers FAIL error 0 launcher-home "" "" "" "HOME 未设，无法确定启动器目录；设 ISS_BIN_DIR" ""
    return
  fi
  LAUNCHER_BIN_DIR=${ISS_BIN_DIR:-$HOME/.local/bin}
  LAUNCHER_DATA_DIR=${ISS_LAUNCHER_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/implement-spec-split/launchers}
  local p
  for p in glm flash deepseek; do
    [ -f "$LAUNCHER_SRC/$p.env" ] || continue
    launcher_profile "$p"
  done
  launcher_path_row
  launcher_openclaude_row
}

# 第三段：启动器。数据随仓库提供；这段只在 checkout 带 launchers/ 时做事。
launcher_segment

# ---- 第四段：keeper（规格 #104 票 #111，选装） ----

# The keeper's schedule is the repository's, and opt-in: without --keeper this
# segment does nothing (no row, no file, no launchctl/schtasks), so the install
# is exactly the one it was before the ticket. With --keeper it leaves a per-user
# schedule that runs this checkout's scripts/keeper.sh --once every 10 minutes --
# a launchd plist on macOS, a schtasks task on Windows -- and --keeper
# --uninstall removes it. Both sides are idempotent: an identical plist/task is
# left alone and the scheduler is not called at all.
KEEPER_LABEL=io.github.implement-spec-split.keeper

# xml_escape <text>: <text> safe inside an XML text node.
xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

# keeper_plist <script> [PATH]: the launchd plist of the keeper, one job per
# user. The rhythm is 600 seconds -- the one the author's private service ran --
# and RunAtLoad picks up a missed round after a login. PATH is the installer's,
# because launchd hands a job only /usr/bin:/bin:/usr/sbin:/sbin otherwise and
# keeper needs node, git and gh; an empty PATH leaves the key out.
keeper_plist() {
  local script=$1 path=${2:-}
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${KEEPER_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$(xml_escape "$script")</string>
    <string>--once</string>
  </array>
  <key>StartInterval</key>
  <integer>600</integer>
  <key>RunAtLoad</key>
  <true/>
EOF
  if [ -n "$path" ]; then
    cat <<EOF
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$(xml_escape "$path")</string>
  </dict>
EOF
  fi
  cat <<EOF
</dict>
</plist>
EOF
}

# keeper_task_command <script>: the command line schtasks stores for the task --
# Git Bash's bash and this checkout's keeper script, both as native Windows
# paths, then --once.
keeper_task_command() {
  printf '"%s" "%s" --once' "$(native_bash_path)" "$(platform_win_path "$1")"
}

# run_schtasks <args...>: schtasks with every argument taken literally. Git Bash
# rewrites an argument that starts with / (it reads it as a path), which would
# turn /Create into C:/Program Files/Git/Create; the conversion is switched off
# for the call instead of every switch written //Create. Which spelling reaches
# a real schtasks is what the real-machine smoke test settles.
run_schtasks() {
  MSYS2_ARG_CONV_EXCL='*' schtasks "$@"
}

# keeper_task_state <script>: absent | ok | other, read back through
# `schtasks /Query /TN <name> /XML`. The XML splits a command line into
# elements, so the test is the keeper path and --once rather than one exact
# line; a task this checkout did not write counts as other (stale).
keeper_task_state() {
  local out
  out=$(run_schtasks /Query /TN "$KEEPER_LABEL" /XML 2>/dev/null) || { printf 'absent'; return 0; }
  if printf '%s' "$out" | grep -Fq -- "$(platform_win_path "$1")" &&
     printf '%s' "$out" | grep -Fq -- '--once'; then
    printf 'ok'
  else
    printf 'other'
  fi
}

# keeper_macos <script> <expected> <plist>
keeper_macos() {
  local script=$1 expected=$2 plist=$3 dir text state
  # The row's target is $expected: in --check that is the main checkout's
  # keeper.sh when there is one, not this checkout-local path, so the reported
  # path matches the comparison baseline; without --check $expected is $script.
  # Every write uses this checkout's $script, so the plist never points into
  # another clone (规格 #197 审查二轮 Standards 8、审查三轮 Standards 1、拍板修复
  # Standards 3).
  dir=$(dirname -- "$plist")
  text=$TMP_ROOT/keeper.plist
  keeper_plist "$expected" "${PATH:-}" > "$text"
  if [ "$KEEPER_UNINSTALL" -eq 1 ]; then
    if [ ! -f "$plist" ]; then
      add_row keeper PASS ok 0 keeper "$dir" "$plist" "$expected" "keeper 未安装（已是未安装状态）：${plist}" ""
      return
    fi
    if [ "$CHECK_MODE" -eq 1 ]; then
      add_row keeper FAIL installed 0 keeper "$dir" "$plist" "$expected" "keeper 已安装（--check 只报告，不卸载）：${plist}" "运行 ${KEEPER_RERUN_UNINSTALL} 卸载"
      return
    fi
    if command -v launchctl >/dev/null 2>&1; then
      launchctl bootout "gui/$(id -u)/$KEEPER_LABEL" 2>"$ERR" || true
    fi
    if rm -f "$plist" 2>"$ERR"; then
      add_row keeper PASS removed 1 keeper "$dir" "$plist" "$expected" "keeper 已卸载：${plist}" ""
    else
      add_row keeper FAIL error 0 keeper "$dir" "$plist" "$expected" "keeper 卸载失败：$(tr '\n' ' ' < "$ERR")" ""
    fi
    return
  fi
  if [ -f "$plist" ] && cmp -s "$text" "$plist"; then
    add_row keeper PASS ok 0 keeper "$dir" "$plist" "$expected" "keeper 已就位：${plist}" ""
    return
  fi
  if [ -f "$plist" ]; then state=other; else state=absent; fi
  if [ "$CHECK_MODE" -eq 1 ]; then
    if [ "$state" = absent ]; then
      add_row keeper FAIL missing 0 keeper "$dir" "$plist" "$expected" "keeper 未安装：缺 ${plist}" "运行 ${KEEPER_RERUN_INSTALL} 安装"
    else
      add_row keeper FAIL stale 0 keeper "$dir" "$plist" "$expected" "keeper 与仓库不一致（--check 不写）：${plist}" "运行 ${KEEPER_RERUN_INSTALL} 更新"
    fi
    return
  fi
  if ! command -v launchctl >/dev/null 2>&1; then
    add_row keeper FAIL error 0 keeper "$dir" "$plist" "$expected" "找不到 launchctl，装不了 keeper（${plist}）" ""
    return
  fi
  if ! mkdir -p "$dir" 2>"$ERR" || ! cp "$text" "$plist.iss-install-$$" 2>"$ERR" || ! mv -f "$plist.iss-install-$$" "$plist" 2>"$ERR"; then
    rm -f "$plist.iss-install-$$"
    add_row keeper FAIL error 0 keeper "$dir" "$plist" "$expected" "keeper 安装失败，写不了 ${plist}：$(tr '\n' ' ' < "$ERR")" ""
    return
  fi
  launchctl bootout "gui/$(id -u)/$KEEPER_LABEL" >/dev/null 2>&1 || true
  if launchctl bootstrap "gui/$(id -u)" "$plist" 2>"$ERR"; then
    if [ "$state" = absent ]; then
      add_row keeper PASS created 1 keeper "$dir" "$plist" "$expected" "keeper 已安装：每 10 分钟运行 ${script} --once（${plist}）" "$plist"
    else
      add_row keeper PASS updated 1 keeper "$dir" "$plist" "$expected" "keeper 已更新指向本 checkout：${plist}" "$plist"
    fi
  else
    add_row keeper FAIL error 1 keeper "$dir" "$plist" "$expected" "keeper 的 plist 已写，但 launchctl bootstrap 失败：$(tr '\n' ' ' < "$ERR")" "手工运行 launchctl bootstrap gui/$(id -u) \"$plist\""
  fi
}

# keeper_windows <script> <expected>
keeper_windows() {
  local script=$1 expected=$2 task=schtasks:$KEEPER_LABEL tr state
  # See keeper_macos: $expected is the row's target -- the main checkout's
  # keeper.sh under --check, this checkout's script otherwise (规格 #197 审查二轮
  # Standards 8、拍板修复 Standards 3).
  #
  # The task is created from this checkout's $script; the status probe compares
  # what a run would install -- the main checkout's script only under --check,
  # so a non-check run never sees its own task as "other" and re-creates it each
  # time (规格 #197 审查三轮 Standards 1).
  tr=$(keeper_task_command "$script")
  state=$(keeper_task_state "$expected")
  if [ "$KEEPER_UNINSTALL" -eq 1 ]; then
    if [ "$state" = absent ]; then
      add_row keeper PASS ok 0 keeper "" "$task" "$expected" "keeper 未安装（已是未安装状态）：计划任务 ${KEEPER_LABEL}" ""
      return
    fi
    if [ "$CHECK_MODE" -eq 1 ]; then
      add_row keeper FAIL installed 0 keeper "" "$task" "$expected" "keeper 已安装（--check 只报告，不卸载）：计划任务 ${KEEPER_LABEL}" "运行 ${KEEPER_RERUN_UNINSTALL} 卸载"
      return
    fi
    if run_schtasks /Delete /TN "$KEEPER_LABEL" /F >/dev/null 2>"$ERR"; then
      add_row keeper PASS removed 1 keeper "" "$task" "$expected" "keeper 已卸载：计划任务 ${KEEPER_LABEL}" ""
    else
      add_row keeper FAIL error 0 keeper "" "$task" "$expected" "keeper 卸载失败：$(tr '\n' ' ' < "$ERR")" ""
    fi
    return
  fi
  if [ "$state" = ok ]; then
    add_row keeper PASS ok 0 keeper "" "$task" "$expected" "keeper 已就位：计划任务 ${KEEPER_LABEL}" ""
    return
  fi
  if [ "$CHECK_MODE" -eq 1 ]; then
    if [ "$state" = absent ]; then
      add_row keeper FAIL missing 0 keeper "" "$task" "$expected" "keeper 未安装：没有计划任务 ${KEEPER_LABEL}" "运行 ${KEEPER_RERUN_INSTALL} 安装"
    else
      add_row keeper FAIL stale 0 keeper "" "$task" "$expected" "keeper 的计划任务与仓库不一致（--check 不写）：${KEEPER_LABEL}" "运行 ${KEEPER_RERUN_INSTALL} 更新"
    fi
    return
  fi
  if ! command -v schtasks >/dev/null 2>&1; then
    add_row keeper FAIL error 0 keeper "" "$task" "$expected" "找不到 schtasks，装不了 keeper" ""
    return
  fi
  if run_schtasks /Create /SC MINUTE /MO 10 /TN "$KEEPER_LABEL" /TR "$tr" /F >/dev/null 2>"$ERR"; then
    if [ "$state" = absent ]; then
      add_row keeper PASS created 1 keeper "" "$task" "$expected" "keeper 已安装：计划任务每 10 分钟运行 ${script} --once（${KEEPER_LABEL}）" "$task"
    else
      add_row keeper PASS updated 1 keeper "" "$task" "$expected" "keeper 已更新指向本 checkout：计划任务 ${KEEPER_LABEL}" "$task"
    fi
  else
    add_row keeper FAIL error 0 keeper "" "$task" "$expected" "keeper 的计划任务建不出来：$(tr '\n' ' ' < "$ERR")" ""
  fi
}

# keeper_segment: the opt-in scheduled keeper, after the launchers.
keeper_segment() {
  local script=$REPO_ROOT/scripts/keeper.sh expected
  # Under --check the comparison uses the main checkout's script when there is
  # one (规格 #197 审查取舍项 5): a keeper installed from the main checkout is in
  # place even when this --check runs from a linked worktree, so a worktree's
  # --check does not report a false stale. When the main checkout cannot be told
  # (or has no keeper script), this checkout is the reference, as before. The
  # expected path is passed in, never a global, and is used only for a --check's
  # comparison and target; both writes and the non-check status probe use this
  # checkout's $script (规格 #197 审查三轮 Standards 1).
  expected=$script
  if [ "$CHECK_MODE" -eq 1 ] && [ -n "$KEEPER_MAIN" ] && [ -f "$KEEPER_MAIN/scripts/keeper.sh" ]; then
    expected=$KEEPER_MAIN/scripts/keeper.sh
  fi
  [ "$KEEPER_MODE" -eq 1 ] || return 0
  if [ -z "${HOME:-}" ]; then
    if [ "$KEEPER_UNINSTALL" -eq 1 ]; then
      add_row keeper FAIL error 0 keeper "" "" "$script" "HOME 未设，不知道 keeper 的 plist 该放哪；设 HOME 再运行 ${KEEPER_RERUN_UNINSTALL}" ""
    else
      add_row keeper FAIL error 0 keeper "" "" "$script" "HOME 未设，不知道 keeper 的 plist 该放哪；设 HOME 再运行 ${KEEPER_RERUN_INSTALL}" ""
    fi
    return
  fi
  if [ ! -f "$script" ]; then
    add_row keeper FAIL error 0 keeper "" "" "$script" "本 checkout 没有 scripts/keeper.sh：${script}" ""
    return
  fi
  case "$(platform_name)" in
    macos) keeper_macos "$script" "$expected" "$HOME/Library/LaunchAgents/$KEEPER_LABEL.plist" ;;
    windows) keeper_windows "$script" "$expected" ;;
    *) add_row keeper WARN unsupported 0 keeper "" "" "$script" "keeper 只在 macOS 和 Windows 上有安装方式（本机是 $(uname -s 2>/dev/null)）" "无人值守落地需要 keeper 时，在 macOS 或 Windows 上运行 ${KEEPER_RERUN_INSTALL}" ;;
  esac
}

keeper_segment

if [ "$JSON_MODE" -eq 1 ]; then
  ROWS=$ROWS CHECK_MODE=$CHECK_MODE IS_WINDOWS=$IS_WINDOWS REPO_ROOT=$REPO_ROOT SKILLS_DIR=$SKILLS_DIR SETTINGS_JSON=$SETTINGS_JSON node <<'NODE'
const fs = require('fs');
const rows = fs.readFileSync(process.env.ROWS, 'utf8').split('\n').filter(Boolean).map(line => {
  const [group, level, status, changed, name, dir, link, target, message, hint] = line.split('\x1f');
  return {group, level, status, changed: changed === '1', name, dir, link, target, message, hint};
});
const summary = {pass: 0, warn: 0, fail: 0, info: 0, changed: 0, drift: 0};
for (const row of rows) {
  summary[row.level.toLowerCase()] += 1;
  if (row.changed) summary.changed += 1;
  if (row.level !== 'PASS') summary.drift += 1;
}
process.stdout.write(JSON.stringify({
  mode: process.env.CHECK_MODE === '1' ? 'check' : 'install',
  windows: process.env.IS_WINDOWS === '1',
  // mainCheckout is a historical key name: it reports the checkout the script
  // runs from. The name, order and value stay for compatibility.
  mainCheckout: process.env.REPO_ROOT,
  skillsDir: process.env.SKILLS_DIR,
  claudeSettings: process.env.SETTINGS_JSON,
  checks: rows,
  unexecutedLoosenings: rows.filter(row => row.status === 'loosen'),
  summary,
}) + '\n');
NODE
else
  printf 'PASS %s / WARN %s / FAIL %s / 改动 %s 处\n' "$N_PASS" "$N_WARN" "$N_FAIL" "$N_CHANGED"
  if [ "$N_LOOSEN" -gt 0 ]; then
    printf '\n未执行的放宽项（本脚本只报告，不改；需要的话手工做）：\n'
    sed 's/^/- /' "$LOOSEN"
  fi
fi

if [ $((N_WARN + N_FAIL)) -gt 0 ]; then exit 1; fi
exit 0
