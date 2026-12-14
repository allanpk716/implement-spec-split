#!/usr/bin/env bash
# Checks that the skill's prose says what spec #26 decided about dispatching the
# implementing roles (ticket #45), and no longer names what it retired. The
# other test-*.sh scripts check scripts; this one checks SKILL.md, the Ticket
# Brief template, the hooks README and (ticket #48) the user documents, so that
# a later edit cannot quietly bring the backend switch, the progress tabs or
# the retired wrappers back, or drop the one-command dispatch / wait / release /
# merge-ticket path, the takeover steps or the worktree tree, without a test
# going red. The cumulative review's settled points (MAINTAINING 第 51 条) are
# pinned the same way: find-next's flash default, delegate-guard's flash
# reason, the === TASK === form the guards read and the hooks README's
# fail-open wording. Ticket #60 (规格 #58) adds the partial-landing wording
# (tickets left to a human), the Brief-hygiene sentence and the 环境约束
# section the three root Brief templates share with find-next's (every bullet
# of it but the two process rules of 票 #79 and 票 #80, which the find-next
# templates alone carry — the merge note at the end of this header says why).
# Ticket #69 (规格 #58) pins find-next's decision round: step 6 decides each
# item by the recommendation instead of asking, the wrap-up and the supervisor
# list every auto-decision with its reversal recipe, and the three-round cap is
# gone.
# Ticket #70 (规格 #58) pins the narrowed parking of the spec session: a
# trade-off is never parked on (a recommendation is applied, anything else takes
# the reversibility rule), the category table is down to quota / transient /
# auth / error, and the hooks README's rule B says the same.
# The review fix of 规格 #58 pins what it changed, group by group: the supervisor
# leaves an error park alone (做错 4 — relayed to the user, never decided or
# resumed); no decision point of find-next picks an option that loosens a safety
# boundary (做错 3 — step 6, the selecting Opus review of the flash mode and the
# supervisor each carry the rule); step 9's local install is for this skill's own
# repository only (越界 2 — no other repository's install.sh is run at landing);
# the Ticket Brief template carries the rules 规格 #58 wrote for every Ticket
# (Spec 缺失 1: the local ops ticket and the agent-driven smoke ticket in the ops
# section, the smoke exception of rule 3, a loosening recorded instead of taken,
# the fifth item of the report); and the user documents and the Brief templates
# describe find-next's combined round as a decision round, never as a question
# round (Standards 1); and doctor's two hints are told apart in the hooks README
# and the two setup guides (Standards 3 — stage 3's FAIL gives the manual fix,
# the install-state row is the one that says to run install.sh); and the smoke
# ticket paragraph says that a smoke test of the skill's own text loads the
# branch's version, never the installed main, since the installed skills point
# at main until the landing (the review's 未核实与提醒). Ticket #93 re-pins the
# fixture that sentence names: the branch goes in through a project-level
# .claude/settings.json env block (ISS_DISPATCH_LEAN_RULES pointing at the
# branch clone's lean-rules.md), never through CLAUDE_CONFIG_DIR, which Orca
# strips from the openclaude sessions it starts.
# The second review fix of 规格 #58 (r2) pins, group by group: no document still
# says find-next stops at a question round (Standards 2 — both setup guides,
# grill-map's hand-over and find-next's usage bullet); find-next step 3's ops
# dispatch names codex-worker.sh instead of a retired "Ops tickets codex
# backend" and calls the worker it starts a worker, not an implementer
# (Standards 4 — the same wording in brief-task.md); the Unattended landing
# entry of GLOSSARY limits the install to this skill's own repository and no
# longer the loose tickets (Standards 5); the loosening bullet of step 8 is
# pinned as its whole sentence, since the bare heading appears on five lines of
# SKILL.md and a pin on it alone caught nothing (Standards 8); the three drafting
# templates justify ready-for-human by identity, credentials or physical action
# and carry a guardrail sample for a local or smoke ops ticket next to the ssh
# one, each "样例见下" naming its sample (Spec 3); step 8 of SKILL.md never picks
# an option that needs the owner's own hands (Spec 7, trade-off 3 = A); both
# setup guides state the two-clone limitation of a clone-direct install (Spec 6,
# trade-off 2 = A: one WARN at every landing, which never clears).
# The third review fix of 规格 #58 (r3) pins, group by group: auth covers a
# physical action too (trade-off 2 = A — the category table's auth row, step
# 8's auth rule, the hands-on bullet, Flash mode's Stopping, GLOSSARY's Parking
# report and the hooks README's rule B all say identity, credentials or
# physical action, and the flash paths — Stopping and the input of find-next's
# selecting Opus review — pick no option that needs the owner's hands; the
# category set itself is not touched); and four wording points (硬违规 3, 判断
# 5 / 6 / 7): the landing report's section is 要你做的 in both setup guides, the
# hands-on bullet of step 8 sits at the level of the two rules above it, the
# parking report's 现状 paragraph says like its lead-in that the supervisor
# reads the first section, and an ops step's rollback line names this machine
# next to the remote host; and two documents older than 规格 #58 that its rules
# had turned into wrong sentences (主审补记 10、11): README's find-next bullets
# on task and loose tickets, and docs/ai-agents.md's "ask first" rule.
# So is the merger's exit 6 wiring (规格 #61 票 #74 and the
# review fixes after it): the step 5 / 9.1 re-bump dispatch forms, the one
# review of the re-bump and the conflict resolution, every 9.1 round taking
# the next free --attempt, a failed-gate re-dispatch counting as a 9.1 round,
# the re-bump Brief named after its dispatch, the step 5 rerun reading exits 4
# and 1 from their own lines (one positive and one negative check), where a
# 9.1 rerun's 3 / 4 / 5 go, the 9.1 review trigger stated once and pointed to
# from Unattended landing and Flash mode, and the --attempt of a step 5
# re-dispatch and of 9.1's fix roles taken as the next free one.
# So is 票 #78:
# step 5 always passing --close-ticket (closed on exit 0 only, without asking
# in every Run, a failed close retried once), step 9 running the landing check
# and reading its five sections and report lines, exit 2 ending in a parking
# with category error rather than a loop, and step 0 telling a loose source
# ticket (never dispatched, closed with its Spec) from a map implementation
# ticket. The review fixes after it (票 #78 审查修复 r3) are pinned the same
# way: the final 结论 block at one line per item, its 结果 line counting what is
# left and 要你做的 naming a Ticket merged and left open by its number, the
# `剩余：` lines under 细节, all four forms of what a Ticket waits for in SKILL.md
# and GLOSSARY, and no umbrella "implementation ticket" on the `实现票` line.
# The merge review after that (合并复审) pinned one sentence more: step 9's `2`
# line hands a live role that went idle without a report to "Dispatching a role"
# item 6, never waited for again.
# So are the two rules of ticket #79: tests and verification finish in the
# foreground before the final report (the Brief templates and the dispatch texts
# of steps 5, 8 and 9.1), and a main session verifies a worker gone idle without
# a report itself (ps, git) instead of waiting again. Its review settled where
# each is written and pointed to, and that is pinned too: the rule once in step
# 5's `3` line and once in the section every find-next Brief template shares,
# Recovery's never-stop rule with that worker as its one exception, Orca's mail
# read by its body, and the evidence of such a worker in a file of its own.
# The re-review after that (r3) is pinned the same way: GLOSSARY defines the
# rule and the worker gone idle without a report; the Watchdog's `3` report on
# a live worker, and a `wait` that timed out, read the worker's last line first
# and hand item 6's case to item 6; item 6's evidence is written once, Recovery
# and the wait's mail only pointing to it; the PR path's fix role carries the
# rule; a conclusion's sources name session-verify.md in Flash mode and in the
# two setup documents; and the ticket number stays in the title of item 6 only.
# So is 票 #80: a multi-line script is never wrapped into one Bash command
# (`bash -c`, `sh -c`, a `$'…'` string), whatever it holds — one with an `rm`
# and one without both asked for confirmation even under
# --dangerously-skip-permissions, and an unattended session then sits at the
# prompt. SKILL.md states the rule next to its `rm` rule, with the two ways
# out (a script file in a `mktemp -d` directory that cleans up after itself,
# or separate Bash calls) and every other deletion its own `rm` with a
# literal path; find-next's SKILL.md states it for its main session; and a
# dispatched role gets it from its Brief: the section every find-next Brief
# template shares, next to the foreground-test rule, and the fixed clauses of
# the root Brief template.
# The merge of 规格 #58 with main (2026-11-28: spec-58 merging origin/main)
# kept every check of both sides — 309 of main and the 249 规格 #58 added to
# the same 144, none held twice, 558 in all — and wrote three of 规格 #58's
# checks anew where the merged documents differ from the branch: the GLOSSARY
# line that names a ticket left to a human takes the landing check's form
# (票 #78 landed first and lists the four forms of `等` side by side); the
# find-next usage sentence takes 票 #84's name for the review as its subject;
# and the three root Brief templates are compared with the find-next section
# without its two process-rule bullets, since the root dispatch template
# carries both in its fixed clauses, with the cleanup handed to the clause
# against a recursive deletion, and the Design session's Briefs were not given
# them. Each is said again where it is pinned, and in MAINTAINING's 自测 entry.
# So is 票 #86: the graph reads the `ready-for-agent` label, and an open Ticket
# without it is listed under `# decision` by frontier.sh and landing-check.sh
# alike — never dispatched, holding no landing back, under 要你做的 in the
# report, and counted like a ready-for-human Ticket wherever a step keeps the
# Spec open for a human; step 0 rule 3 releases a Spec whose Tickets all wait
# for triage; and a Spec missing from the graph is exit 3, parked on at once
# where exit 1 (a failed query) is retried once — in step 9's lines and in
# step 1's failure rule. The review fix of 票 #86 (r2) pins the same for a
# Ticket that carries one of `needs-info`, `needs-triage`, `wontfix` beside
# `ready-for-agent` — those three win, as the ticket says without condition;
# the rule that keeps the Spec open, now in step 9's lead paragraph and said in
# each step that decides on it (step 0's "Tickets blocked by another Spec"
# included, and step 9 where it closes the Spec no longer left out);
# GLOSSARY's Pending ticket, which
# tells `# decision` apart from a map's Decision ticket and from the retired
# parking category; and the label criterion in GLOSSARY's Frontier and Partial
# landing.
# Ticket #87 (GitHub #87, MAINTAINING 第 65 条): the script reports its own
# count. After the usual "<n> passed, <m> failed" line it prints one
# machine-readable line, SKILL_DOCS_COUNT=<passed> (plus SKILL_DOCS_FAILED=<m>
# when anything failed), on every exit — the missing-file one included. The
# 自测 entry of MAINTAINING points at that line instead of carrying a
# hand-copied running total that has to be recounted by hand at every merge
# and drifts unnoticed; this script never reads MAINTAINING, so a stale number
# there could not turn a test red.
# So are 票 #89 and 票 #90: find-next's SKILL.md names its scripts by their
# installed paths (`~/.claude/skills/find-next/scripts/…`), never as the
# `<本技能目录>/scripts` placeholder a Lean start worker cannot expand, and
# its step 1.2 stops on a non-zero run-state.sh exit, 127 included; a `<...>`
# placeholder left in a Brief stops the work — the worker's rule is in the
# section every find-next Brief template shares and in the root Brief
# templates, the main session's side (every placeholder replaced before the
# dispatch) is find-next's Brief 卫生 paragraph, and GLOSSARY's Brief entry
# names the rule next to the two process rules.
# So is 票 #99: a Spec whose open Tickets are all loose source tickets has no
# execution Ticket either, and pipeline-status.sh keeps it out of 可以实现
# and --order and lists it under 有规格、未拆票 — step 0 rule 3 keeps its rule
# as the backstop, find-next's report puts the Spec in group B, and GLOSSARY's
# Loose source ticket says where it waits. Pinned whole, one `has` each (the
# review's Spec (a)1, the fifth consumer place of the issue).
# 票 #106 pins the No-subscription preset in grill-router's SKILL.md: one
# command moves every route on the official claude profile to claude-glm on
# glm-5.4, the other routes stay, and the way back is the existing
# `use <stage>=<default>` per stage — never a new subcommand.
# 票 #132 pins the one-off cleanup of a claim=interrupted worktree: the checklist
# in docs/interrupted-worktree-cleanup.md and the find-next 总控 line that points
# at it — the five section titles, the key sentences of steps 1, 2, 3, 7 and 8,
# the no-bypass sentence, both rollback commands and the -fix / branch-only
# scope, pinned whole so an edit cannot drop them silently. The 本机现状 note of
# MAINTAINING 第 68 条 is left unpinned there by 拍板 i.
# 票 #147（规格 #146）pins the retirement of step 0's own preflight: SKILL.md's
# step 0 names step 2's first exploration dispatch (the research route) as the
# first real route test and no longer runs "the executor's preflight", and
# find-next no longer lists an L1 preflight failure as a report trigger — L1 is
# now a manual diagnostic a person runs, and a Run never runs one.
# 票 #148（规格 #146）pins the quota probe: recovery re-dispatches the failed
# dispatch in the background instead of running L1. Only the new wording is
# pinned (the tail of this script's #148 block says why).
# 票 #161（规格 #153）pins step 7's carry-over path for a one-decision loose
# ticket: an adopted option that changes code or docs must put a
# 落地改动清单（开实现票承接） section into the Resolution, a non-empty list opens a
# mapless `ready-for-agent` implementation ticket in the same round whose number
# is commented back (落地票：#<n>) before the decision ticket closes, and the old
# 「单个决策」按推荐拍板后写 Resolution、关票 one-liner is gone (a `without`). The
# triage brief's cost wording and the GLOSSARY rule sentence are pinned too.
# 票 #162（规格 #153）pins the other half of the carry-over loop: a carry-over
# implementation ticket (first line 来源决策：#N) stays out of the rescan of the
# round that opened it, step 4 and the loose-triage brief route it to
# 直接起草规格 next round (the Spec's first line is 实现票：#<n>), and step 11
# reports 本轮承接实现票 as decision ticket → carry-over ticket.
# The second review fix of 规格 #167 (r2) pins the default-value sentences the
# first fix turned to glm-5.3 but left unpinned (Standards 3): SKILL.md's
# codex-worker bullet and Stage route paragraph, find-next's Stage route bullet,
# both global-claude-md templates, the six-stage default table of both setup
# guides, GLOSSARY's Worker model entry and the README's Opus-quota fallback
# command — each pinned on the sentence the fix left, so a later edit back to
# glm-5.4 turns a check red.
# The third review fix (r3) adds the setup verification-table model row in both
# languages and the four review examples r3 turned to glm-5.3: SKILL.md's
# findings first line, find-next's in-session and findings first lines, and
# grill-router's two-setting example (design stays on glm-5.4, review moves to
# glm-5.3) — each pinned the same way.
# Ticket #190 (规格 #189) pins what close-self leaves behind: SKILL.md's step 10
# says the script appends its decisions, and a worktree removal's exit code and
# output, to <Spec Run root>/close-self.log before it closes the terminal, and
# GLOSSARY's Spec Run root entry lists close-self.log among the Run's files.
# Each is one `has` on the sentence this ticket added, so dropping it turns the
# check red.
# Ticket #191 (规格 #189) pins the same for the temporary landing worktree:
# SKILL.md's step 9.3 says the close-self step checks whether it is gone and
# records the cleanup result in its log, pinned on the sentence this ticket
# added, so deleting it turns the check red.
# Ticket #192 (规格 #189) pins find-next/SKILL.md's supervisor section: it says
# the two trigger points (--next-wave and the read-only --list-leftovers switch
# run before the ALL_DONE summary) name landing leftovers and relay those lines
# verbatim into the progress line and summary, pinned on the line this ticket
# added, so deleting it turns the check red.
#
# Usage: scripts/test-skill-docs.sh
# Exit code: the number of failed checks.
#
# Test hooks: none. Reads the repository's own files only.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SKILL=$ROOT/SKILL.md
BRIEF_FIND_NEXT=$ROOT/find-next/templates/brief-implement.md
# The tracker conventions: the Close bullet excepts a Ticket the owner must
# accept by hand from closing as it merges (票 #157).
TRACKER_DOC=$ROOT/docs/agents/issue-tracker.md
# The root template of the Opus / codex division, a different file from BRIEF_FIND_NEXT.
BRIEF_ROOT_TEMPLATE=$ROOT/templates/brief-implement.md
HOOKS=$ROOT/hooks/README.md
GLOSSARY=$ROOT/GLOSSARY.md
FIND_NEXT=$ROOT/find-next/SKILL.md
# The loose-ticket triage brief template (票 #161; 规格 #153).
BRIEF_LOOSE=$ROOT/find-next/templates/brief-loose.md
# The decision-ticket Brief template of find-next advance mode (the r2 fix of
# 规格 #320 pins the gate exception its two closed enumerations carry).
BRIEF_DECISION=$ROOT/find-next/templates/brief-decision.md
CLEANUP_DOC=$ROOT/docs/interrupted-worktree-cleanup.md
LIB_TRANSCRIPT=$ROOT/hooks/lib-transcript.js
DELEGATE_GUARD=$ROOT/hooks/delegate-guard.js
# The three-platform CI workflow: the evidence upload step that survives a
# failed test step is pinned here (票 #261).
TEST_WORKFLOW=$ROOT/.github/workflows/test.yml
# What a user or a session reads as current wording. MAINTAINING's numbered
# records, the ADRs and the smoke record keep the old names as history, and
# docs/codex-backend.md keeps its experiment record, so none of them is listed.
USER_DOCS="README.md docs/setup.md docs/setup.en.md GLOSSARY.md docs/ai-agents.md hooks/README.md \
  find-next/SKILL.md grill-feature/SKILL.md grill-map/SKILL.md templates/brief-implement.md \
  templates/brief-investigate.md templates/brief-mock.md templates/global-claude-md.md \
  templates/global-claude-md.en.md docs/interrupted-worktree-cleanup.md"

PASSED=0
FAILED=0

ok() { PASSED=$((PASSED + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAILED=$((FAILED + 1)); printf 'FAIL %s: %s\n' "$1" "$2"; }
# The summary line every test script prints, then the count this script reports
# for itself (ticket #87, MAINTAINING 第 65 条): SKILL_DOCS_COUNT=<passed>, and
# SKILL_DOCS_FAILED=<failed> when anything failed. MAINTAINING reads the count
# from here — `scripts/test-skill-docs.sh | grep '^SKILL_DOCS_COUNT='` — so its
# 自测 entry carries no hand-copied running total. Called on every exit.
summary() {
  printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
  printf 'SKILL_DOCS_COUNT=%d\n' "$PASSED"
  [ "$FAILED" -eq 0 ] || printf 'SKILL_DOCS_FAILED=%d\n' "$FAILED"
}

has() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then ok "$2"; else bad "$2" "missing [$1] in ${3#$ROOT/}"; fi
}

without() { # text name file
  if grep -Fq -- "$1" "$3" 2>/dev/null; then bad "$2" "unexpected [$1] in ${3#$ROOT/}"; else ok "$2"; fi
}

count_at_least() { # text n name file -- a rule several places must each carry
  local n
  n=$(grep -Fo -- "$1" "$4" 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" -ge "$2" ]; then ok "$3"; else bad "$3" "expected at least $2 occurrences of [$1] in ${4#$ROOT/}, found $n"; fi
}

for file in "$SKILL" "$BRIEF_FIND_NEXT" "$BRIEF_ROOT_TEMPLATE" "$HOOKS" "$GLOSSARY" "$FIND_NEXT" "$CLEANUP_DOC" "$LIB_TRANSCRIPT" "$DELEGATE_GUARD" "$TEST_WORKFLOW"; do
  [ -f "$file" ] || { bad "file exists" "$file"; summary; exit "$FAILED"; }
done

# --- SKILL.md: what 规格 #26 retired --------------------------------------------

for gone in '--impl' '--agent-model' 'IMPLEMENT_BACKEND' 'IMPLEMENT_MODEL' 'GLM_MODEL' \
  'progress-tab' 'orca-tabs.txt' '**Progress tabs.**' 'GLM_TIME_LIMIT' 'GLM_IDLE_TIMEOUT' \
  'pi-worker.sh' 'both backends' 'agent backend' 'External workers (backends'; do
  without "$gone" "SKILL.md no longer names $gone" "$SKILL"
done

# --- SKILL.md: the dispatch module is the only way ------------------------------

has 'stage-dispatch.sh dispatch --stage implementation' 'SKILL.md dispatches an implementing role through the module' "$SKILL"
has 'stage-dispatch.sh dispatch --stage research' 'SKILL.md dispatches the exploration through the module' "$SKILL"
has 'stage-dispatch.sh wait --sidecar' 'SKILL.md waits with the module' "$SKILL"
has 'stage-dispatch.sh release --sidecar' 'SKILL.md releases through the module' "$SKILL"
has 'merge-ticket.sh --worktree <integration worktree>' 'SKILL.md merges with the script first' "$SKILL"
has 'merge-ticket.sh' 'SKILL.md names the merger script' "$SKILL"
# Step 5 tells a landed ticket (exit 5) from an incomplete one (exit 2): the
# first is released and gone on with, never dispatched again.
has '- `5` (the Ticket branch is already part of the integration branch' 'SKILL.md step 5 knows merge-ticket exit 5' "$SKILL"
has 'Do not dispatch the ticket again' 'SKILL.md step 5 does not re-dispatch a landed ticket' "$SKILL"
has 'find-next/templates/brief-implement.md' 'SKILL.md names the Ticket Brief template' "$SKILL"
has 'orca orchestration run-create' 'SKILL.md creates the Orca Run for Ticket workers' "$SKILL"
has 'WORKER_ALLOW_FLASH=1' 'SKILL.md lets the flash session run the headless exploration' "$SKILL"
has '--mcp-config' 'SKILL.md adds MCP through --mcp-config for ops tickets' "$SKILL"
has '## 护栏' 'SKILL.md copies the guardrails into the Brief' "$SKILL"
# Local ops tickets, agent-driven smoke tickets and the loosening rule of 规格 #58
# (MAINTAINING 第 56 条), next to the two ssh ops ticket sentences of 第 36 条
# above: the Ops tickets section names the local kind by its trigger, says that
# a smoke ticket's terminal is part of the sequence rather than a dispatch, and
# states the loosening rule for every ticket, with the order to write it into
# every Brief.
has 'says 「在本机执行」 and has a `## 护栏` section' 'SKILL.md names the local ops ticket by its trigger' "$SKILL"
has '- **Local ops tickets**: the implementer carries the ticket out on this machine itself' \
  'SKILL.md says a local ops ticket is carried out on this machine' "$SKILL"
has '- **Agent-driven smoke tickets**' 'SKILL.md has the agent-driven smoke ticket paragraph' "$SKILL"
has 'opening an Orca terminal or a session is part of the operation sequence, not the dispatching of an implementing worker' \
  'SKILL.md: a smoke ticket opening a terminal is not a re-delegation' "$SKILL"
has '- **Loosenings, on every ticket**' 'SKILL.md states the loosening rule for every ticket' "$SKILL"
has 'the implementer does not take it. It records the item under 「未执行的放宽项」 of its result report' \
  'SKILL.md: a loosening is recorded, never taken' "$SKILL"
has 'Write the rule into every Brief' 'SKILL.md: the loosening rule goes into every Brief' "$SKILL"
# A smoke ticket that tests the skill's own text must load the branch: installed
# skills point at the main checkout's main until the landing (the review of
# 规格 #58, and ticket #71's second and third rounds). The fixture is the one
# ticket #93 settled after the 规格 #50 smoke: a project-level
# .claude/settings.json env block carrying ISS_DISPATCH_LEAN_RULES (and
# ISS_LAUNCH_STATE_DIR), never a CLAUDE_CONFIG_DIR — Orca strips that variable
# from the openclaude sessions it starts, so the old fixture (ticket #71's
# second and third rounds) reaches only a session started by hand, and is
# pinned out below.
has "A smoke ticket that tests the skill's own text loads the branch's version, not the installed one" \
  "SKILL.md: a smoke ticket testing the skill's text loads the branch, not the installed main" "$SKILL"
has 'the branch'"'"'s version goes in through a **project-level `.claude/settings.json`** — its `env` block, which reaches every process of that project'"'"'s session — never through `CLAUDE_CONFIG_DIR`, which Orca strips from the environment of the openclaude sessions it starts' \
  'SKILL.md: the smoke fixture brings the branch in through a project-level settings.json env block, never CLAUDE_CONFIG_DIR' "$SKILL"
has '`ISS_DISPATCH_LEAN_RULES` pointing at the branch clone'"'"'s `templates/lean-rules.md`' \
  'SKILL.md: the smoke fixture carries the branch rules file through ISS_DISPATCH_LEAN_RULES' "$SKILL"
without 'so the session under test is started with `CLAUDE_CONFIG_DIR` pointing at a temporary config directory whose `skills/` links to a clone of the branch' \
  'SKILL.md no longer gives the session under test a CLAUDE_CONFIG_DIR linked to a clone of the branch' "$SKILL"
has 'read_only_violation' 'SKILL.md gates the exploration on the read-only check' "$SKILL"
has 'never optional' 'the exploration is no longer optional' "$SKILL"
has 'close-self.sh' 'SKILL.md still closes the session with close-self' "$SKILL"
# Step 10 carries the run directory in both forms (MAINTAINING 第 52 条, 做错 3):
# close-self.sh releases no Ticket worktree without --run-dir, so a landing or
# a parking that drops it leaves them behind for Recovery. Each code span is
# pinned as a whole, so neither form can lose the flag on its own.
has '`<skill dir>/scripts/close-self.sh --run-dir <Spec Run root> --remove-worktree <integration worktree>`' \
  'SKILL.md step 10 closes a landed Run with the run directory' "$SKILL"
has '`<skill dir>/scripts/close-self.sh --run-dir <Spec Run root>`' \
  'SKILL.md step 10 closes a parked Run with the run directory' "$SKILL"
# A landed Run's close no longer removes its own Spec worktree (规格 #281 票 #283):
# Orca refuses it, so the close leaves the worktree for the keeper's Landed
# cleanup and the old "removes the worktree and branch only when clean and
# merged" reading must be gone.
has 'leaves its own Spec worktree for Landed cleanup — Orca refuses to remove the worktree its terminal runs in' \
  'SKILL.md step 10: the landed close leaves its own Spec worktree for Landed cleanup' "$SKILL"
without 'it removes the worktree and branch only when clean and merged' \
  'SKILL.md step 10 no longer says the landed close removes its own worktree' "$SKILL"
# Step 7 in a non-flash session is unchanged: the code-review skill on REVIEW_MODEL.
has 'mattpocock-skills:code-review' 'step 7 still calls the code-review skill' "$SKILL"
has 'model: REVIEW_MODEL' 'step 7 still sets the review model' "$SKILL"
# The three script checks of the verification gate.
has 'new commits' 'the gate checks new commits' "$SKILL"
has 'a clean tree' 'the gate checks a clean tree' "$SKILL"
has "merger script's test run passes" 'the gate checks the merger script test run' "$SKILL"

# --- SKILL.md: the merger's exit 6 is wired in (规格 #61 票 #74) -------------------

# Step 5 dispatches a re-bump role at the conflict role's hook: the fix role
# with the ticket number (named fix-<m>), sent to the ticket worktree by its
# Brief because the module opens a fix role's terminal in the integration
# worktree. The role reads the other side and merges nothing back; at most 2
# rounds, then a park; the implementer is released before the re-bump role.
has 'a worker is dispatched only on a conflict or a colliding shared counter' \
  'SKILL.md step 5 dispatches a worker on a conflict or a colliding counter' "$SKILL"
has "--ticket spec-<n>-t<m> --test '<the repo's test command>' [--counter <path>]..." \
  'SKILL.md step 5 passes --counter to the merger' "$SKILL"
has '`--role fix --ticket <m>`, one command as above, which the module names `fix-<m>`' \
  'SKILL.md step 5 dispatches the re-bump role as fix with the ticket number' "$SKILL"
has 'it works in the ticket worktree `<ticket worktree>` on branch `spec-<n>-t<m>` and changes nothing in the integration worktree' \
  'SKILL.md step 5 re-bump Brief overrides the Task with the ticket worktree' "$SKILL"
has 'the other side is read only (`git ls-tree spec-<n>:docs/adr/`, `git show spec-<n>:VERSION`)' \
  'SKILL.md step 5 re-bump role reads the other side and merges nothing back' "$SKILL"
has 'At most 2 re-bump rounds per ticket' 'SKILL.md step 5 caps the re-bump at 2 rounds' "$SKILL"
# On a rerun, exits 4 and 1 are read as their own lines say: those lines sit
# below the `6` line, so "as above" pointed at nothing (规格 #61 review r2,
# Standards 4).
has '`4` and `1` read as in their own lines below' 'SKILL.md step 5 rerun reads exits 4 and 1 from their own lines' "$SKILL"
without '`4` and `1` read as above' 'SKILL.md step 5 rerun no longer points 4 and 1 upward' "$SKILL"
has 'a third `6` parks with category `error`' 'SKILL.md step 5 parks on a third re-bump miss' "$SKILL"
has 'release in this order: the implementer first' \
  'SKILL.md step 5 releases the implementer before the re-bump role' "$SKILL"
has '--watch <ticket worktree>=<its dispatch dir>' \
  'SKILL.md step 5 watches the ticket worktree for the re-bump role' "$SKILL"
has '`fix-<m>` for step 5' 'SKILL.md names the re-bump role fix-<m> in the run directory' "$SKILL"
# Its Brief follows the general rule, briefs/<name>.md with <name> the dispatch
# name: it gets no naming scheme of its own (规格 #61 review r2, 取舍 3).
has '<Spec Run root>/briefs/fix-<m>.md' 'SKILL.md step 5 names the re-bump Brief after the dispatch name' "$SKILL"
without 'briefs/rebump-<m>.md' 'SKILL.md no longer gives the re-bump Brief a name of its own' "$SKILL"
has "step 5's re-bump takes \`--ticket <m>\` and is named \`fix-<m>\`" \
  'SKILL.md dispatch section lets fix take --ticket for a re-bump' "$SKILL"
# Step 9.1 merges main through the merger (ticket #73's --no-ticket-worktree
# shape) and reads its exits: 5 is nothing to do, not a test pass; 6 is a
# re-bump role without a ticket number that reads main only; one review covers
# the re-bump commits and the conflict resolution, in Unattended landing and
# Flash mode alike.
has "--ticket origin/<main branch> --no-ticket-worktree --test '<the repo's test command>'" \
  'SKILL.md step 9.1 merges main through the merger' "$SKILL"
without 'the main merge is the plain git merge' 'SKILL.md step 9.1 no longer merges main by hand' "$SKILL"
has 'this is not a test pass' 'SKILL.md step 9.1 reads exit 5 as nothing to do, not a test pass' "$SKILL"
has '`--role fix` without `--ticket`' 'SKILL.md step 9.1 dispatches the re-bump role as fix without a ticket' "$SKILL"
# Every round of that re-bump takes the next free --attempt: step 8's fix role
# may already hold the bare name `fix`, and the module refuses a second
# dispatch under a name that has a sidecar (exit 64), so a first round sent
# as `--role fix` alone would never start (规格 #61 review, Standards 1).
has 'every round takes the next free `--attempt <n>`' \
  'SKILL.md step 9.1 re-bump rounds each take the next free attempt' "$SKILL"
without 'each later round as `--attempt <n>`' \
  'SKILL.md step 9.1 no longer leaves the first re-bump round without an attempt' "$SKILL"
# The cap counts what step 5 counts: a re-dispatch after the re-bump role's
# failed gate is a round too, so 9.1 cannot be read as three dispatches
# (规格 #61 review r2, Spec a-1).
has 'at most 2 rounds, a re-dispatch after a failed gate counting as a round (every round takes the next free `--attempt <n>`' \
  'SKILL.md step 9.1 counts a re-dispatch after a failed gate as a round' "$SKILL"
has 'git ls-tree origin/<main branch>:docs/adr/' 'SKILL.md step 9.1 re-bump role reads main only' "$SKILL"
has 'the re-bump commits and the conflict resolution together' \
  'SKILL.md reviews the step 9.1 re-bump and the conflict resolution once' "$SKILL"
has 'shared counters collide (merger exit `6`) — dispatch a re-bump role' \
  'unattended landing dispatches a re-bump role on exit 6' "$SKILL"
has '**Step 9 conflicts and re-bumps**' 'flash mode covers the step 9 re-bump' "$SKILL"
# A rerun of the 9.1 merger has a destination for every exit, as step 5's rerun
# has: 3 / 4 go to their own lines, a 4 the fix role turned green is reviewed
# like a committed conflict resolution, and a 5 means the re-bump role merged
# main itself -- that role's failed gate, and never step 2 without tests and
# review (规格 #61 review r3, 取舍 2A). The review trigger is written once, in
# 9.1's `6` line, and Unattended landing and Flash mode point back to it (r3,
# Standards 6). A step 5 re-dispatch and 9.1's fix roles take the next free
# --attempt, never a bare `--attempt 2` a re-bump round may already hold (r3,
# 主审补充 2).
has "a rerun's \`3\` / \`4\` go to their own lines below" \
  'SKILL.md step 9.1 rerun sends exits 3 and 4 to their own lines' "$SKILL"
has 'or the fix role has turned the tests green after a `4`' \
  'SKILL.md step 9.1 reviews the re-bump once a 4 is turned green' "$SKILL"
has "a rerun \`5\` means the re-bump role merged main itself" \
  'SKILL.md step 9.1 reads a rerun 5 as the re-bump role having merged main' "$SKILL"
has 'never to step 2 without tests and review' \
  'SKILL.md step 9.1 does not go on after a rerun 5 without tests and review' "$SKILL"
has "Once step 9.1's merge has landed (step 9.1's \`6\` line says when: after a re-bump, a committed conflict resolution, or a \`4\` turned green)" \
  'unattended landing points the 9.1 review trigger back to step 9.1' "$SKILL"
has "then once step 9.1's merge has landed (step 9.1's \`6\` line says when) run" \
  'flash mode points the 9.1 review trigger back to step 9.1' "$SKILL"
without 'has landed after either' \
  'SKILL.md no longer repeats the two-case 9.1 review trigger verbatim' "$SKILL"
has 're-dispatch it once with the next free `--attempt <n>`, within the 2-round cap' \
  'SKILL.md step 5 re-dispatches a failed re-bump gate with the next free attempt' "$SKILL"
has "step 8's form, with the next free \`--attempt <n>\` since step 8's fix role and the re-bump rounds already hold names" \
  'SKILL.md step 9.1 conflict fix role takes the next free attempt' "$SKILL"
has "step 8's form, each round with the next free \`--attempt <n>\`" \
  'SKILL.md step 9.1 test-fix rounds take the next free attempt' "$SKILL"
without 're-dispatch it once with `--attempt 2`' \
  'SKILL.md step 5 no longer names a fixed attempt for a re-bump re-dispatch' "$SKILL"

# --- SKILL.md: the merger closes Tickets and step 9 checks the landing (票 #78) ---

# Step 5 always passes --close-ticket, and the merger closes a Ticket on its
# exit 0 only: a merged Ticket left open keeps the Tickets it blocks out of the
# frontier (票 #26 merged four Tickets without closing them). Closing a merged
# Ticket is the one closing allowed for every Run, --auto-land or not. Exit 0
# does not always close it (票 #158): a report whose item 6 (待主人做的验收) is
# not 无 makes the merger skip every close and say so, and the session opens a
# ready-for-human follow-up Ticket before closing the original.
has '     --close-ticket <m>' 'SKILL.md step 5 passes --close-ticket to the merger' "$SKILL"
has '     --sidecar <its sidecar>' 'SKILL.md step 5 passes the dispatch sidecar to the merger' "$SKILL"
has '`--close-ticket <m>` names the Ticket being merged, and this step always passes it: on its exit `0`, and only there, the merger closes the Ticket' \
  'SKILL.md step 5 always passes --close-ticket and closes the Ticket on exit 0 only' "$SKILL"
has 'Never skip the flag: the frontier reads `blocked_by` and nothing else' \
  'SKILL.md step 5 says never to skip --close-ticket' "$SKILL"
has 'But exit `0` does not always close it: when the report'"'"'s item 6 (待主人做的验收) is not 无, the merger skips the close on purpose' \
  'SKILL.md step 5 says exit 0 does not always close the Ticket' "$SKILL"
has 'When it does close, it does so in every Run, with or without `--auto-land`, without asking: this is the one closing of an issue allowed for all Runs (2026-11-28, 票 #78)' \
  'SKILL.md step 5 states the exception: a merged Ticket is closed without asking in every Run' "$SKILL"
has 'A close that fails is tried once more by the merger' \
  'SKILL.md step 5 says the merger retries a failed close once' "$SKILL"
has 'Read the merger'"'"'s stderr and stdout before releasing the implementer' \
  'SKILL.md step 5 reads the merger prompt before releasing the implementer' "$SKILL"
has '(i) stderr says `could not close` (gh failed twice): close that Ticket by hand, the tracker doc'"'"'s **Close** — the merge stands' \
  'SKILL.md step 5 exit 0 line keeps the hand action for a Ticket the merger could not close' "$SKILL"
has '「开 ready-for-human 跟进票后由会话关原票」' \
  'SKILL.md step 5 quotes the merger prompt for the HITL skip verbatim' "$SKILL"
has 'first open a `ready-for-human` follow-up Ticket under this Spec' \
  'SKILL.md step 5 opens a ready-for-human follow-up Ticket on the HITL skip' "$SKILL"
has 'its title and body in oa-helper#102'"'"'s shape (背景 / 要主人做的 / 验收标准 / Blocked by)' \
  'SKILL.md step 5 gives the follow-up Ticket the oa-helper#102 shape' "$SKILL"
has 'the body copying item 6'"'"'s owner-acceptance items' \
  'SKILL.md step 5 copies report item 6 into the follow-up body' "$SKILL"
has '`blocked_by` the original Ticket' \
  'SKILL.md step 5 registers the follow-up blocked_by the original Ticket' "$SKILL"
has 'the `ready-for-human` label created first when the repository lacks it' \
  'SKILL.md step 5 creates the ready-for-human label when missing' "$SKILL"
has 'post a cross-reference comment on the original naming the follow-up'"'"'s number and `gh issue close <m>`' \
  'SKILL.md step 5 cross-references then closes the original Ticket' "$SKILL"
has 'A follow-up Ticket that cannot be opened leaves the original open' \
  'SKILL.md step 5 keeps the original open when the follow-up cannot be opened' "$SKILL"
has 'the Spec ends as a Partial landing' \
  'SKILL.md step 5 ends the Spec as a Partial landing on the HITL skip' "$SKILL"
has '**The merger closes a Ticket only on its own exit `0`, and exit `0` does not always close it.**' \
  'SKILL.md step 5 says exit 0 does not always close the Ticket' "$SKILL"
has "Step 9's landing check refuses to land while such a Ticket is open." \
  'SKILL.md step 5 points the Tickets left open to the landing check' "$SKILL"

# The two manual-close sites (step 5's `3` / `4` / `5` sentence and the step 9
# landing-check `2` line) each carry the same later-hand-close HITL guard (规格
# #175, 票 #177): a merged Ticket whose report item 6 (待主人做的验收) is not 无
# and which has no linked ready-for-human follow-up — open or closed, looked for
# in the original's comments, its blocked_by edges and the landing check's
# `# human` section, all three missing falling to the cautious side — opens the
# follow-up first and only then closes; item 6 为 无 or absent, or a follow-up
# already linked, closes by hand as before; a missing report opens one too and
# says 「报告缺失」; a follow-up that cannot be opened leaves the original open.
# The rule is one canonical sentence, so count_at_least pins the whole sentence
# (first word to `no new exit`) and proves both sites carry it verbatim, and the
# two long has() anchors prove each lands where it should.
count_at_least 'Every later hand closing takes one HITL guard first: when the report of the merged Ticket has item 6 (待主人做的验收) other than 无 and no `ready-for-human` follow-up Ticket is linked to it — open or closed, looked for in three places, the comments on the original Ticket (the cross-reference comment the step 5 HITL path session posted, not the merger), its `blocked_by` edges (`gh issue view <m> --json blockedBy` lists closed ones too, the count-open-blockers entry of `docs/agents/issue-tracker.md`), and the `# human` section of the landing check, with all three finding nothing falling back to the cautious side and opening one follow-up too many rather than none — open that follow-up Ticket first, then close the original by hand. A report missing from `<Spec Run root>/<dispatch name>/` (neither `report.md` nor `report-from-worktree.md`) opens the follow-up too and says 「报告缺失」 in its body. Item 6 为 无, no item 6, or a follow-up already linked (open or closed) closes the original by hand as before, no extra Ticket. A follow-up that cannot be opened leaves the original open: landing-check exit 2 reports it and the existing parking rules of step 9 end the Run, no new exit.' 2 \
  'SKILL.md carries the later-hand-close HITL guard at both manual-close sites' "$SKILL"
has 'Every other way a Ticket gets done leaves it open too, and an open Ticket keeps the Tickets it blocks out of the frontier: after a `3` that a merge role resolved and the test command is green, after a `4` that a fix role turned green, and on a `5` that finds the Ticket already landed, close the Ticket by hand — `gh issue comment <m> --body "…"` then `gh issue close <m>`, the tracker doc'"'"'s **Close** — before step 6. Every later hand closing takes one HITL guard first' \
  'SKILL.md step 5 hand-close sentence takes the later-hand-close HITL guard before closing' "$SKILL"
has 'A merged one is closed by hand (the tracker doc'"'"'s **Close**) — in Recovery, `git log --first-parent --merges --format=%s spec-<n>` naming `spec-<n>-t<m>` says which merged — and every other one is unmerged, so the Run is not done: go on at step 1 (the frontier names them), and the check runs again when the Run is back here. Nothing is merged, pushed or closed while `# open` is not empty. Every later hand closing takes one HITL guard first' \
  'SKILL.md step 9 landing-check 2 line takes the later-hand-close HITL guard before closing by hand' "$SKILL"
has 'looked for in three places, the comments on the original Ticket (the cross-reference comment the step 5 HITL path session posted, not the merger), its `blocked_by` edges (`gh issue view <m> --json blockedBy` lists closed ones too, the count-open-blockers entry of `docs/agents/issue-tracker.md`), and the `# human` section of the landing check' \
  'SKILL.md later-hand-close guard names the three lookup places, the closed follow-ups included' "$SKILL"
has 'with all three finding nothing falling back to the cautious side and opening one follow-up too many rather than none' \
  'SKILL.md later-hand-close guard falls back to opening a follow-up when all three places miss' "$SKILL"
has 'open that follow-up Ticket first, then close the original by hand' \
  'SKILL.md later-hand-close guard opens the follow-up before closing a HITL Ticket' "$SKILL"
has 'Item 6 为 无, no item 6, or a follow-up already linked (open or closed) closes the original by hand as before, no extra Ticket' \
  'SKILL.md later-hand-close guard still closes a non-HITL Ticket by hand without an extra Ticket' "$SKILL"
has 'A report missing from `<Spec Run root>/<dispatch name>/` (neither `report.md` nor `report-from-worktree.md`) opens the follow-up too and says 「报告缺失」 in its body' \
  'SKILL.md later-hand-close guard opens a follow-up naming the missing report' "$SKILL"
has 'A follow-up that cannot be opened leaves the original open: landing-check exit 2 reports it and the existing parking rules of step 9 end the Run, no new exit' \
  'SKILL.md later-hand-close guard keeps the original open on a failed follow-up with no new exit' "$SKILL"
has 'Later hand closing of a merged Ticket' \
  'GLOSSARY HITL entry says a later hand close takes the follow-up guard too' "$GLOSSARY"
has 'item 6 other than 无 with no linked `ready-for-human` follow-up (open or closed) opens the follow-up first, a missing report opens one too and says 「报告缺失」' \
  'GLOSSARY HITL entry names the follow-up-first rule and the missing-report case' "$GLOSSARY"

# Step 9 runs the landing check before the lock and reads its sections: the
# six it lists (five until 票 #86 added `# decision`) and the report lines it
# ends with. Exit 2 leads back to step 1,
# and an empty frontier with no implementing role alive leads back to the check
# and then to a parking with category error, never to a loop (the parking
# report names every Ticket under # open). A Ticket that waits is reported with
# the check's own line: what it waits for may be another Spec, a standalone
# issue, a human Ticket or a shelved one, and the line says which.
has '<skill dir>/scripts/landing-check.sh --repo <owner/name> --spec <n>' \
  'SKILL.md step 9 runs the landing check' "$SKILL"
has "lists the Spec's open Tickets in six sections — \`# open\`, \`# waiting\`, \`# human\`, \`# decision\`, \`# shelved\`, \`# source\`" \
  'SKILL.md step 9 names the six sections of the landing check' "$SKILL"
without 'open Tickets in five sections' 'SKILL.md step 9 no longer names five sections' "$SKILL"
without 'open Tickets in four sections' 'SKILL.md step 9 no longer names four sections' "$SKILL"
has "ends with \`# report\`, one \`剩余：\` line per open execution Ticket, ready for a report as it is" \
  'SKILL.md step 9 takes the report lines of the landing check as they are' "$SKILL"
has "exits \`0\` only when every execution Ticket of the Spec is closed (a loose source ticket does not count: it is closed with the Spec below; a Spec without Tickets passes)" \
  'SKILL.md step 9 passes the check without counting the loose source ticket' "$SKILL"
has '**The way out is parking, never a loop:** back at step 1, when the frontier is empty and no implementing role is alive' \
  'SKILL.md step 9 parks on an empty frontier with no implementing role alive' "$SKILL"
has '`2` again parks with category `error`, the parking report listing every line of `# open` and `# report`' \
  'SKILL.md step 9 parks with category error and lists every open Ticket' "$SKILL"
has 'answers `exited` for every dispatch of this Run that is not released, and each of those has been handled as step 5 and Recovery say' \
  'SKILL.md step 9 asks Orca which implementing roles are alive, after the ended ones are handled' "$SKILL"
has 'one that is `unverifiable` is never parked over (the Watchdog rule)' \
  'SKILL.md step 9 never parks over an unverifiable role' "$SKILL"
# A role Orca calls `live` may be one that ended its turn without a report:
# that one is "Dispatching a role" item 6's case, so the `2` line says so where
# it calls a live role still working. It is verified and wrapped up by item 6's
# evidence before exit 2 is judged, never waited for again; the pointer names
# the item, not the ticket (合并复审, 取舍 1).
has 'one that is `live` is still working (the Run waits for it as step 5 says) — unless it went idle without a report, which is "Dispatching a role" item 6'"'"'s case: that one is verified and wrapped up as item 6 says before this is judged, never waited for again' \
  'SKILL.md step 9 hands a live role gone idle without a report to item 6, never waiting for it again' "$SKILL"
has 'a Ticket under `# waiting` waits for another Spec, a standalone issue, or a human' \
  'SKILL.md step 9 names everything a waiting Ticket can wait for' "$SKILL"
has 'the `# report` lines go in the report as they are (`剩余：#<t> 等 #<spec>` for another Spec, `剩余：#<t> 等 #<issue>` for a standalone issue, `剩余：#<t> 等人工 #<t>` behind a human Ticket, `剩余：#<t> 等搁置 #<t>` behind a shelved one)' \
  'SKILL.md step 9 reports a waiting Ticket by what it waits for, in all four forms' "$SKILL"
without '`# waiting` goes in the report as `剩余：#<t> 等 #<spec>`' \
  'SKILL.md step 9 no longer reports a waiting Ticket as waiting for a Spec only' "$SKILL"
has '`# human` and `# shelved` go in the report too, a human Ticket under 要你做的' \
  'SKILL.md step 9 sends a human Ticket to 要你做的' "$SKILL"
has 'the Tickets the merger closed as they merged (step 5) were never asked about' \
  'SKILL.md step 9 keeps its confirmation for the Spec and the Tickets merged without being closed' "$SKILL"
# Step 0 rule 2 and step 9 name the tickets of the `实现票` line without the
# umbrella "implementation ticket" (审查 r3, 判断项 3: GLOSSARY has no such word,
# and a loose source ticket is never one). A map implementation ticket is still
# named as such, and every ticket on the line is closed with its Spec.
has 'take the open tickets referenced on an `实现票：#<n>`' \
  'SKILL.md step 0 rule 2 takes the tickets on the 实现票 line, whatever kind each is' "$SKILL"
without 'Multiple referenced implementation tickets' \
  'SKILL.md step 0 rule 2 no longer calls every ticket on the line an implementation ticket' "$SKILL"
without 'every implementation ticket on its `实现票` line' \
  'SKILL.md step 9 no longer closes "implementation tickets" as an umbrella' "$SKILL"
has 'Close the Spec too, and every ticket on its `实现票` line: a map implementation ticket, even when that map implementation ticket has its own sub-issues, and a loose source ticket (step 0, rule 2b), which no merger ever closed, since nothing is dispatched for it' \
  'SKILL.md step 9 closes every ticket on the 实现票 line with the Spec, the loose source ticket included' "$SKILL"

# Step 0 rule 2 tells a map implementation ticket (an execution ticket) from a
# loose source ticket (never one): nothing is dispatched for the source, and a
# Spec whose line gives nothing else has no execution ticket yet, so it is
# released and stopped like a blocked Spec instead of landing with nothing done.
has '**(b) A loose source ticket** (GLOSSARY.md; 票 #83) belongs to no map' \
  'SKILL.md step 0 rule 2 names the loose source ticket' "$SKILL"
has 'It is **not an execution ticket**: nothing is ever dispatched for it (`frontier.sh` keeps it out of the frontier and lists it under `# source`)' \
  'SKILL.md step 0 rule 2b keeps the loose source ticket out of the frontier' "$SKILL"
has 'and it is closed together with the Spec when the Spec lands (step 9), not as anything merges' \
  'SKILL.md step 0 rule 2b closes the loose source ticket with its Spec' "$SKILL"
has 'one whose line gives nothing but a source ticket has no execution ticket yet (rule 3)' \
  'SKILL.md step 0 rule 2b sends a Spec without an execution ticket to rule 3' "$SKILL"
has '3. **Blocked Spec, or one without an execution ticket.**' \
  'SKILL.md step 0 rule 3 covers a Spec without an execution ticket' "$SKILL"
has 'a Spec whose frontier is empty while `# source` names its loose source ticket (rule 2b)' \
  'SKILL.md step 0 rule 3 names the empty frontier of a source-only Spec' "$SKILL"
has 'a Run that went on would land it with nothing done and close the source ticket with it' \
  'SKILL.md step 0 rule 3 says why a source-only Spec is not landed' "$SKILL"
has '`# source` lists the loose source ticket (step 0, rule 2b), which is never dispatched either' \
  'SKILL.md step 1 names the source section of the frontier' "$SKILL"

# --- 票 #86: a Ticket that waits for triage; a Spec missing from the graph parks at once ---

# The graph reads the `ready-for-agent` label and both scripts act on it alike
# (scripts/lib-graph.sh): an open Ticket without the label is listed under
# `# decision`, is never dispatched and holds no landing back, while it is
# neither `ready-for-human`, shelved nor the loose source. And the two scripts
# tell a Spec the graph does not hold (exit 3) from a query that failed (exit
# 1): the first is parked on at once, the second is retried once.
#
# Step 9, the landing check: its decision section is among those that block
# nothing, its Tickets go under 要你做的 and count like a `ready-for-human`
# Ticket wherever a step keeps the Spec open for a human.
#
# The review of 票 #86 (r2) pins three more things. The criterion is the
# ticket's own, without condition: a Ticket that carries one of `needs-info`,
# `needs-triage`, `wontfix` beside `ready-for-agent` waits for triage too — the
# three win — and the sentence that made the missing label the only reason is
# gone from step 9, from step 1 and from the `2` line's account of the triage.
# The word is told apart where the reader meets it: `# decision` is only the
# section's name, neither a map's Decision ticket nor the retired parking
# category; GLOSSARY defines Pending ticket and points the two colliding words
# away from it. And the rule "each is said again where it is pinned" holds for
# this Ticket as for a human one: the sentence that keeps the Spec open hung
# under the `2` line alone and named three steps; it now stands in the step's
# lead paragraph, where `0` and `2` both read it, names step 0's section and
# the paragraph of step 9 that closes the Spec as well (the review called it
# 9.4; in SKILL.md's own numbering 9.4 is the lock's release and the closing
# is the paragraph after it), and each step says it in its own words.
has 'a Ticket under `# decision` is no execution Ticket while it is there' \
  'SKILL.md step 9 passes the check without counting a Ticket under # decision' "$SKILL"
has "a **Pending ticket** (GLOSSARY.md; \`# decision\` is only the section's name, as 票 #86 gave it: neither a map's Decision ticket nor the retired parking category)" \
  'SKILL.md step 9 says # decision is neither a Decision ticket nor the parking category' "$SKILL"
has 'it carries no `ready-for-agent` label, or one of `needs-info`, `needs-triage` and `wontfix` beside it — those three win' \
  'SKILL.md step 9 states the criterion of a Pending ticket, the three triage labels winning over ready-for-agent' "$SKILL"
has 'so nothing is dispatched for it and it is in no `# report` line' \
  'SKILL.md step 9 dispatches nothing for a Ticket under # decision and prints no report line for it' "$SKILL"
without 'it carries no `ready-for-agent` label, so nothing is dispatched for it and it is in no `# report` line' \
  'SKILL.md step 9 no longer makes the missing label the only reason a Ticket is under # decision' "$SKILL"
has 'The other five sections block nothing: a Ticket under `# waiting` waits for another Spec, a standalone issue, or a human' \
  'SKILL.md step 9 counts the decision section among those that block nothing' "$SKILL"
without 'The other four sections block nothing' 'SKILL.md step 9 no longer names four sections that block nothing' "$SKILL"
has "A Ticket blocked by one under \`# decision\` reports \`等人工\` as well — the same form, since it waits for that Ticket's triage" \
  'SKILL.md step 9 reports a Ticket behind one under # decision as waiting for a human' "$SKILL"
has 'the lines of `# decision` go in the report the same way, each under 要你做的' \
  'SKILL.md step 9 sends a Ticket under # decision to 要你做的' "$SKILL"
has 'the Ticket needs a person'"'"'s triage: one that carries `needs-info`, `needs-triage` or `wontfix` beside `ready-for-agent` needs that label taken off, one that carries no `ready-for-agent` needs the label back' \
  'SKILL.md step 9 says what triage a Ticket under # decision needs, for a labelled and an unlabelled one' "$SKILL"
# The sentence that keeps the Spec open stands in the lead paragraph of step 9,
# so both `0` and `2` read it; the `2` line points back to it. It names every
# step that keeps the Spec open for a human Ticket, the closing of the Spec in
# step 9 and step 0's section included.
has 'It waits for a human the way a `ready-for-human` Ticket does, whatever the exit code: every step that keeps the Spec open for a human Ticket (step 0'"'"'s "Tickets blocked by another Spec", step 7, step 9 where it closes the Spec, step 9.5, step 10) keeps it open for this one too' \
  'SKILL.md step 9 keeps the Spec open for a Ticket under # decision as for a human Ticket, on every exit' "$SKILL"
has 'keeps it open for this one too, and it is never a reason to park. Read it, never your own reading of the issues, and go by its exit code:' \
  'SKILL.md step 9 states that rule in its lead paragraph, above the exit lines' "$SKILL"
without 'step 7, step 9.5, step 10) keeps it open for this one too' \
  'SKILL.md step 9 no longer lists the steps that keep the Spec open without the one that closes the Spec' "$SKILL"
has '- `0`: go on below — with a Ticket under `# decision` as with a `ready-for-human` Ticket: the Spec stays open, as step 9 says where it closes the Spec and step 10 says, which is no reason to park.' \
  'SKILL.md step 9 says on its 0 line that a Ticket under # decision keeps the Spec open' "$SKILL"
has 'and it keeps the Spec open as the paragraph above says, on this exit as on `0`' \
  'SKILL.md step 9 says on its 2 line that a Ticket under # decision keeps the Spec open as on 0' "$SKILL"
# Exit 1 is retried, exit 3 is not: a Spec missing from the graph does not come
# back by waiting, and a keeper that resumed the Run would only find it missing.
has '- `1` (a query failed): step 1'"'"'s failure rule — wait 30 seconds and run it once more; if it fails again, park with category `transient`.' \
  'SKILL.md step 9 keeps the retry for a failed query' "$SKILL"
without '`1` (a query failed, or the graph has no such Spec)' \
  'SKILL.md step 9 no longer folds a missing Spec into the retried exit' "$SKILL"
has '- `3` (the graph has no such Spec: its issue is gone, or no longer carries the `## Problem Statement` heading)' \
  'SKILL.md step 9 has a line of its own for a Spec missing from the graph' "$SKILL"
has 'so run the check no second time and write no `transient`' \
  'SKILL.md step 9 runs the check no second time on exit 3' "$SKILL"
has 'Park with category `error` at once, the parking report' \
  'SKILL.md step 9 parks on exit 3 at once, with category error' "$SKILL"
# The frontier lists the same Tickets under the same heading; step 0 rule 3
# releases a Spec whose Tickets all wait for triage instead of landing it with
# nothing done; and the failure rule of step 1, where frontier.sh is run, keeps
# the two exits apart the same way.
has '`# decision` lists the Pending tickets (GLOSSARY.md: not a map'"'"'s Decision tickets) — those that carry no `ready-for-agent` label, or one of `needs-info`, `needs-triage`, `wontfix` beside it (never dispatch those either' \
  'SKILL.md step 1 names the decision section of the frontier and the criterion of a Pending ticket' "$SKILL"
without '`# decision` lists the tickets that carry no `ready-for-agent` label' \
  'SKILL.md step 1 no longer makes the missing label the only reason a ticket is under # decision' "$SKILL"
has 'a frontier that is empty while `# source` or `# decision` names a ticket is step 0'"'"'s rule 3' \
  'SKILL.md step 1 sends an empty frontier with a Ticket under # decision to rule 3' "$SKILL"
has 'The same for a Spec whose frontier is empty while `# decision` names a Ticket' \
  'SKILL.md step 0 rule 3 releases a Spec whose Tickets all wait for triage' "$SKILL"
has "Exit \`3\` alone is not retried: the graph has no such Spec, which waiting does not change — park with category \`error\` at once, as step 9's \`3\` line says" \
  'SKILL.md step 1 does not retry a missing Spec either' "$SKILL"

# The reports take the check's lines, in all four forms of what a Ticket waits
# for (审查 r3, 判断项 2: the fourth, 等搁置, was in the script's header and in
# MAINTAINING alone): the parking report's 现状 pastes # open and # report, and
# the landing report and the final report's 细节 carry the `剩余：` lines
# whatever the Ticket waits for, after a partial landing and after a parking
# alike. The final 结论 block stays at one line per item (审查 r3, 取舍 1 选 B):
# its 结果 line counts what is left, and a Ticket merged and left open — the
# one kind a person can act on — stays on the first screen, by its number,
# under 要你做的.
has '<when the Run parks on the landing check (step 9): every line of its `# open` and `# report` sections, as they are>' \
  'the parking report carries the lines of the landing check' "$SKILL"
has 'the `# report` lines of the landing check, as they are (`剩余：#<t> 等 #<spec>`, `剩余：#<t> 等 #<issue>`, `剩余：#<t> 等人工 #<t>` or `剩余：#<t> 等搁置 #<t>`, one line each; omit when it printed none)' \
  'the landing report carries the lines of the landing check, in all four forms' "$SKILL"
has 'Then a `## 结论` block of at most 5 lines, one per item' \
  'the final report keeps its 结论 block to one line per item' "$SKILL"
has "when the landing check's \`# report\` names Tickets, the line ends with \`剩余 N 张\`" \
  'the final report counts what is left on its 结果 line' "$SKILL"
has 'a Ticket that merged without being closed and is still open is one of them, named one by one (`#<t>`, close it) and never only counted' \
  'the final report names a Ticket merged and left open under 要你做的, one by one' "$SKILL"
has 'The `剩余：` lines themselves are never lines of this block' \
  'the final report keeps the report lines out of its 结论 block' "$SKILL"
has "under \`## 细节\`, the technical part below, which starts with the landing check's \`# report\` lines, as they are" \
  'the final report opens 细节 with the lines of the landing check' "$SKILL"
has "- **What is left**: the landing check's \`# report\` lines, as they are" \
  'the final report lists what is left under 细节' "$SKILL"
without "then the landing check's \`# report\` lines whenever a Ticket is still open" \
  'the final report no longer puts the report lines into its 结论 block' "$SKILL"
without 'partially landed with `剩余：#<t> 等 #<spec>`' \
  'the final report no longer names one form for what is left' "$SKILL"

# The vocabulary and the operating rules follow.
has '**Loose source ticket**:' 'GLOSSARY defines Loose source ticket' "$GLOSSARY"
has 'every Run does that without asking, `--auto-land` or not (2026-11-28, 票 #78)' \
  'GLOSSARY excludes the merger closing a merged Ticket from Unattended landing' "$GLOSSARY"
# A partial landing's lines are the script's four forms, here as in SKILL.md:
# the glossary is the vocabulary, so it may not list three of them.
has '`剩余：#<t> 等 #<spec>` for another Spec, `剩余：#<t> 等 #<issue>` for a standalone issue, `剩余：#<t> 等人工 #<t>` behind a human ticket, `剩余：#<t> 等搁置 #<t>` behind a shelved one' \
  'GLOSSARY lists all four forms of what is left after a partial landing' "$GLOSSARY"
without 'behind a human ticket.' \
  'GLOSSARY no longer ends the forms of a partial landing at the human Ticket' "$GLOSSARY"
has 'closing an execution Ticket as it merges (2026-11-28, 票 #78; allowed by the owner)' \
  'ai-agents guide states the exception for closing a merged Ticket' "$ROOT/docs/ai-agents.md"
has 'the merger exits 0 and closes nothing, and the session opens a `ready-for-human` follow-up Ticket and closes the original after' \
  'ai-agents guide excepts a Ticket the owner must accept by hand from closing as it merges' "$ROOT/docs/ai-agents.md"
has 'the merger exits 0 and closes nothing, and the session opens a `ready-for-human` follow-up Ticket and closes the original after' \
  'issue-tracker Close convention excepts a Ticket the owner must accept by hand' "$TRACKER_DOC"

# --- SKILL.md: the three reports carry the route table and the check lines (票 #47)

# The landing report: completion-report.sh with the run directory ends with
# what stage-dispatch.sh verify prints.
has 'completion-report.sh <主 checkout> --spec <n> --notify --run-dir <Spec Run root>' \
  'SKILL.md runs completion-report.sh with the run directory' "$SKILL"
has 'stage-dispatch.sh verify --run-dir <Spec Run root>' 'SKILL.md names the verify command for the reports' "$SKILL"
# The parking report's 现状 and the final report's 细节 paste that output instead
# of the two route lines of the old switches.
without '<the two route lines of "Report at the end">' 'the parking report no longer asks for the two route lines' "$SKILL"
without '**Route**, two lines written every time' 'the final report no longer asks for the two route lines' "$SKILL"
without 'names it in `projection.provider`' 'the session no longer reads the model off worker-show by hand' "$SKILL"
# What stays: the two machine-readable lines and the section keeper and the
# supervisor read.
has '停车类别：error' 'the parking report keeps its category line' "$SKILL"
has '可恢复时间：无' 'the parking report keeps its recovery-time line' "$SKILL"
has '### 需要你决定' 'the parking report keeps its decision section' "$SKILL"
has '### 现状' 'the parking report keeps its status section' "$SKILL"
# A mismatch is a warning that holds nothing back.
has 'never held back' 'SKILL.md says a model mismatch never holds back the landing' "$SKILL"

# --- a partial landing also covers tickets left to a human (票 #60, 规格 #58) ----

# A ready-for-human ticket is never dispatched (MAINTAINING 第 36 条), so a Spec
# whose open tickets are only those lands as a partial landing: the Spec stays
# open, nothing parks, and the report names them. The exception is stated once
# and echoed at each step that decides on it; each site is pinned so none can
# fall back to the Spec-only wording on its own.
# A Ticket under `# decision` is one of those tickets (票 #86 and its review
# r2): since r2 every pin below names the two together, so that no site can
# keep the human Ticket and drop the Pending one — step 7's gate, read to the
# letter, would otherwise hold a Run on a Ticket that waits for triage. The
# first site is step 0's "Tickets blocked by another Spec", which lists the
# kinds of Ticket left open and says how the report names them.
has 'or may be `ready-for-human` tickets, which are never dispatched' \
  'SKILL.md: a partial landing also covers ready-for-human tickets' "$SKILL"
has 'which wait for a human (`等人工票 #<t>`)' 'SKILL.md: the final report names the tickets left to a human' "$SKILL"
has 'or may be Pending tickets (待定票, GLOSSARY.md): open Tickets that wait for a person'"'"'s triage, which `frontier.sh` and `landing-check.sh` list under `# decision` and which are never dispatched either' \
  'SKILL.md step 0: a partial landing also covers Pending tickets, listed under # decision' "$SKILL"
has 'A Ticket under `# decision` waits for a human the same way: its line goes under 要你做的 as the landing check prints it, and a Ticket behind one reports `等人工 #<t>`' \
  'SKILL.md step 0: the final report names a Ticket under # decision and the chain behind it' "$SKILL"
has '(except those waiting for another Spec, a `ready-for-human` ticket or a Pending ticket under `# decision`, see "Tickets blocked by another Spec")' \
  'SKILL.md step 7 excepts the tickets left to a human and the Pending tickets' "$SKILL"
without '(except those waiting for another Spec or a `ready-for-human` ticket, see "Tickets blocked by another Spec")' \
  'SKILL.md step 7 no longer keeps its gate to a human Ticket alone' "$SKILL"
# The closing of the Spec in step 9 (the review's "9.4"): the sentence is
# pinned with the end of the closing paragraph before it, so it is read where
# it stands and not elsewhere in the step.
has 'may list it as needing a spec again. When tickets still wait for another Spec or for a human, or a Ticket is under `# decision` (a Pending ticket, waiting for a person'"'"'s triage), land what is done but keep the Spec' \
  'SKILL.md step 9 keeps the Spec open, where it closes it, for the tickets left to a human and for a Pending ticket' "$SKILL"
without 'may list it as needing a spec again. When tickets still wait for another Spec or for a human, land what is done' \
  'SKILL.md step 9 no longer closes the Spec over a Ticket under # decision' "$SKILL"
has 'unless tickets still wait for another Spec or for a human, or a Ticket is under `# decision` (a partial landing also runs this substep)' \
  'SKILL.md step 9.5 excepts the tickets left to a human and the Pending tickets' "$SKILL"
has '`waiting` when the Spec stays open with tickets waiting for another Spec or for a human, or with a Ticket under `# decision`' \
  'SKILL.md step 10 marks waiting for the tickets left to a human and for a Pending ticket' "$SKILL"
has '**Partial landing** (the Spec stays open only because tickets wait for another Spec or for a human, or a Ticket is under `# decision`' \
  'SKILL.md step 10 defines a partial landing for the tickets left to a human and for a Pending ticket' "$SKILL"
has 'while the rest wait for another Spec or are `ready-for-human` tickets' \
  'GLOSSARY: partial landing covers ready-for-human tickets' "$GLOSSARY"
# The form of that line is the landing check's (票 #78, which landed on main
# first): its `# report` lines say 等人工 #<t> behind a human ticket, and the
# entry lists all four forms, so the pin names the form the script prints.
has '`剩余：#<t> 等人工 #<t>` behind a human ticket' 'GLOSSARY: the landing report names the tickets left to a human' "$GLOSSARY"

# --- the vocabulary of 票 #86 (review r2): Pending ticket, and the two entries that lacked the labels ---

# `# decision` is the name 票 #86 gave a section; the word already named a map's
# Decision ticket and, retired, a parking category. GLOSSARY defines the Ticket
# by a name of its own and points both colliding words away from it, and the
# Frontier and Partial landing entries, which said nothing of labels, now say
# which Tickets stay out of the Frontier and what a partial landing does with a
# Pending ticket: it stays with its Spec, is listed under `# decision`, and is
# in no `# report` line of its own.
has '**Pending ticket (待定票)**:' 'GLOSSARY defines Pending ticket' "$GLOSSARY"
has 'it carries no `ready-for-agent` label, or one of `needs-info`, `needs-triage` or `wontfix` beside it — those three win' \
  'GLOSSARY: a Pending ticket is read off its labels, the three triage labels winning' "$GLOSSARY"
has 'list it under `# decision` with `（待定）`, dispatch nothing for it and let no landing wait for it' \
  'GLOSSARY: a Pending ticket is listed under # decision, never dispatched, holding no landing back' "$GLOSSARY"
has 'It stays with its Spec — a Partial landing while it does — gets no `# report` line of its own, and its line goes under 要你做的 of the report' \
  'GLOSSARY: a Pending ticket stays with its Spec and is in no # report line' "$GLOSSARY"
has '_Avoid_: Decision ticket (a map'"'"'s child issue whose resolution is a decision; `# decision` is only the section'"'"'s name, the one 票 #86 gave it), 决策票, parking category `decision` (retired: a trade-off is decided in step 8, never parked on)' \
  'GLOSSARY: the Pending ticket entry tells off the Decision ticket and the retired parking category' "$GLOSSARY"
has '_Avoid_: map ticket (that is an implementation child), Pending ticket (that is a Ticket of a Spec waiting for a person'"'"'s triage; the two share only the word `decision`)' \
  'GLOSSARY: the Decision ticket entry tells off the Pending ticket' "$GLOSSARY"
has 'A Ticket is in it only as an execution Ticket released to agents — it carries `ready-for-agent` and none of `needs-info`, `needs-triage`, `wontfix` (票 #86)' \
  'GLOSSARY: the Frontier states the label criterion' "$GLOSSARY"
has 'a Pending ticket stays with its Spec, `scripts/frontier.sh` lists it under `# decision`, and it is in no `# report` line' \
  'GLOSSARY: the Frontier keeps a Pending ticket out and says where it is listed' "$GLOSSARY"
has 'or are Pending tickets, which wait for a person'"'"'s triage (票 #86)' \
  'GLOSSARY: a partial landing also covers Pending tickets' "$GLOSSARY"
has 'A Pending ticket is not in those lines: it stays with the Spec, the landing check lists it under `# decision`, and the report carries its line under 要你做的, as for a human ticket' \
  'GLOSSARY: a Partial landing keeps a Pending ticket with the Spec and out of the # report lines' "$GLOSSARY"

# --- Brief hygiene (票 #60, 规格 #58; MAINTAINING 第 22 条) -----------------------

# The sentence find-next/SKILL.md's 推进模式导言 carries, now in the rule that
# writes a Brief: no vague path to a file outside the repo, and the templates'
# 环境约束 section is the worker-side half of it.
has '**Brief 卫生**：往 Brief 里引用仓库外的文件' 'SKILL.md: Brief hygiene before naming a file outside the repo' "$SKILL"
has '「环境约束（找文件与子进程）」一节是 worker 侧的对应约束' 'SKILL.md: the templates 环境约束 section is the worker-side rule' "$SKILL"

# --- the spec session parks only when it truly cannot go on (票 #70, 规格 #58) ---

# Step 8: an item under 需要人取舍 is decided, never parked on. A usable
# recommendation is applied; 可自动采纳：否 and 推荐：无 take the reversibility
# rule, a recommendation that is reversible and not outward-facing first; only
# an item that needs the owner's identity, credentials or physical action (auth)
# or lists no reversible option (error) parks; an option that loosens a safety
# boundary is recorded under 未执行的放宽项 and never taken. The two marks stay
# the reviewer's wording, so the pins name the outcomes, not the marks.
has 'never parks the Run for being a trade-off' 'SKILL.md step 8 never parks on a trade-off' "$SKILL"
has 'pick a reversible option by 「可逆性高 > 改动面小 > 与现有 ADR 一致」' \
  'SKILL.md step 8 decides an item without a usable recommendation by the reversibility rule' "$SKILL"
has 'preferring the reviewer' 'SKILL.md step 8 prefers a recommendation that is reversible and not outward-facing' "$SKILL"
has 'an action that needs the owner'\''s identity, credentials or physical action (a first login, a payment, a verification code) parks with category `auth`' \
  'SKILL.md step 8 parks an item that needs the owner identity, credentials or physical action as auth' "$SKILL"
has 'never invent an option' 'SKILL.md step 8 parks an item with no reversible option instead of inventing one' "$SKILL"
# The loosening bullet of step 8 is pinned as its whole sentence: the string
# 「未执行的放宽项」 alone appears on five lines of SKILL.md (eight times), so a
# pin on it alone stayed green with this bullet gone (规格 #58 复审 Standards
# 判断项 8).
has 'An option that loosens a safety boundary is never taken, whatever the rule above would pick: record it under 「未执行的放宽项」 in the landing report and decide among the remaining options as above.' \
  'SKILL.md records a loosening option as not executed' "$SKILL"
without 'Park only for an item that is marked `可自动采纳：否`' 'SKILL.md step 8 no longer parks on 可自动采纳：否' "$SKILL"
# The category table is down to quota / transient / auth / error, the same four
# in the machine-readable line, the table and the keeper bullet; auth covers an
# action that needs the owner's identity, credentials or physical action (r3:
# an item whose options all need the owner's hands parks as auth); the two
# cases that had no category now have one (the landing lock after 2 hours →
# transient, opus-review exits other than 2 / 3 / 4 → error), and every
# non-zero opus-review exit names its category (test-opus-review.sh pins the
# whole sentence in SKILL.md and in find-next/SKILL.md alike).
has '停车类别：quota|transient|auth|error' 'the parking category line names the four categories left' "$SKILL"
without '停车类别：quota|transient|decision|error|other' 'the parking category line no longer names decision or other' "$SKILL"
has '| `auth` | 需要本人身份、凭据或物理动作的操作：首次登录授权、付款、验证码；真机插拔这类只有本人动手才做得出的物理动作 | `无` |' \
  'the parking category table has the auth row' "$SKILL"
without '需要本人身份或凭据的操作' 'the auth row no longer leaves out a physical action' "$SKILL"
has '唯一增量复审后仍有正确性问题、护栏违反' 'the error row names a correctness problem left after the one incremental re-review and a guardrail violation' "$SKILL"
has '`opus-review.sh` 非 0 退出且不是 2 / 3 / 4' 'the error row names the opus-review exits' "$SKILL"
# 规格 #320 票 #322（自动拍板 2026-12-14，可推翻）: the 3-round review cap became
# the one-round review rule — one first review, then at most one triggered
# incremental re-review that sees only the diff since the last reviewed tip
# (`scripts/opus-review.sh --kind code --input <上次审过的 tip>`, the tip recorded
# before the fix role was dispatched); the full-Spec and the conflict/re-bump
# streams count by the same rule, judgment-type reviews stay out of the count,
# and after that re-review only mechanical leftovers land (one more
# mechanical-only fix role) while any correctness leftover parks with category
# `error`; the conflict flow no longer asks the user about another review.
has 'The review is one round, and at most one incremental re-review may follow it' \
  'SKILL.md step 8 names the one-round review rule' "$SKILL"
has 'the full-Spec stream and the conflict/re-bump stream count by this same rule' \
  'SKILL.md step 8 counts both review streams by the same rule' "$SKILL"
has 'exactly one incremental re-review runs, of the incremental diff since the last reviewed tip only (`scripts/opus-review.sh --kind code --input <上次审过的 tip>`' \
  'SKILL.md step 8 reviews only the diff after the last reviewed tip' "$SKILL"
has 'judgment-type reviews (Flash mode'\''s same-fixed-point re-review, `--kind diagnose`, the fix review after resuming from a park) do not count into this' \
  'SKILL.md step 8 keeps judgment-type reviews out of the count' "$SKILL"
has 'one more fix role does the mechanical fixes only, land anyway and list them as known leftovers in the landing report; any correctness problem → park with category `error`' \
  'SKILL.md step 8 pins the endpoint rule after the incremental re-review' "$SKILL"
without 'capped at 3 rounds per Run' 'SKILL.md step 8 no longer caps the loop at 3 rounds' "$SKILL"
without 'after three review rounds' 'SKILL.md no longer names three review rounds' "$SKILL"
has 'no separate question to the user about whether it needs another review' \
  'SKILL.md conflict flow counts into the same rule instead of asking the user' "$SKILL"
has 'one `REVIEW_MODEL` review of the re-bump commits and the conflict resolution together, never one per round, under the step-8 one-round review rule' \
  'SKILL.md main merge counts the conflict stream by the same rule' "$SKILL"
has 'after the one incremental re-review, at most one more mechanical fix round can land' \
  'SKILL.md error auto-round allows only one more mechanical fix round' "$SKILL"
has 'a correctness problem still open after the one incremental re-review' \
  'SKILL.md Park names a correctness problem open after the one incremental re-review' "$SKILL"
has 'a correctness problem left after the one incremental re-review' \
  'GLOSSARY: the Parking report error cases follow the one-round review rule' "$GLOSSARY"
has '`auth` and `error` still need a human' 'keeper resumes only quota and transient' "$SKILL"
without '`decision`, `error` and `other` still need a human' 'the keeper sentence no longer names decision or other' "$SKILL"
has '- `auth` / `error` parks are only notified, once per report' 'the keeper section lists auth among the notified-only parks' "$SKILL"
has 'after 2 hours, park with category `transient`' 'the landing lock wait parks as transient' "$SKILL"
OPUS_REVIEW_EXIT_SENTENCE='退出码为 3（额度或 429）时按 quota 停车，2（认证失败）按 auth 停车，4 按 transient 停车，其余非 0 退出码按 error 停车并说明'
has "$OPUS_REVIEW_EXIT_SENTENCE" 'SKILL.md names the category of every non-zero opus-review exit' "$SKILL"
# Flash mode: the flash session still picks nothing itself; an item without a
# usable mark goes to one more Opus review instead of parking the Run.
without 'parks the Run, and its parking report' 'flash Stopping no longer parks on 可自动采纳：否' "$SKILL"
has 'only an item that review marks as needing the owner' 'flash Stopping parks only what the Opus review marks as auth' "$SKILL"
# 规格 #58 review fix r3 (trade-off 2 = A): auth covers a physical action, and
# Flash mode's Stopping picks no option that needs the owner's own hands — the
# second fix had written that exclusion into Unattended landing only, so under
# flash an option the Run could not carry out could still be picked.
has 'only an item that review marks as needing the owner'\''s identity, credentials or physical action parks, with category `auth`' \
  'flash Stopping parks what needs identity, credentials or physical action as auth' "$SKILL"
has 'an option that needs the owner'\''s own hands (a physical action the Run cannot carry out) is not picked here either, whatever that review recommends' \
  'flash Stopping picks no option that needs the owner'\''s own hands' "$SKILL"
# The hooks' reasons and the hooks README say the same (MAINTAINING 第 39 条).
has '`可自动采纳：否` 或 `推荐：无` 的按可逆性规则自选一个可逆选项并写理由' 'hooks README rule B names the reversibility rule' "$HOOKS"
has '（停车类别 `auth`）、或列出的选项里没有可逆的（停车类别 `error`）' 'hooks README rule B names the two categories that still park' "$HOOKS"
# r3: rule B says what parks as auth with the category table's wording; the
# hooks' own reason sentences are pinned by their two test files.
has '只有需要本人身份、凭据或物理动作（停车类别 `auth`）、或列出的选项里没有可逆的（停车类别 `error`）' \
  'hooks README rule B names identity, credentials or physical action as what parks as auth' "$HOOKS"
has '(`auth`: an operation that needs the owner'\''s identity, credentials or physical action;' \
  'GLOSSARY: the Parking report entry defines auth with a physical action' "$GLOSSARY"

# --- find-next 推进模式：the question round became a decision round (票 #69, 规格 #58) ---

# Step 6 no longer asks: each item is decided by the worker's recommendation, a
# missing one by the reversibility rule, and the two kinds of item left to the
# human (a personal identity, credential or physical action; a subjective
# reaction) go to the wrap-up's 要你做. The message is a report with a reversal
# recipe, the reply prompt is gone, and the three-round cap — a protection for
# the human being asked — went with it. The user's own entries (都同意 / 展开 /
# 先到这) stay.
has '6. **一轮拍板（自动、可推翻；没有要拍的就跳过）**' 'find-next step 6 is a decision round' "$FIND_NEXT"
has '**每条按 worker 给出的推荐答案自动采纳，不等用户回答**' 'find-next step 6 adopts each recommendation without waiting' "$FIND_NEXT"
has '按「可逆性高 > 改动面小 > 与现有 ADR 一致」自选一个' 'find-next step 6 settles a missing recommendation by reversibility' "$FIND_NEXT"
has '**要本人身份、凭据或物理动作**（task 票 `## 需要本人做的`），做不了；**要主观反应**（prototype 的反应题），agent 替不了' \
  'find-next step 6 names the two reasons for not deciding' "$FIND_NEXT"
has '列出的选项里没有可逆的，那一条不拍板' 'find-next step 6 invents no option when none is reversible' "$FIND_NEXT"
has '`可自动采纳：是` 且有推荐的按推荐；`可自动采纳：否` 或 `推荐：无` 的按上面的可逆性规则自选' \
  'find-next step 6 routes draft-review items the way the Spec session does' "$FIND_NEXT"
has '推进器 · <仓库名> · 已自动拍板 <N> 条（可推翻）' 'find-next step 6 titles the message as decisions taken' "$FIND_NEXT"
has '要推翻就回「推翻 #<票号> <条目> 改选 <X>」' 'find-next step 6 ends with the reversal recipe' "$FIND_NEXT"
has '用户没说就不等' 'find-next step 6 does not wait for a reply' "$FIND_NEXT"
has '对某条回「展开」时，当前会话就地对那张票调用 grilling 和 domain-modeling 技能' 'find-next step 6 keeps 展开 as the in-place grilling entry' "$FIND_NEXT"
has '回「先到这」时按第 7 步立即收尾' 'find-next step 6 keeps 先到这 as the early hand-off' "$FIND_NEXT"
has '拍完不等回复，直接做第 7 步' 'find-next step 6 goes straight on to the write-back' "$FIND_NEXT"
without '单次运行累计最多问用户 3 轮' 'find-next step 6 no longer caps the rounds' "$FIND_NEXT"
without '请回复「都同意」' 'find-next step 6 no longer asks for a reply' "$FIND_NEXT"
without '需要拍板 <N> 条' 'find-next step 6 no longer titles the message as questions' "$FIND_NEXT"
without '有问题就一轮问用户' 'find-next usage no longer describes a question round' "$FIND_NEXT"
without '并入本轮最后一个问题问用户' 'find-next usage no longer asks for the worker cap' "$FIND_NEXT"

# 繁殖闸门 (规格 #320 票 #321): a decision ticket that a review or an architecture
# investigation raised and that proposes a new mechanism, a deepening or a
# refactor no longer auto-decides — it stops for the human. The gate runs for
# this skill's own repository only, judged the way release.sh tells its own
# repository from a managed one (the SKILL_ROOT == REPO_ROOT real-path
# comparison); the user's own tickets and mechanical fixes stay fully automatic.
has '先过繁殖闸门：审查或架构调查提出的「新机制、加深、重构」类决策票不自动拍板、停给人' \
  'find-next step 6 stops review-raised new-mechanism/deepening/refactor decision tickets at the gate' "$FIND_NEXT"
has '只对本仓库生效——判法沿用 `scripts/release.sh` 区分本仓库与被管仓库的 `SKILL_ROOT == REPO_ROOT` 真实路径比较，被管仓库不设闸门' \
  'find-next step 6 names the gate own-repository-only judgment (release.sh real-path comparison)' "$FIND_NEXT"
has '用户提出的票与机械修复照常全自动' \
  'find-next step 6 keeps user-raised tickets and mechanical fixes fully automatic' "$FIND_NEXT"
has '不拍板的条目分三种理由写' 'find-next step 6 names three reasons for not deciding' "$FIND_NEXT"
has '**繁殖闸门**（审查或架构调查提出的新机制、加深、重构类决策票），停给人' \
  'find-next step 6 adds the gate as a not-decided reason' "$FIND_NEXT"
# 规格 #320 审查修复 r2 (取舍 1 = A + Standards 1): the gate template line gets
# 推荐 A back, and the pin stops being a bare substring: it is now a fixed
# whole-line match, so the leading three-space indent is anchored at the line
# start and both ends of the line are pinned (the SKILL.md step 8 hands-on pin
# does the same job with a ^-anchored pattern).
if grep -Fxq -- '   - #<票号> <决策票名>：<新机制/加深/重构一句话>；选项 A：<选项一句 + 代价>、B：<选项一句 + 代价>，推荐 A；未拍板，回「#<票号> 选 <X>」才定 — 繁殖闸门（新机制、加深、重构）' "$FIND_NEXT" 2>/dev/null; then
  ok 'find-next step 6 reports a gate-stopped item with options, recommendation and reply recipe (pinned from line start, indent included)'
else
  bad 'find-next step 6 reports a gate-stopped item with options, recommendation and reply recipe (pinned from line start, indent included)' \
    "no line equals the gate-stopped template item in ${FIND_NEXT#$ROOT/}"
fi

# 规格 #320 审查修复 r1 (取舍 2 = B): the "only you can do" sentences of the
# intro and step 3, the wrap-up enumeration of step 11 and README's closed list
# now carry the gate-stopped tickets alongside (docs/ai-agents.md and the two
# setup guides describe managed repositories, where no gate exists, and stay as
# they are). The r2 fix (取舍 3 = A) adds the same gate exception to the two
# copies of this enumeration in the decision Brief template, and leaves three
# places alone: brief-loose.md's copies — a loose ticket's single decision is
# not a Decision ticket, outside the gate's literal scope — and the dated
# historical notes at ADR 0001:18 and ADR 0004:10, which predate the fix point
# and already point back at MAINTAINING 第 59 条's 2026-12-14 note, the one
# that carries the gate.
has '只有需要本人身份、凭据、物理动作或主观反应，以及本仓库命中繁殖闸门的决策票（第 6 步）的才留给用户' \
  'find-next intro keeps the gate-stopped tickets with the human' "$FIND_NEXT"
has '只有需要本人身份、凭据或物理动作，以及本仓库命中繁殖闸门的决策票（第 6 步）的才不拍板、列入「要你做」' \
  'find-next step 3 keeps the gate-stopped tickets out of the round' "$FIND_NEXT"
has '以及没有可逆选项、没发布的草稿组、命中繁殖闸门的决策票' \
  'find-next step 11 lists the gate-stopped tickets in 要你做' "$FIND_NEXT"
has 'breed gate of `find-next/SKILL.md` step 6' \
  'README notes this skill repository adds the breed gate' "$ROOT/README.md"

# Step 7 writes the decisions back the way a human's answers used to be written,
# marked as an auto-decision; stale and orphan claims are released on the
# recommendation, a loose ticket's map is built on the draft, and the 再想想
# branch is gone. Step 8's re-scan decides new items the same way, with no cap.
has '7. **应用拍板、迷雾毕业与散票分流**' 'find-next step 7 applies the decisions' "$FIND_NEXT"
has '出处标「（推进器自动拍板 <日期>，可推翻）」' 'find-next step 7 marks the write-back as an auto-decision' "$FIND_NEXT"
has '`staleClaims`、`orphanClaims` 按推荐自动取消认领' 'find-next step 7 releases stale and orphan claims on the recommendation' "$FIND_NEXT"
has '散票分流「该开地图」按草案自动拍板后' 'find-next step 7 builds a loose ticket map on the draft' "$FIND_NEXT"
# 规格 #320 审查修复 r1 (取舍 1 = A): a gate-stopped ticket gets no Resolution
# when raised; the owner's "回 #<票号> 选 <X>" answer is written back the way a
# human decision is, cited as the owner's answer, never as an auto-decision.
has '繁殖闸门停给人的决策票不写 Resolution；用户回「#<票号> 选 <X>」后，照人工拍板的写法把该答案写进 Resolution 评论、关票、更新地图（出处注明是 owner 的回答，不标自动拍板）' \
  'find-next step 7 writes a gate-stopped ticket back from the owner reply' "$FIND_NEXT"
has '没有可逆选项、没拍板的组不发布' 'find-next step 7 does not publish a group with no reversible option' "$FIND_NEXT"
has '`unresolved` 已在拍板轮处理并写回的组随后发布' 'find-next step 9 publishes a group after its decisions are written back' "$FIND_NEXT"
has '脚本按第 6 步拍板的全机 worker 上限传入' 'find-next step 10 passes the decided worker cap' "$FIND_NEXT"
without '只有用户同意才取消认领' 'find-next step 7 no longer waits for consent to release a claim' "$FIND_NEXT"
without '（owner <日期> 推进器确认）' 'find-next step 7 no longer cites a human confirmation' "$FIND_NEXT"
without '再想想' 'find-next no longer has the 再想想 branch' "$FIND_NEXT"
without '并继续遵守单次 3 轮上限' 'find-next step 8 no longer names the three-round cap' "$FIND_NEXT"

# 规格 #320 审查修复 r2 (取舍 3 = A): the decision Brief template's two copies
# of the "only identity, credentials or a physical action" closed enumeration
# gain the gate exception, so the template stops telling this repository's
# gate-stopped tickets they would be auto-decided. brief-loose.md and the two
# dated ADR notes stay untouched — the reasons sit with the 取舍 2 = B group
# above. The goal paragraph's note wraps onto a line of its own, so its pin is
# anchored at both ends (the step 8 hands-on pin's line-start anchoring): a
# plain substring would also match requirement 5's inline copy.
if grep -Eq '^（本技能仓库里命中繁殖闸门的决策票除外，见 find-next SKILL\.md 推进模式第 6 步）$' "$BRIEF_DECISION" 2>/dev/null; then
  ok 'decision Brief goal paragraph carries the breed-gate exception (pinned whole-line)'
else
  bad 'decision Brief goal paragraph carries the breed-gate exception (pinned whole-line)' \
    "no line is exactly the gate exception note in ${BRIEF_DECISION#$ROOT/}"
fi
has '物理动作的（本技能仓库里命中繁殖闸门的决策票除外，见 find-next SKILL.md 推进模式第 6 步）才写成需要人做的清单。不把安全' \
  'decision Brief requirement 5 carries the breed-gate exception' "$BRIEF_DECISION"

# Steps 3 and 4: a decision ticket with a recommendation goes to the round instead
# of waiting for the human. A task ticket's human-checklist.md is read by its two
# #68 sections: 需要本人做的 is left to the human, 运维步骤 is find-next's first
# writable dispatch and follows the Ops tickets codex backend — no --read-only,
# --mcp ssh-manager for a remote server, the guardrails copied verbatim, only the
# Brief's scope, the result written back to the task ticket's Resolution. A
# prototype's reaction is not decided. A loosening ticket is triaged as a single
# decision whose outcome is never the loosening itself. (2026-11-28, the second
# review fix of 规格 #58: that dispatch follows codex-worker.sh's own writable
# form, since the root SKILL.md's Ops tickets section names no codex backend any
# more — 规格 #26 left only the dispatch module's --mcp-config there — and the
# worker it starts is a worker, not an "implementer": GLOSSARY's implementing
# roles are Orca workers only. Same wording in brief-task.md.)
has '3. **决策、迷雾、task 与 prototype 票（worker 准备，一轮拍板）**' 'find-next step 3 feeds the decision round' "$FIND_NEXT"
has '决策题带推荐就进第 6 步拍板轮：按推荐写 Resolution 评论、关票、更新地图，标「自动拍板（可推翻）」' \
  'find-next step 3 sends a decision ticket with a recommendation to the round' "$FIND_NEXT"
has '我按它的固定两节读：`## 需要本人做的`' 'find-next step 3 reads the human-only section by name' "$FIND_NEXT"
has '`## 运维步骤（带护栏，主会话派实现者执行）`（每步含执行方式' 'find-next step 3 reads the ops-steps section by name' "$FIND_NEXT"
has '**运维步骤的非只读派发**（find-next 的第一种非只读派发' 'find-next step 3 names the ops dispatch as its first writable one' "$FIND_NEXT"
has '沿用 `codex-worker.sh` 的写法' 'find-next step 3 follows the codex-worker.sh convention' "$FIND_NEXT"
has '--run-dir <运行目录>/task-<票号>/ops --time-limit 2400 --idle-timeout 600' 'find-next step 3 dispatches the ops worker without --read-only' "$FIND_NEXT"
has '的步骤必传 `--mcp ssh-manager`' 'find-next step 3 passes ssh-manager MCP for remote steps' "$FIND_NEXT"
has '以及**原文照抄**的护栏，只允许改 Brief 写明的范围' 'find-next step 3 copies the guardrails verbatim into the Brief' "$FIND_NEXT"
has '实现者要越出护栏或验收达不到时只报告、不硬推' 'find-next step 3 keeps the ops worker inside the guardrails' "$FIND_NEXT"
has '该步标了放宽项的不执行、只记录（写进该 task 票的 Resolution 与收尾的「未执行的放宽项」），不替用户决定放宽' \
  'find-next step 3 records a loosening item instead of loosening' "$FIND_NEXT"
has 'prototype 的反应题要的是用户的主观反应，agent 替不了：不拍板' 'find-next step 3 does not decide a prototype reaction' "$FIND_NEXT"
has '决策题带推荐就进拍板轮，没有推荐或推荐不明确的按第 6 步的可逆性规则自选' \
  'find-next step 4 sends a loose ticket decision to the round' "$FIND_NEXT"
has '同样分流为「单个决策」进拍板轮，结论不得是直接放宽，最多是「改写方案避免放宽」' \
  'find-next step 4 routes a loosening ticket as a single decision' "$FIND_NEXT"
without 'worker 准备，一轮问用户' 'find-next step 3 no longer names a question round' "$FIND_NEXT"
without '决策题仍是 HITL' 'find-next step 4 no longer holds a decision for the user' "$FIND_NEXT"
without 'grilling 是 HITL' 'find-next step 3 no longer holds grilling for the user' "$FIND_NEXT"
without '人工清单放进第 6 步那一轮' 'find-next step 3 no longer puts the human list in a question round' "$FIND_NEXT"
without '其他三类仍按第 6 步问用户后处理' 'find-next step 4 no longer asks about the other three classes' "$FIND_NEXT"

# The wrap-up lists every auto-decision of the round with its reversal recipe and
# the items left to the human; the supervisor decides a parked Spec's recommended
# items itself (a 拍板 comment marked 总控自动拍板, then --only) for every park but
# one kind, asks only for auth, and ALL_DONE lists every auto-decision of the
# supervision. The error handling no longer asks the user to choose between
# waiting and stopping, and no longer names the three-round cap.
has '完成度结论之下列「**本轮自动拍板**」' 'find-next step 11 lists the round auto-decisions' "$FIND_NEXT"
has '逐条带推翻回法「推翻 #<票号> <条目> 改选 <X>」' 'find-next step 11 gives each auto-decision its reversal recipe' "$FIND_NEXT"
has '再列「**要你做**」：没拍板的本人事项' 'find-next step 11 lists the undecided human items' "$FIND_NEXT"
has '「<条目>：选 <X>（总控自动拍板 <日期>，可推翻）」' 'the supervisor writes its own 拍板 comment for recommended items' "$FIND_NEXT"

# --- the supervisor gets one error auto-round, then leaves it to the user
# (规格 #58 审查做错 4；2026-12-06 #193/#197 改为一轮上限) ---

# The category table says a human must act first on auth and error. An error
# park used to be relayed to the user without any supervisor decision; since
# 2026-12-06 (#193/#197) the supervisor gets one auto-round per Spec when every
# item carries a reversible, non-external recommendation that loosens no safety
# boundary and the Spec never had such a round. The one-round cap is what keeps
# the old park → decide → resume → re-review → park loop from running on; a
# second error park, or an item without such a recommendation, still goes to the
# user. quota / transient and legacy reports keep the old rule; auth alone asks
# the user.
has '停车类别是 `error` 时，若每个条目都带推荐、推荐可逆、不对外、不放宽安全边界' \
  'the supervisor auto-decides only a fully reversible error park' "$FIND_NEXT"
has '且该规格此前没有过「总控 error 加轮」' 'the supervisor error auto-round is once per Spec' "$FIND_NEXT"
has '逐条「<条目>：选 <X>（总控自动拍板 <日期>，error 加一轮，可推翻）」' \
  'the error auto-round writes its own 拍板 comment' "$FIND_NEXT"
has '一次上限把「停车 → 拍板 → 恢复 → 再审 → 再停」的循环截断在一轮' \
  'the one-round cap truncates the park loop' "$FIND_NEXT"
has '该规格已经用过一次 error 加轮后再次 error 停车' 'a second error park still goes to the user' "$FIND_NEXT"
has '只汇报，不写 `## 拍板`、不运行 `--only`' 'the supervisor relays the error parks it may not round' "$FIND_NEXT"
has '`quota` / `transient` 和旧格式报告（类别行写的是已退役的 `decision` / `other`，或没有类别行）' \
  'the supervisor still decides quota, transient and legacy parks' "$FIND_NEXT"
has '问用户的只有停车类别 `auth`' 'the supervisor asks the user only for auth' "$FIND_NEXT"
without '只有条目需要本人身份或凭据（停车类别 `auth`）才问用户' \
  'the supervisor rule no longer reads as if auth were the only park left to the user' "$FIND_NEXT"
has '`error` 停车的待决条目（仅限不满足 error 加一轮条件或已加过轮的）' \
  'the SUMMARY line counts only the error parks left to the user' "$FIND_NEXT"
has '不得不再加一轮的 `error` 停车的规格' 'ALL_DONE lists the error-parked Specs left to the user' "$FIND_NEXT"
without 'An `error` park is never decided or restarted by the supervisor' \
  'SKILL.md no longer refuses every error park' "$SKILL"
has 'at most one supervisor auto-round per Spec' 'SKILL.md allows one supervisor error auto-round' "$SKILL"
has 'including its one `error` auto-round' 'SKILL.md counts the supervisor error round as authorised' "$SKILL"
without 'it never decides or resumes an `error` park' \
  'GLOSSARY: the Parking report entry no longer refuses every error park' "$GLOSSARY"
has 'it gives an `error` park at most one auto-round per Spec' \
  'GLOSSARY: the Parking report entry allows one supervisor error round' "$GLOSSARY"
without 'never for a parking category of `error`' \
  'GLOSSARY: the Supervisor entry no longer refuses every error park' "$GLOSSARY"
has 'for an `error` park at most once per Spec' 'GLOSSARY: the Supervisor entry allows one error round' "$GLOSSARY"
has '已自动拍板 w · 要你做 v' 'the SUMMARY line counts auto-decisions and human to-dos' "$FIND_NEXT"
has '命中第 6 步繁殖闸门的条目——审查或架构调查提出的新机制、加深、重构类决策票' \
  'the SUMMARY line counts the gate-stopped items in 要你做 (规格 #320 票 #321)' "$FIND_NEXT"
has '集中列出本次总控期间的全部自动拍板' 'ALL_DONE lists every auto-decision of the supervision' "$FIND_NEXT"
has '或拍的是决策票、地图条目（迷雾毕业、散票建地图）和散票分流时' 'the reversal recipe reaches decision tickets, map entries and loose tickets' "$FIND_NEXT"
# 规格 #320 审查修复 r2 (取舍 2 = A): the supervisor's interruption item gives
# the gate-stopped decision ticket's reply its own route — through step 7's
# write-back, not through the 推翻 recipe above, which presupposes an
# auto-decision to reverse; what the answer unlocks advances with the next
# /find-next --batch run.
has '回闸门停给人的决策票的「#<票号> 选 <X>」时，照推进模式第 7 步的承接句写回；它解锁的对象由下一次 `/find-next --batch` 推进' \
  'the supervisor interruption item routes a gate-stopped reply through the step 7 write-back' "$FIND_NEXT"
without '待你拍板 w' 'the SUMMARY line no longer counts items waiting for the user' "$FIND_NEXT"
without '按推进模式第 6 步的问题轮格式问用户' 'the supervisor no longer asks the parked items' "$FIND_NEXT"
without '因 3 轮问询上限' 'the wrap-up no longer names the three-round cap' "$FIND_NEXT"
without '已问满 3 轮' 'the error handling no longer names the three-round cap' "$FIND_NEXT"
without '问是等还是停止' 'the error handling no longer asks the user to choose' "$FIND_NEXT"

# --- the session idle cap, the same-turn supervisor hand-over and the
# first-screen 要你做 (2026-12-06 #193/#197) ---
#
# A turn that ended with no wake-up left the supervisor idle for over an hour;
# Orca's orchestration message was then blocked by the external gate. The skills
# now keep every in-flight turn within 3000 seconds: background Bash only (never
# nohup), the monitor at --max 3000 with a 3600000 ms timeout, a 3000-second
# ScheduleWakeup fallback, and advance mode enters the supervisor in the same
# turn. When the user must act, the first screen carries only 要你做 and one
# notification goes out.
GRILL_FEATURE=$ROOT/grill-feature/SKILL.md
GRILL_MAP=$ROOT/grill-map/SKILL.md
MAINTAINING=$ROOT/MAINTAINING.md

has '会话空闲上限（不变量）' 'find-next advance states the session idle cap' "$FIND_NEXT"
has '禁止用 `nohup … &` 脱离会话' 'find-next advance forbids nohup detaching the wait' "$FIND_NEXT"
has '等待上限 ≤3000 秒，到点退出后重挂' 'find-next advance caps every wait at 3000 seconds' "$FIND_NEXT"
has '提示缓存 1 小时 TTL' 'find-next advance gives the cache-TTL reason' "$FIND_NEXT"
has '闲置 ≥62 分钟' 'find-next advance names the external gate reason' "$FIND_NEXT"
has 'worker 的 `--time-limit` 加 600 超过 3000 秒的' 'find-next sets a fallback for long worker waits' "$FIND_NEXT"
has '--interval 300 --max 3000' 'find-next supervisor caps watch-specs at 3000 seconds' "$FIND_NEXT"
has '`timeout` 3600000' 'find-next supervisor gives the monitor its 3600000 ms timeout' "$FIND_NEXT"
has '每个回合结束前另设一个 3000 秒的 ScheduleWakeup 兜底' 'find-next supervisor sets a 3000-second fallback' "$FIND_NEXT"
has '检查第 2 步的监控是否还在（没在就重挂）' 'the fallback checks and re-arms the monitor' "$FIND_NEXT"
has '必须在同一回合里实际执行总控第 1、2 步（拿锁、挂监控）并设 3000 秒兜底唤醒' \
  'find-next step 11 enters the supervisor in the same turn' "$FIND_NEXT"
without '--max 6600' 'find-next supervisor no longer uses the 6600-second cap' "$FIND_NEXT"
without '不要用 ScheduleWakeup' 'find-next supervisor no longer forbids ScheduleWakeup' "$FIND_NEXT"

has '**要你做优先（首屏）**' 'find-next supervisor states the 要你做-first rule' "$FIND_NEXT"
has '第一屏（最前面）只放编号的「要你做」清单' 'the first screen carries only the 要你做 list' "$FIND_NEXT"
has '`completion-report.sh` 的「原样放在最上面」让位于这块「要你做」' \
  'completion-report yields to the 要你做 block' "$FIND_NEXT"
has '正文「<仓库>：有 N 件要你做」' 'the 要你做 notification names the count' "$FIND_NEXT"
has '同一批待办已通知过就不重复通知' 'the 要你做 notification is not repeated for the same batch' "$FIND_NEXT"
has '首次出现时调用一次通知命令' 'find-next step 11 notifies once for 要你做' "$FIND_NEXT"

has '**Session idle cap (会话空闲上限)**' 'GLOSSARY defines the session idle cap' "$GLOSSARY"
has 'every turn must end with a wake-up no more than 3000 seconds away' 'GLOSSARY states the 3000-second cap' "$GLOSSARY"
has '会话空闲上限' 'MAINTAINING records the idle-cap design point' "$MAINTAINING"
has 'error 加一轮' 'MAINTAINING records the one-round error rule' "$MAINTAINING"
has '首屏只放「要你做」' 'MAINTAINING records the first-screen rule' "$MAINTAINING"

has 'timeout: 3300000ms' 'grill-feature uses the 3300000 ms background timeout' "$GRILL_FEATURE"
has '--timeout 3000' 'grill-feature sets the 3000-second wait' "$GRILL_FEATURE"
has '会话空闲上限 3000 秒' 'grill-feature states the session idle cap' "$GRILL_FEATURE"
has 'say once — only the first timeout of a run' 'grill-feature speaks only on the first timeout' "$GRILL_FEATURE"
has 'but silently' 'grill-feature re-arms later timeouts silently' "$GRILL_FEATURE"
without 'timeout: 7500000ms' 'grill-feature no longer uses the 7500000 ms wait' "$GRILL_FEATURE"
without '--timeout 7200' 'grill-feature no longer passes --timeout 7200' "$GRILL_FEATURE"

has 'timeout: 3300000ms' 'grill-map uses the 3300000 ms background timeout' "$GRILL_MAP"
has '--timeout 3000' 'grill-map sets the 3000-second wait' "$GRILL_MAP"
has '会话空闲上限 3000 秒' 'grill-map states the session idle cap' "$GRILL_MAP"
has 'say once — only the first timeout of a run' 'grill-map speaks only on the first timeout' "$GRILL_MAP"
has 'but silently' 'grill-map re-arms later timeouts silently' "$GRILL_MAP"
without 'timeout: 7500000ms' 'grill-map no longer uses the 7500000 ms wait' "$GRILL_MAP"
without '--timeout 7200' 'grill-map no longer passes --timeout 7200' "$GRILL_MAP"

# In a flash session the reversibility choice is a judgement, so the items without
# a recommendation go to one more Opus review and flash copies the result; a
# 推荐 stays 推荐无 as written. The exit-code sentence and the three worker
# backend sentences above are unchanged (test-opus-review.sh pins the former).
has 'flash 不自己选' 'flash mode does not choose itself' "$FIND_NEXT"
has '再交给**一次** Opus review' 'flash mode hands the reversibility choice to one more Opus review' "$FIND_NEXT"
has '拍板轮与「展开」' 'flash mode names the decision round' "$FIND_NEXT"
without '本步只直接转述选择题' 'flash mode no longer describes step 6 as relaying questions' "$FIND_NEXT"
# 繁殖闸门 (规格 #320 票 #321): flash still picks nothing itself, and an item the
# gate stops is not handed to the selecting Opus review either — it goes straight
# to 要你做.
has '命中第 6 步繁殖闸门的条目（审查或架构调查提出的新机制、加深、重构类决策票）不进这次自选审查、直接列入「要你做」' \
  'flash mode keeps gate-stopped items out of the selecting Opus review' "$FIND_NEXT"

# --- no decision point of find-next picks a loosening option (规格 #58 审查做错 3) ---

# The root SKILL.md's step 8 never takes an option that loosens a safety
# boundary (the pins under 票 #70 above); find-next's three decision points did
# not say so. So an item the draft review had marked 可自动采纳：否 went to the
# reversibility choice with "loosen the guardrail" as its smallest option, and a
# worker's recommendation to loosen was adopted as it stood. Each of the three
# carries the rule now: such an option is never picked, recommendation or not,
# and an item that offers nothing else is not decided — it goes to 要你做 and is
# recorded under 未执行的放宽项. The three sites are pinned one by one and the
# rule's wording is counted, so no site can lose it on its own.
LOOSENING_RULE='放宽安全边界的选项一律不选，推荐是它的也不采纳'
has '时优先用它。放宽安全边界的选项一律不选，推荐是它的也不采纳；除它之外没有可选项的条目不拍板、列入「要你做」并记进「未执行的放宽项」' \
  'find-next step 6 picks no loosening option' "$FIND_NEXT"
# r3 (trade-off 2 = A): the input also rules out an option that needs the
# owner's hands, so an item whose options are all hands-on ends as 推荐无 (not
# decided, listed for the user) instead of being picked for the Run.
has '要本人身份或凭据的不选；需要本人动手（物理动作）的选项不选；放宽安全边界的选项一律不选，推荐是它的也不采纳；除它们之外没有可选项的写『推荐：无』' \
  'flash mode writes the rule into the input of the selecting Opus review, hands-on options included' "$FIND_NEXT"
has '口径同第 6 步，放宽安全边界的选项 flash 也不选' 'flash mode adopts no loosening recommendation either' "$FIND_NEXT"
has '这条不拍板，列为「要你做」。放宽安全边界的选项一律不选，推荐是它的也不采纳；除它之外没有可选项的条目不拍板' \
  'the supervisor picks no loosening option' "$FIND_NEXT"
count_at_least "$LOOSENING_RULE" 3 'the rule stands at all three decision points of find-next' "$FIND_NEXT"
has '和拍板轮里因选项全是放宽安全边界而没拍板的条目，单列「未执行的放宽项」' \
  'find-next step 11 records the refused loosenings of the round' "$FIND_NEXT"
has '因选项全是放宽安全边界而没拍板的条目另列「未执行的放宽项」' \
  'ALL_DONE records the refused loosenings of the supervision' "$FIND_NEXT"
has 'no decision round ever picks such an option' 'GLOSSARY: the Loosening entry covers every decision round' "$GLOSSARY"
has "not find-next's decision round or its Supervisor" 'GLOSSARY: the Loosening entry names find-next and the Supervisor' "$GLOSSARY"

# --- step 9's local install is for this skill's own repository only (规格 #58
# 审查 Spec 越界 2，取舍 2 选 A) ---

# The spec's 落地流程接入 names the install.sh it adds: the one that keeps this
# skill's links and configuration in step with what landed. The condition read
# "the repository root has an install.sh", so a Spec on any other repository ran
# that repository's own installer after every landing, unconfirmed in an
# unattended one. Only this skill's own repository is installed now; another
# repository's install.sh is never run and the section is omitted.
has "For a Spec on this skill's own repository only" "SKILL.md: the local install is for this skill's own repository only" "$SKILL"
has 'A Spec on any other repository never gets an `install.sh` run here, whatever script its root may hold' \
  "SKILL.md: no other repository's install.sh is run at landing" "$SKILL"
without 'A repository without `install.sh` has nothing to install: skip this and omit the section' \
  'SKILL.md: the install is no longer conditioned on the repository root having an install.sh' "$SKILL"
has '「下次落地会补上」; omit for a Spec on any other repository)' \
  'SKILL.md: the landing report omits the install section for another repository' "$SKILL"
has "Omit for a Spec on any other repository: step 9 installs this skill's own repository only." \
  'SKILL.md: the final report omits the install section for another repository' "$SKILL"

# --- the user documents no longer describe the decision round as a question round
# (规格 #58 审查 Standards 硬违规 1) ---

# find-next's step 6 became a decision round (票 #69, MAINTAINING 第 59 条): the
# combined message reports what was decided, gives the reversal recipe and waits
# for nobody, and the three-round cap is gone. The user documents and the Brief
# templates still described the old question round there — "reply 都同意", "you
# confirm once, then they are published", a draft "to be confirmed by the user" —
# and GLOSSARY's Advance mode lists question round under _Avoid_. Each old
# sentence is gone and its replacement is pinned, document by document.
without 'At most three rounds per run' 'README no longer caps the decision rounds' "$ROOT/README.md"
without 'reply "都同意"' 'README no longer asks the user to answer the combined message' "$ROOT/README.md"
has 'One combined decision round' 'README calls the combined round a decision round' "$ROOT/README.md"
has 'It is a report, not a question: nothing waits for a reply' 'README says the combined message waits for nobody' "$ROOT/README.md"
has '推翻 #<n> <条目> 改选 <X>' 'README gives the reversal recipe' "$ROOT/README.md"
without '你确认一轮后统一发布' 'docs/setup.md no longer has the user confirm the drafts' "$ROOT/docs/setup.md"
without '你确认后它在 Orca 里自动开 worktree' 'docs/setup.md no longer has the user confirm the launch' "$ROOT/docs/setup.md"
has '审稿后每个待定条目按 worker 的推荐自动拍板（可推翻，不等回答）再统一发布' \
  'docs/setup.md says the drafts are decided by recommendation and published' "$ROOT/docs/setup.md"
has '要改某条拍板就回「推翻 #<n> <条目> 改选 <X>」' 'docs/setup.md gives the reversal recipe' "$ROOT/docs/setup.md"
without 'you confirm once' 'docs/setup.en.md no longer has the user confirm the drafts' "$ROOT/docs/setup.en.md"
has "each open item is decided by the worker's recommendation (auto-decided, 可推翻" \
  'docs/setup.en.md says the drafts are decided by recommendation' "$ROOT/docs/setup.en.md"
without 'ask the user once' 'docs/ai-agents.md no longer asks the user about the drafts' "$ROOT/docs/ai-agents.md"
without 'only after their confirmation publish' 'docs/ai-agents.md no longer publishes after a confirmation' "$ROOT/docs/ai-agents.md"
has "decide every open item by the worker's recommendation (auto-decided, 可推翻" \
  'docs/ai-agents.md says the drafts are decided by recommendation' "$ROOT/docs/ai-agents.md"
FOG=$ROOT/find-next/templates/brief-fog.md
without '合成到一轮里问用户' 'brief-fog no longer has the fog proposal asked of the user' "$FOG"
without '用户同意后才由主会话建票' 'brief-fog no longer waits for the user before the map changes' "$FOG"
has '合成一轮按推荐自动拍板（可推翻）；拍板后才由主会话建票、接线、改地图' \
  'brief-fog says the fog proposal is decided by recommendation' "$FOG"
# The three drafting templates: the caller decides the open items after the
# review instead of asking, and the seams field is review material, not
# something put to the user.
for template in brief-spec-batch brief-map-spec-batch brief-tickets-batch; do
  file=$ROOT/find-next/templates/$template.md
  [ -f "$file" ] || { bad "$template exists" "$file"; continue; }
  without '由调用方审稿、问用户、再用脚本发布' "$template: the caller no longer asks the user" "$file"
  has '由调用方审稿、按推荐自动拍板（可推翻）、再用脚本发布' "$template: the caller decides by recommendation" "$file"
  without '由调用方统一问' "$template: the open items are no longer put to the user" "$file"
  has '由调用方合成一轮按推荐自动拍板（可推翻）' "$template: the open items are decided in one round" "$file"
  without '给用户确认用' "$template: seams are no longer for the user to confirm" "$file"
  has '给调用方审稿用' "$template: seams are review material" "$file"
  # 规格 #58 复审 Spec 3: ready-for-human is for identity, credentials or a
  # physical action only — not for "what an external worker cannot do", the
  # criterion 规格 #58 retires; each guardrail sample pointer names its sample,
  # and the templates carry the local (and smoke) sample next to the ssh one.
  without '不能交给外部实现 worker（codex 等）的票' \
    "$template: ready-for-human is not justified by what an external worker cannot do" "$file"
  has '需要本人身份 / 凭据 / 物理动作的票（正文写了「本票由 Opus 执行」的）在该票写 `"labels": ["ready-for-human"]`' \
    "$template: ready-for-human is for identity, credentials or a physical action" "$file"
  # 规格 #151 Implementation Decisions「拆票规则」: an execution ticket whose
  # acceptance needs the owner's own action is caught when the ticket is split
  # — either the whole ticket is marked ready-for-human, or its human
  # acceptance becomes a ready-for-human sub-ticket and the execution ticket
  # stays ready-for-agent. #68's narrowing above is unchanged.
  has '验收含主人动作（要本人身份 / 凭据 / 物理动作才能验收）的执行票' \
    "$template: an acceptance that needs the owner is caught when the ticket is split" "$file"
  has '验收含主人动作的执行票同样要么整票标 `ready-for-human`，要么拆出一张 `ready-for-human` 的人工验收子票' \
    "$template: the labels note carries the acceptance split rule" "$file"
  without '带一节 `## 护栏`（样例见下）' \
    "$template: a guardrail sample pointer no longer points at the ssh sample alone" "$file"
  has '带一节 `## 护栏`（本机版样例见下）' "$template: the local ops ticket points at the local guardrail sample" "$file"
  has '预期证据、护栏（本机版样例见下）' "$template: the smoke ticket points at the local guardrail sample" "$file"
  has '带一节 `## 护栏`（ssh 版样例见下）' "$template: the ssh ops ticket points at the ssh guardrail sample" "$file"
  has '- 只操作本机的 `<目录或文件>`（测试工作区 `~/orca/<测试仓库>`、`<临时状态文件>`），不碰其他仓库和本机配置' \
    "$template: carries the local guardrail sample" "$file"
done

# --- what doctor's hints say (规格 #58 审查 Standards 硬违规 3) ---

# Two different hints were described as one. Stage 3's own FAIL for a matcher
# without Bash gives the manual fix (test-doctor.sh pins the hint naming
# hooks/README.md and docs/setup.md); the foundation group's install-state row
# is the one that says to run install.sh, and whatever install.sh leaves to a
# person (a real directory, a Windows junction it could not make, a loosening)
# says so.
without 'matcher 缺 `Bash` 时在阶段 3 报 FAIL，提示运行 `install.sh`' \
  'hooks README no longer says the stage-3 FAIL hints at install.sh' "$HOOKS"
has '阶段 3 自己那条给手工改法' 'hooks README: the stage-3 FAIL gives the manual fix' "$HOOKS"
has '基础组「本机安装状态」那条（调 `install.sh --check --json` 得来）提示「运行 install.sh（落地时会自动运行）」' \
  'hooks README: the install-state row is the one that hints at install.sh' "$HOOKS"
without '提示都是「运行 install.sh（落地时会自动运行）」' \
  'docs/setup.md no longer says every hint is the install.sh one' "$ROOT/docs/setup.md"
has '阶段 3 自己的检查（如 matcher 缺 `Bash`）报 FAIL 时给的也是手工改法，不是「运行 install.sh」' \
  'docs/setup.md: stage 3 FAILs give the manual fix' "$ROOT/docs/setup.md"
without 'every hint says to run install.sh' \
  'docs/setup.en.md no longer says every hint says to run install.sh' "$ROOT/docs/setup.en.md"
has "Stage 3's own checks (a matcher without \`Bash\`, for example) fail with the manual fix" \
  'docs/setup.en.md: stage 3 FAILs give the manual fix' "$ROOT/docs/setup.en.md"

# 票 #110: on Windows install.sh makes the directory junction itself; the user
# docs no longer say Windows is left to a hand-run mklink.
has 'Windows（Git Bash）上技能落点是目录联接（junction）不是软链，安装时同样自动就位' \
  'docs/setup.md: install makes the Windows junctions' "$ROOT/docs/setup.md"
has 'On Windows (Git Bash) the skill is a directory junction instead of a symlink' \
  'docs/setup.en.md: install makes the Windows junctions' "$ROOT/docs/setup.en.md"
has 'a directory junction instead of a symlink' \
  'README: install makes the Windows junctions' "$ROOT/README.md"
without 'On Windows (Git Bash) nothing is linked' \
  'README no longer says Windows is not linked' "$ROOT/README.md"
without 'Windows（Git Bash）上不建链不删链' \
  'docs/setup.md no longer says Windows is not linked' "$ROOT/docs/setup.md"
has "never for a Spec on another repository, whatever \`install.sh\` its root may hold" \
  "GLOSSARY: the Unattended landing entry keeps the install to this skill's own repository" "$GLOSSARY"

# --- the Ticket Brief template --------------------------------------------------

for text in 'worker_done' '--task-id' '## 护栏' '探索笔记' '规格内容' '票内容' \
  '不带规格会话的过程' '不写在工作区里' 'If a source-write hook blocks you' \
  'Run any `rm` as its own Bash command' 'mcp__ssh-manager__list_servers' \
  'templates/lean-rules.md' '调用关系' '--report-path'; do
  has "$text" "Brief template has [$text]" "$BRIEF_FIND_NEXT"
done
without '不要 `git commit`' 'Brief template requires the worker to commit' "$BRIEF_FIND_NEXT"

# --- tests finish in the foreground; an idle worker is verified, not waited for (票 #79)

# On 2026-11-28 two workers (spec-62 fix-r2, spec-26 merger-tmain) left their
# tests running in the background, wrote that they would report when those had
# finished, and ended their turn. Nothing wakes an idle worker: the report never
# came and each session waited. So the Brief templates say that tests and
# verification finish in the foreground before the final report, the dispatch
# texts of steps 5, 8 and 9.1 for the merge, re-bump and fix roles carry the
# same rule, and a main session that meets a worker gone idle without a report
# verifies it itself (ps, git) instead of waiting again. Each place is pinned
# where the rule is written; what the review of #79 changed is pinned below.

# The Ticket Brief template every dispatched role's Brief is written from gives
# the reason; its rule sentence is pinned below, joined to item 3 of its 要求 (a
# check of the sentence alone in this file was that check's substring, never
# red by itself). The root template of the Opus / codex division carries the
# same sentence, with the reason as its tail.
has 'worker 空闲后不会被唤醒，后台收尾等于失联' \
  'Ticket Brief template says why: nothing wakes an idle worker' "$BRIEF_FIND_NEXT"
has '测试与验证一律前台跑完再交最终报告；不得把测试放到后台然后结束回合' \
  'root Brief template runs its tests in the foreground before the final report' "$BRIEF_ROOT_TEMPLATE"
# The root template carries the rule of 票 #80 next to that sentence too: the
# wrapping is forbidden, and a multi-line script goes to a file under
# `mktemp -d` or into separate Bash calls. Its fixed clauses forbid a
# recursive deletion outright, so its sentence does not hand the cleanup to a
# `trap` (a `trap` removing its `mktemp -d` directory is one) and leaves the
# temporary directory to that clause: said in the report. The second check
# pins that hand-over, so the shared section's sentence cannot be copied in
# whole, `trap` included, to contradict the clause it would sit next to.
has '不得用 `bash -c`、`sh -c`、`$'"'"'…'"'"'` 内联包裹多行脚本（含 `rm` / `del` 等删除类命令时尤其如此）：多行脚本写进 `mktemp -d` 目录下的脚本文件执行，或拆成多次独立调用' \
  'root Brief template keeps a worker from wrapping a multi-line script inline' "$BRIEF_ROOT_TEMPLATE"
has '临时目录的清理照上面「不要递归删除目录」那条，在报告里说明' \
  'root Brief template leaves the cleanup of the script directory to its rule against recursive deletion' "$BRIEF_ROOT_TEMPLATE"
# Step 5: the merge role's Brief and each fix role's Brief carry the rule.
has 'carrying the foreground-test rule (its tests and verification finish in the foreground before its final report' \
  'SKILL.md step 5 merge-role Brief carries the foreground-test rule' "$SKILL"
has 'runs the test command in the foreground before its final report (the foreground-test rule of the `3` line' \
  'SKILL.md step 5 re-bump Brief carries the foreground-test rule' "$SKILL"
has 'a Brief that carries the foreground-test rule of the `3` line' \
  'SKILL.md step 5 test-failure fix Brief carries the foreground-test rule' "$SKILL"
# The main session verifies a worker gone idle without a report itself and
# never waits again for it; the two wait exits that can meet one, and the
# Worker failures rules, point to it.
has 'A worker that went idle without a final report (票 #79)' \
  'SKILL.md has the rule for a worker gone idle without a final report' "$SKILL"
has 'never wait again for such a worker' \
  'SKILL.md never waits again for a worker gone idle without a report' "$SKILL"
has 'Verify yourself, in the foreground: `ps` for the test it left running' \
  'SKILL.md verifies an idle worker by the process it left' "$SKILL"
has "for the branch's last commit time and \`git status --porcelain\` in its worktree for its state" \
  'SKILL.md verifies an idle worker by the branch and the worktree' "$SKILL"
has "What it left goes through the gate's three script checks below" \
  'SKILL.md judges a worker gone idle by the gate, as if it had reported' "$SKILL"
has 'a worker that went idle without a report (item 6) is never waited for again' \
  'SKILL.md wait timeout points an idle worker to the rule' "$SKILL"
has "that worker is item 6's, never one to wait for again" \
  'SKILL.md wait mail points a worker stopped without reporting to the rule' "$SKILL"
has 'a worker that went idle without a report and left a gate that is not met (verify it first, as "Dispatching a role" item 6 says' \
  'unattended landing verifies an idle worker before it counts as a failure' "$SKILL"
# find-next: an --worker agent subagent gone idle without a final report.
has '**子代理空闲却没交最终报告**（票 #79）' \
  'find-next SKILL.md has the rule for a subagent gone idle without a final report' "$FIND_NEXT"
has '自己核实，按证据判定完成或失败并收尾，不无限等待' \
  'find-next SKILL.md verifies itself instead of waiting' "$FIND_NEXT"
has '按「推进模式」开头的核实规则自己核实' \
  'find-next error handling points an idle subagent to the rule' "$FIND_NEXT"

# --- #79 review r2: each rule written once, and pointed to from everywhere else ----

# The Ticket Brief template states the rule once, in item 3 of its 要求 next to
# the rule against re-delegation that it repeats; the separate item 8 is gone.
has '不要起后台进程后就结束。测试与验证一律前台跑完再交最终报告；不得把测试放到后台然后结束回合' \
  'Ticket Brief template joins the foreground-test rule to item 3' "$BRIEF_FIND_NEXT"
without '8. 测试与验证一律前台跑完再交最终报告' \
  'Ticket Brief template no longer has a separate item 8 for the rule' "$BRIEF_FIND_NEXT"
# The worker-side process rules live in the environment section that every
# find-next Brief template shares, so the rule reaches every worker a template
# is written for — the task and prototype subagents too, which find-next's
# SKILL.md names as leaving background tests behind as well. It is worded for
# a test or a long command. test-make-batch-briefs.sh checks that the section
# is identical in every template; this checks that it holds the rule.
FOREGROUND_RULE_COMMON='测试或长命令要在前台等它跑完再收尾：不得把它放到后台然后结束回合'
has "${FOREGROUND_RULE_COMMON}" \
  'Ticket Brief template keeps a worker from leaving a test or a long command in the background' \
  "$BRIEF_FIND_NEXT"
# The count is over the templates that exist, so one added or removed changes
# it and nothing else. What is guarded is the empty case, with the first
# template found, as test-make-batch-briefs.sh guards its section check with
# the first section it read: a check against a fixed number would go red the
# day the number of templates changes. The rule of 票 #80 (below) is counted
# the same way over the same templates, so the count is a function: <what>
# names the rule on the check's line, and a template counts when it holds
# every text given. Its failure detail is `has`'s shape — missing […] in
# <file> — once per template that lacks a text, naming only the texts that
# template lacks (the review of 票 #80: "11 of 12 templates have […]" said
# neither which template nor where one text ended and the next began).
in_every_template() { # what text...
  local what=$1 total=0 holding=0 first= lacking= missing= template holds text
  shift
  for template in "$ROOT"/find-next/templates/*.md; do
    [ -f "${template}" ] || continue
    total=$((total + 1))
    [ -n "${first}" ] || first=${template}
    holds=1 missing=
    for text in "$@"; do
      if ! grep -Fq -- "${text}" "${template}"; then holds=0; missing="${missing}${missing:+ | }[${text}]"; fi
    done
    if [ "${holds}" -eq 1 ]; then holding=$((holding + 1)); else lacking="${lacking:+${lacking}; }missing ${missing} in ${template#$ROOT/}"; fi
  done
  if [ -n "${first}" ] && [ "${holding}" -eq "${total}" ]; then
    ok "every find-next Brief template (${total}) carries ${what} in the section they share"
  else
    bad "every find-next Brief template carries ${what} in the section they share" \
      "${lacking:-find-next/templates/ holds no Brief template}"
  fi
}
in_every_template 'the rule' "${FOREGROUND_RULE_COMMON}"
# Step 5's `3` line keeps the rule and leaves the reason to "Dispatching a role"
# item 6, which writes it once; its `6` and `4` lines already point back to it.
has 'and then ends its turn; the reason is "Dispatching a role" item 6' \
  'SKILL.md step 5 `3` line points the reason to item 6' "$SKILL"
without 'a worker never puts a test in the background and then ends its turn: nothing wakes an idle worker' \
  'SKILL.md step 5 `3` line no longer repeats the reason' "$SKILL"
# Steps 8 and 9.1 dispatch fix, re-bump and conflict roles too: their Briefs
# carry the same rule.
has "dispatch a single fix role with that file as its context pointer and a Brief that carries the foreground-test rule of step 5's \`3\` line" \
  'SKILL.md step 8 fix-role Brief carries the foreground-test rule' "$SKILL"
has "step 5's re-bump rules and the foreground-test rule of step 5's \`3\` line, main in place of the integration branch" \
  'SKILL.md step 9.1 re-bump Brief carries the foreground-test rule' "$SKILL"
has "re-increments on \`spec-<n>\`, runs the test command in the foreground before its final report and commits" \
  'SKILL.md step 9.1 re-bump role runs the test command in the foreground' "$SKILL"
has "those paths with both sides' intent and carries the foreground-test rule of step 5's \`3\` line" \
  'SKILL.md step 9.1 conflict fix-role Brief carries the foreground-test rule' "$SKILL"
has "each round with the next free \`--attempt <n>\`) and a Brief that carries the foreground-test rule of step 5's \`3\` line" \
  'SKILL.md step 9.1 test-failure fix Brief carries the foreground-test rule' "$SKILL"
# Recovery said "never stop it" of a live worker and item 6 said "never wait for
# it again" of the same one. A live worker is still waited for and never
# stopped, with item 6's case as the one exception, judged by Orca's evidence.
has "never stop it — unless Orca's evidence says it went idle without a report (\"Dispatching a role\" item 6's evidence)" \
  'SKILL.md Recovery makes a worker gone idle without a report the exception to never stopping a live one' "$SKILL"
has "such a worker is never waited for again — verify it in the foreground as item 6 says, then \`orca orchestration worker-stop --dispatch <id>\`" \
  'SKILL.md Recovery verifies a worker gone idle in the foreground and stops it' "$SKILL"
has "that exception is judged by Orca's evidence, never by the clock" \
  'SKILL.md Recovery judges the exception by evidence, never by the clock' "$SKILL"
# Orca's mail is known by its body. The first version named an escalation with
# a `stopReason` field; no field of that name could be verified (`orca
# orchestration send --help` lists escalation among its mail types and names no
# field), so nothing is pinned on a mail type or a field name.
without '`stopReason`' 'SKILL.md names no stopReason field' "$SKILL"
has "a mail of the Run's that is no \`worker_done\` — one \`wait\` hands such mail over with exit 8 — says in its body that the worker stopped without reporting" \
  'SKILL.md knows a worker gone idle from the body of a mail that is no worker_done' "$SKILL"
has "unless the mail says a worker stopped without reporting: that is item 6's evidence, and that worker is item 6's, never one to wait for again" \
  "SKILL.md wait mail hands a worker stopped without reporting to item 6's evidence" "$SKILL"
has "stopped without reporting (read by its body: no mail type or field name of Orca's is relied on), or the last thing the worker wrote" \
  'SKILL.md item 6 mail is read by its body' "$SKILL"
# A worker gone idle never reports, so the evidence gets a file of its own that
# the final report cites; its line there says 主会话核实 where another's says
# the outcome, and the gate's three script checks stand in for its fourth.
has "Put the evidence either way in \`<dispatch dir>/session-verify.md\`" \
  'SKILL.md puts the evidence of a worker gone idle in session-verify.md' "$SKILL"
has "and cite that file in the Run's final report, the one \"Report at the end\" describes after step 10" \
  "SKILL.md cites session-verify.md in the Run's final report" "$SKILL"
has "this dispatch's line there says 主会话核实 where another's says \`worker_done.outcome\`" \
  "SKILL.md item 6 puts 主会话核实 in place of worker_done.outcome on that dispatch's line" "$SKILL"
has "it never reported, so the gate's fourth check is not its to meet: the three script checks stand in for it" \
  "SKILL.md item 6 lets the gate's three script checks stand in for its fourth" "$SKILL"
has "item 6 says, 主会话核实 in its place, with \`<dispatch dir>/session-verify.md\` as the report path" \
  "the final report's per-dispatch line takes 主会话核实 and session-verify.md for such a worker" "$SKILL"
# The test a worker gone idle left running is ended by the pid from that same
# `ps`: the next step re-runs the test in the foreground, and a leftover run of
# it would interfere with that.
has "end it, \`kill <pid>\`)" 'SKILL.md ends the test a worker gone idle left running' "$SKILL"

# --- #79 review r3: the Watchdog reads first; item 6's evidence is written once ------

# The incident shape — a worker that leaves a message and goes idle, sending
# no mail — is met first by the Watchdog. Its `3` report on a role Orca calls
# `live` used to re-arm at once, and the next report with no progress stopped
# the role as stalled and dispatched it again, so what the worker left never
# reached the gate. Now the live branch reads the worker's last line first and
# hands item 6's case to item 6; only a role whose last line is not item 6's
# message can be called stalled. A wait that timed out reads the same line.
has "\`liveness: live\` → read what it wrote last first (\`orca orchestration worker-read\`): is its last line \"Dispatching a role\" item 6's message?" \
  'SKILL.md Watchdog reads the last line of a live worker before re-arming' "$SKILL"
has 'a worker gone idle without a report, never a stalled one — so go there instead of re-arming: it is verified in the foreground and wrapped up by that evidence, never waited for again' \
  'SKILL.md Watchdog hands the worker of item 6 to item 6 instead of re-arming' "$SKILL"
has 'Otherwise re-arm the watchdog: a worker may think long before it touches a file' \
  'SKILL.md Watchdog still re-arms for a live worker that is not the case of item 6' "$SKILL"
has "A role Orca calls \`live\`, whose last line is not item 6's message, that the next report flags again with no progress is stalled" \
  'SKILL.md Watchdog calls a role stalled only when its last line is not the message of item 6' "$SKILL"
has "read what the worker wrote last (\`worker-read\`, item 6's evidence) and ask the Watchdog" \
  'SKILL.md wait timeout reads the last line of the worker' "$SKILL"
# Item 6's evidence — the mail read by its body, the `worker-read` command — is
# written once, in item 6; Recovery and the wait's exit 8 only point to it.
without 'is the message that it would report when its background tests finished): such a worker is never waited for again' \
  'SKILL.md Recovery no longer spells out the evidence of item 6' "$SKILL"
without "stopped without reporting (read by its body: no mail type or field name of Orca's is relied on): that worker is item 6's" \
  'SKILL.md wait exit 8 no longer spells out the evidence of item 6' "$SKILL"
# The PR path of an Unattended landing dispatches a fix role too: its Brief
# carries the rule like every other dispatch, not by the template's say-so only.
has "dispatch a fix role (step 8's form: a Brief with the failure output that carries the foreground-test rule of step 5's \`3\` line), push, watch again" \
  'SKILL.md PR path fix-role Brief carries the foreground-test rule' "$SKILL"
# A conclusion's sources include the file the session wrote itself for a worker
# gone idle without a report: Flash mode's enumeration, which the two setup
# documents repeat, names it next to the worker's own report.
has "its sidecar's \`worker_done.report_path\`, or, for a worker gone idle without a report, the session's own \`<dispatch dir>/session-verify.md\`" \
  'SKILL.md flash mode names session-verify.md among the sources of a conclusion' "$SKILL"
for doc in docs/setup.md docs/setup.en.md; do
  has 'session-verify.md' "$doc names session-verify.md among the sources of a conclusion" "$ROOT/$doc"
done
# The ticket number of a rule is provenance, not instruction: it stays in the
# title of "Dispatching a role" item 6, and no other sentence of SKILL.md
# carries it (the record is MAINTAINING's, as with the wiring of 规格 #61).
ticket_refs=$(grep -Fo -- '票 #79' "$SKILL" | wc -l | tr -d ' ')
if [ "${ticket_refs}" -eq 1 ]; then
  ok 'SKILL.md names 票 #79 in the title of item 6 only'
else
  bad 'SKILL.md names 票 #79 in the title of item 6 only' "${ticket_refs} occurrences in SKILL.md"
fi
# GLOSSARY names what the two rules introduced: the rule itself; a worker gone
# idle without a report — idle as a turn that ended, which is Orca's evidence
# and not the clock an External worker's Idle timeout is; and, in the Sidecar
# entry, the file and the outcome value the final report uses for such a worker.
has '**foreground-test rule (前台测试规则)**:' 'GLOSSARY defines the foreground-test rule' "$GLOSSARY"
has '**Idle without a report (空闲未报)**:' 'GLOSSARY defines Idle without a report' "$GLOSSARY"
has 'It is a clock, and only an External worker has one: an Orca worker has none' \
  'GLOSSARY keeps the Idle timeout a clock on an External worker only' "$GLOSSARY"
has "An Orca worker that ended its turn without sending its \`worker_done\`" \
  'GLOSSARY defines a worker gone idle without a report as one whose turn ended' "$GLOSSARY"
has 'It is known from Orca'"'"'s evidence, never from the clock' \
  'GLOSSARY knows a worker gone idle without a report from Orca evidence, never the clock' "$GLOSSARY"
has 'that copy `report-from-worktree.md`, and, for a worker gone Idle without a report (which leaves the sidecar no `worker_done` to record), `session-verify.md`' \
  'GLOSSARY Sidecar entry lists session-verify.md in the dispatch directory' "$GLOSSARY"
has "the Run's final report names that file as the dispatch's report path and says 主会话核实 where another dispatch's line says \`worker_done.outcome\`" \
  'GLOSSARY Sidecar entry names 主会话核实 in place of the outcome' "$GLOSSARY"

# --- no inline script, in SKILL.md and in every Brief template (票 #80) ----------

# On 2026-11-28 two unattended sessions sat at a confirmation nobody answered,
# both on a multi-line script wrapped into one Bash command — `bash -c '…'`,
# `sh -c '…'` or a `$'…'` string: spec-25's diagnostic cleanup, whose script
# held an `rm`, and spec-26's fix-26-r2, whose script held nothing but `read`,
# `printf` and `grep` — no `rm`; the permission layer misjudged it. So the
# rule is on the wrapping, not on the `rm`: a script that deletes nothing is
# not exempt. The first review of 票 #80 found both written the other way
# round — "fix-26-r2 and its rm script", and the rule made conditional on an
# `rm` — so the fact and the unconditional statement are each pinned, and the
# conditional phrase is pinned out. The rule is written where a reader looks
# for the rule about an `rm`: in SKILL.md, next to "No unresolvable `rm`"; in
# find-next's SKILL.md for its main session, next to the rule of 票 #79; and
# in the Briefs a dispatched role reads — the section every find-next Brief
# template shares, next to the foreground-test rule, and the fixed clauses of
# the root Brief template. The way out through a script file takes the `rm`
# out of the one place the permission layer reads, the Bash command line, so
# the script may delete only in the `trap` that cleans up its own `mktemp -d`
# directory and every other deletion is its own `rm` with a literal path.
# Each place is pinned as a whole — the rule with its three forms, then the
# two ways out — so neither can be dropped on its own. A hook that let such
# a script through would loosen a guard: it is recorded in MAINTAINING and
# was not built.
has "**No inline script.** Never wrap a multi-line script into one Bash command — \`bash -c '…'\`, \`sh -c '…'\` or a \`$'…'\` string — whoever runs it. The ban is on the wrapping itself, not on an \`rm\` inside it: a script wrapped that way meets the same confirmation even under \`--dangerously-skip-permissions\`, and holding no deleting command is no protection" \
  'SKILL.md forbids wrapping a multi-line script into one Bash command, deleting command or not' "$SKILL"
has "whose \`bash -c \$'…'\` held nothing but \`read\`, \`printf\` and \`grep\` — no \`rm\` at all; the permission layer misjudged it" \
  'SKILL.md records the fix-26-r2 script as holding no rm, stopped by a misjudgment' "$SKILL"
without 'when it holds an `rm`' 'SKILL.md no longer makes an rm in the script the condition of the rule' "$SKILL"
has 'written to a file in a `mktemp -d` directory and run from there, with a `trap` of its own to clean up, or the work is split into separate Bash calls' \
  'SKILL.md gives the two ways out of an inline script' "$SKILL"
has 'Inside such a script file the only deletion is its `trap` cleaning up its own `mktemp -d` directory: every other deletion is its own `rm` command with a literal path' \
  'SKILL.md keeps every deletion but the trap its own rm with a literal path' "$SKILL"
has 'and the 固定条款 section of the root template, `templates/brief-implement.md`, states it next to that rule too' \
  'SKILL.md names the root Brief template as a second source of the rule for a dispatched role' "$SKILL"
# find-next's main session keeps the rule too, next to the rule of 票 #79.
has "**主会话不内联包裹多行脚本**（票 #80）：不得用 \`bash -c\`、\`sh -c\`、\`\$'…'\` 把多行脚本包进一条 Bash 命令，脚本里有没有 \`rm\` 都一样" \
  'find-next SKILL.md has the rule against wrapping a multi-line script, rm or not' "$FIND_NEXT"
has '脚本里配 `trap` 清理它自己的 `mktemp -d` 目录；除此之外的删除一律单独 `rm` 带字面路径；或把活拆成多次独立的 Bash 调用' \
  'find-next SKILL.md gives the ways out of a multi-line script' "$FIND_NEXT"
# The Ticket Brief template is where the check of the section's sentence is
# read, as for the foreground-test rule; the count over the templates that
# exist is the other check, with the two ways out and the deletion rule
# counted in.
INLINE_RULE_COMMON="不得用 \`bash -c\`、\`sh -c\`、\`\$'…'\` 内联包裹多行脚本（含 \`rm\` / \`del\` 等删除类命令时尤其如此）"
INLINE_WAYS_OUT_COMMON='多行脚本写进 `mktemp -d` 目录下的脚本文件执行，脚本里配 `trap` 清理；或拆成多次独立调用'
INLINE_DELETION_COMMON='脚本自身 `trap` 清理它的 `mktemp -d` 目录除外，其他删除一律单独 `rm` 带字面路径'
has "${INLINE_RULE_COMMON}" \
  'Ticket Brief template keeps a worker from wrapping a multi-line script inline' \
  "$BRIEF_FIND_NEXT"
in_every_template 'the rule, its two ways out and its deletion rule' "${INLINE_RULE_COMMON}" "${INLINE_WAYS_OUT_COMMON}" "${INLINE_DELETION_COMMON}"
# GLOSSARY names the rule, as it names the foreground-test rule, and the two
# entries that describe the section every find-next Brief template shares
# point at it.
has '**No inline script (禁内联脚本)**:' 'GLOSSARY defines the No inline script rule' "$GLOSSARY"
has 'The ban is on the wrapping itself, not on an `rm` inside it: a script wrapped that way meets a confirmation even under `--dangerously-skip-permissions`, and holding no deleting command is no protection' \
  'GLOSSARY states the No inline script rule as unconditional' "$GLOSSARY"
has 'inside that file only the `trap` deletes anything, its own `mktemp -d` directory, and every other deletion is its own `rm` command with a literal path' \
  'GLOSSARY states the deletion rule inside the script file' "$GLOSSARY"
has 'the section every find-next Brief template shares, next to the foreground-test rule, and the 固定条款 section of the root Brief template' \
  'GLOSSARY names where a dispatched role gets the No inline script rule' "$GLOSSARY"
has 'the foreground-test rule, in its general form, and the No inline script rule' \
  'GLOSSARY Brief entry points at the shared section for both process rules' "$GLOSSARY"
has 'for a test or a long command, next to the No inline script rule' \
  'GLOSSARY foreground-test rule entry points at the rule next to it in the shared section' "$GLOSSARY"

# The Ticket Brief template carries the rules 规格 #58 wrote for every Ticket,
# not only for an ssh ops ticket (审查 Spec 缺失 1). A Lean start loads no
# skills, so a worker knows only its Brief: one written from the template as it
# stood had nowhere to record a loosening, and a smoke ticket's worker read
# rule 3 as forbidding the very terminal the ticket is about. The ops section
# now names the local ops ticket and the agent-driven smoke ticket, rule 3
# carries the smoke exception (rule 4, the hook rule, is copied verbatim and
# stays as it is), a step that would need a loosened boundary is recorded
# instead of taken, and the report has a fifth item for those items.
for text in '本机运维票' 'agent 驱动冒烟票' '未执行的放宽项' 'Orca 操作序列'; do
  has "$text" "Brief template names [$text]" "$BRIEF_FIND_NEXT"
done
has '冒烟票例外：agent 驱动冒烟票的操作序列里，要开的 Orca 终端或会话是被测的操作本身，不算派发' \
  'Brief template rule 3 excepts the session a smoke ticket opens' "$BRIEF_FIND_NEXT"
has '护栏点名了 `orca orchestration worker-start` 才能用，没点名仍禁止' \
  'Brief template keeps worker-start forbidden unless the guardrails name it' "$BRIEF_FIND_NEXT"
has '删掉上面 ssh-manager 那一行' 'Brief template tells a local ops ticket to drop the ssh-manager line' "$BRIEF_FIND_NEXT"
has '某一步只有放宽安全边界（护栏、hook、权限这类）才能做时不执行：把该项记进报告的「未执行的放宽项」，该条验收按「已记录」算过' \
  'Brief template records a loosening instead of taking the step' "$BRIEF_FIND_NEXT"
has '5. **未执行的放宽项**：' 'Brief template report has the fifth item' "$BRIEF_FIND_NEXT"
has '6. **待主人做的验收**：' 'Brief template report has the sixth item' "$BRIEF_FIND_NEXT"
has '默认写「无」；验收要主人本人身份 / 凭据 / 物理动作时逐条列出（动作、入口、需要回传的结果）。' \
  'Brief template report item 6 says how to write the owner acceptance' "$BRIEF_FIND_NEXT"

# --- the three root Brief templates carry the 环境约束 section verbatim (票 #60, 规格 #58)

# find-next/scripts/test-make-batch-briefs.sh checks that section over
# find-next/templates/*.md only, so nothing caught a root template (the Design
# session's Briefs) drifting from it. The section runs from its heading up to
# the next `## ` and is compared byte for byte, the blank lines included.
# Two bullets are left out of that comparison: the process rules 票 #79 and
# 票 #80 added to the find-next templates only, which landed on main while
# 规格 #58 was in flight. The root dispatch template carries both in its
# 固定条款, where the cleanup is handed to the clause against a recursive
# deletion, so the shared sentence must not be copied next to it (票 #80 审查
# r2), and the Design session's Briefs were not given them. Every other
# bullet of the find-next section is still required of a root template: add
# it there, or name it here with its reason. Exactly those two lines are left
# out; another count means the section changed and this is to be read again.
env_section() { # file
  awk '/^## 环境约束（找文件与子进程）$/ { section = 1; next }
       section && /^## / { section = 0 }
       section' "$1"
}
root_reference_section() { # the find-next section without its two process-rule bullets
  env_section "$BRIEF_FIND_NEXT" | grep -v -F -e "- ${FOREGROUND_RULE_COMMON}" -e "- ${INLINE_RULE_COMMON}"
}
ROOT_SECTION_LEFT_OUT=$(( $(env_section "$BRIEF_FIND_NEXT" | wc -l) - $(root_reference_section | wc -l) ))
for template in templates/brief-implement.md templates/brief-investigate.md templates/brief-mock.md; do
  if ! grep -Fq -- '## 环境约束（找文件与子进程）' "$ROOT/$template"; then
    bad "$template has the 环境约束 section verbatim" "missing [## 环境约束（找文件与子进程）] in $template"
  elif [ "$ROOT_SECTION_LEFT_OUT" -ne 2 ]; then
    bad "$template has the 环境约束 section verbatim" \
      "expected exactly the two process-rule bullets to be left out of find-next/templates/brief-implement.md, found ${ROOT_SECTION_LEFT_OUT}"
  elif cmp -s <(env_section "$ROOT/$template") <(root_reference_section); then
    ok "$template has the 环境约束 section verbatim"
  else
    bad "$template has the 环境约束 section verbatim" \
      "differs from find-next/templates/brief-implement.md (without its two process-rule bullets) in $template"
  fi
done
unset ROOT_SECTION_LEFT_OUT

# --- the placeholder rule and the installed script paths (票 #89, 票 #90) ----------

# A Lean start worker knows only its Brief, so a `<运行目录>` / `<仓库>` /
# `<Spec Run root>` placeholder left in it is a path it cannot resolve: one
# such worker guessed, and wrote what belonged in the run directory into the
# worktree (票 #90). The rule has two sides. The worker's side sits in the
# section every find-next Brief template shares, next to the two process
# rules: the placeholders must have been replaced by the main session with
# exact absolute paths, and a `<...>` still there stops the work — reported,
# never guessed at. The main session's side is find-next's SKILL.md, in its
# Brief 卫生 paragraph: every placeholder is replaced before the dispatch,
# none left. GLOSSARY's Brief entry names the rule where it describes that
# section, as it names the two process rules (the precedent of 票 #80).
# 票 #89 is the other half: the same SKILL.md used to write its own scripts
# as `<本技能目录>/scripts/…`, a placeholder in the very text that forbids
# placeholders, which a Lean start worker following it could not expand. The
# script paths are now the literal installed paths (seven lines; three are
# pinned here), and step 1.2 stops on any non-zero run-state.sh exit, 127
# included, instead of going on to step 3.
PLACEHOLDER_RULE_COMMON='- Brief 里 `<运行目录>`、`<仓库>`、`<Spec Run root>` 这类 `<...>` 形式的占位符，必须已被主会话替换成确切的绝对路径才生效'
PLACEHOLDER_STOP_COMMON='发现还是 `<...>` 的占位符，立即停下，在报告里写明哪个占位符没替换、因此做不了哪一步，交回调用方，不要按猜测的路径行事'
has "${PLACEHOLDER_RULE_COMMON}" \
  'Ticket Brief template states the placeholder rule in the section they share' "$BRIEF_FIND_NEXT"
in_every_template 'the placeholder rule' "${PLACEHOLDER_RULE_COMMON}" "${PLACEHOLDER_STOP_COMMON}"
has "${PLACEHOLDER_RULE_COMMON}" \
  'root Brief template states the placeholder rule in its 环境约束 section' "$BRIEF_ROOT_TEMPLATE"
has '派发前再把 Brief 里 `<运行目录>`、`<仓库>`、`<Spec Run root>` 这类 `<...>` 占位符全部替换成确切的绝对路径（`<运行目录>` 写第 1.2 步建的那个目录，报告路径以派发前言给的为准），一处不留' \
  'find-next SKILL.md has its main session replace every Brief placeholder before the dispatch' "$FIND_NEXT"
has 'the foreground-test rule, in its general form, and the No inline script rule, and, since 票 #90, the placeholder rule — a `<...>` placeholder a Brief still holds stops the work' \
  'GLOSSARY Brief entry names the placeholder rule among what the shared section states' "$GLOSSARY"
has 'python3 -I ~/.claude/skills/find-next/scripts/scan.py --tracker <仓库>/tracker' \
  'find-next SKILL.md names scan.py by its installed path in the local-tracker scan' "$FIND_NEXT"
has '下文 `run-state.sh` 指 `~/.claude/skills/find-next/scripts/run-state.sh`（字面路径，不是待替换的占位符；技能经 install.sh 装在这个位置）' \
  'find-next SKILL.md defines run-state.sh by its installed path and says it is no placeholder' "$FIND_NEXT"
has '~/.claude/skills/find-next/scripts/launch-wave.sh --repo <owner/name> [--workers N] [--specs K] [--apart 224:239 …] [--no-auto-land]' \
  'find-next SKILL.md names launch-wave.sh by its installed path in step 10' "$FIND_NEXT"
without '<本技能目录>/scripts' \
  'find-next SKILL.md no longer writes its scripts under the <本技能目录>/scripts placeholder' "$FIND_NEXT"
has '**`run-state.sh` 退出码非 0 就停**，不跳过它往下走：127 是命令不存在（脚本路径写错，或技能没装到 `~/.claude/skills/find-next/`）' \
  'find-next SKILL.md step 1.2 stops on a non-zero run-state.sh exit, 127 included' "$FIND_NEXT"

# --- hooks README ----------------------------------------------------------------

has '## 精简启动的 worker' 'hooks README documents the lean start' "$HOOKS"
has 'merge-ticket.sh' 'hooks README names the script gate' "$HOOKS"
has '--bare' 'hooks README says --bare loads no hooks' "$HOOKS"
has 'unattended-stop-guard' 'hooks README names the hooks a lean worker lacks' "$HOOKS"
# Rule A's reminder is step 10's sentence again: it carries the run directory too.
has 'close-self.sh --run-dir <Spec Run root>' 'hooks README rule A closes with the run directory' "$HOOKS"
# The script gate counts the shared-counter gate in (规格 #61 票 #74): a
# collision exits 6 and merges nothing, as a gate miss exits 2.
has '以「需 re-bump」退出 6' 'hooks README counts the counter gate in' "$HOOKS"

# --- what the cumulative review of 规格 #26 settled (MAINTAINING 第 51 条) -------

# The three guards key on the command an Orca worker-start session gets: the
# line after `=== TASK ===`, with no <command-name> tag (User Story 18).
has '=== TASK ===' 'lib-transcript.js knows the Orca worker-start form of the command' "$LIB_TRANSCRIPT"
# delegate-guard's flash reason points where subagent-guard's does: a subagent
# and a bare codex worker are each denied a second time in a flash session.
without '派 glm-5.4 子代理（或 codex worker）' 'delegate-guard flash reason no longer names a subagent or codex worker' "$DELEGATE_GUARD"
has 'stage-dispatch.sh dispatch --stage implementation --brief <file>' 'delegate-guard flash reason names the dispatch module' "$DELEGATE_GUARD"
has 'scripts/opus-review.sh' 'delegate-guard flash reason names opus-review.sh' "$DELEGATE_GUARD"
without '`tool_input` 缺失或 hook 内部异常都 fail open' 'hooks README no longer calls a missing tool_input fail-open' "$HOOKS"
# find-next in a flash session dispatches codex workers like every other
# session: its in-session subagents are what subagent-guard denies.
without '没给 `--worker` 时按 `--worker agent` 处理' 'find-next SKILL.md no longer defaults a flash session to --worker agent' "$FIND_NEXT"
has '没给 `--worker` 时按 `--worker codex` 处理' 'find-next SKILL.md keeps codex as the flash default' "$FIND_NEXT"
has '`--worker agent` 只留给非 flash 会话' 'find-next SKILL.md keeps --worker agent for non-flash sessions' "$FIND_NEXT"
without '路由对那些运行无效' 'find-next SKILL.md no longer says the route table skips a flash run' "$FIND_NEXT"
# A Run sends one worker_done into its wave's Orca Run when it ends, before
# close-self.sh (票 #95: Orca's worker preamble requires it of every dispatched
# session), and nothing waits on that mail — whether a Run is done is still
# read from pipeline-status.sh and the keeper. The old "never reports
# worker_done" of the dispatch is pinned out.
has 'a Run sends one `worker_done` into its wave'"'"'s Orca Run when it ends — Orca'"'"'s worker preamble requires it of every session it dispatches, and it goes before `close-self.sh`' \
  'GLOSSARY: a Run reports its own worker_done into the wave Orca Run when it ends, before close-self' "$GLOSSARY"
has 'nothing waits on that mail: whether a Run is done is read from `pipeline-status.sh` and the keeper' \
  'GLOSSARY: nothing waits on the Run'"'"'s worker_done; done-ness is still pipeline-status.sh and the keeper' "$GLOSSARY"
without 'never reports `worker_done`' 'GLOSSARY no longer says the dispatch never reports worker_done' "$GLOSSARY"

# --- what ticket #48 retired (规格 #26): the current wording no longer names it -----

# progress-tab.sh, ticket-watch.sh, pi-worker.sh and the pi selftest.sh are gone;
# `selftest.sh` as a fixed string does not match selftest-codex.sh, which stays.
for doc in $USER_DOCS; do
  for gone in 'pi-worker' 'progress-tab' 'ticket-watch' 'selftest.sh'; do
    without "$gone" "${doc} no longer names $gone" "$ROOT/$doc"
  done
done

# --- takeover and the worktree tree (规格 #26 「接管」, User Stories 1–2) -----------

for doc in README.md docs/setup.md docs/setup.en.md; do
  has 'orca orchestration run-use --id <run id>' "$doc documents the takeover command" "$ROOT/$doc"
  has 'orca-run-id' "$doc says where a Spec's Orca Run id lives" "$ROOT/$doc"
  has 'spec-<n>-t<m>' "$doc documents the Ticket worktree under the Spec worktree" "$ROOT/$doc"
done
has '**Orca worker**:' 'GLOSSARY defines Orca worker' "$GLOSSARY"
has '**Takeover**:' 'GLOSSARY defines Takeover' "$GLOSSARY"

# --- no document still says find-next stops at a question round (规格 #58 复审 Standards 硬违规 2) ---

# The first review fix pinned the documents it had touched. Four sentences it
# did not touch still described the old stop: both setup guides and grill-map's
# hand-over said find-next stops at its synthesized question round, and
# find-next's usage bullet still parked on "what truly needs a human decision" —
# the parking rule of before 票 #70. Each old sentence is gone and its
# replacement, which says the round is decided by recommendation and waits for
# nobody, is pinned. The ADRs are not listed: ADR 0004 keeps the old sentence as
# history, with a 2026-11-28 note.
SETUP=$ROOT/docs/setup.md
SETUP_EN=$ROOT/docs/setup.en.md
GRILL_MAP=$ROOT/grill-map/SKILL.md
without 'find-next 停在合成提问那一步等你' 'docs/setup.md no longer says find-next stops at a question round' "$SETUP"
has '接上后 find-next 把要拍板的取舍合成一轮按推荐自动拍板（可推翻）、不等回复' \
  'docs/setup.md says the grill-map hand-over goes on through a decision round' "$SETUP"
without 'synthesized question round' 'docs/setup.en.md no longer says find-next stops at a question round' "$SETUP_EN"
has 'find-next settles the trade-offs in one decision round by the worker' \
  'docs/setup.en.md says the grill-map hand-over goes on through a decision round' "$SETUP_EN"
without 'stopping at its synthesized question round' 'grill-map no longer says find-next stops at a question round' "$GRILL_MAP"
has 'settling every trade-off in one decision round by the worker' \
  'grill-map says find-next decides the round by recommendation' "$GRILL_MAP"
without '只有真要人决定的事才停车' 'find-next usage no longer parks on what needs a human decision' "$FIND_NEXT"
# The subject of that sentence is 票 #84's name for the review (审查（按「审查」路由跑）,
# which landed on main first); the rule after it is 规格 #58's.
has '审查（按「审查」路由跑）的 findings 里的取舍不因是取舍而停车' 'find-next usage says a review trade-off never parks' "$FIND_NEXT"
has '只有要本人身份或凭据的事（停车类别 `auth`）、或列出的选项里没有可逆的（`error`）才停车' \
  'find-next usage names the two reasons that still park' "$FIND_NEXT"

# --- the ops dispatch of find-next step 3 names codex-worker.sh, and a worker is a worker (规格 #58 复审 Standards 判断项 4) ---

# The sentence was copied from ticket #69's body: "the Ops tickets codex backend
# of implement-spec-split" is a pointer to something the root SKILL.md no longer
# has (规格 #26 left only the dispatch module's --mcp-config in its Ops tickets
# section; the codex backend lives on in MAINTAINING 第 36 条 as history), and it
# called the External worker codex-worker.sh starts an "implementer", which
# GLOSSARY reserves for Orca workers. The dash after it already said what is
# done, so nobody got lost; the pointer and the term are corrected anyway.
TASK_TEMPLATE=$ROOT/find-next/templates/brief-task.md
without 'Ops tickets 的 codex 后端写法' 'find-next step 3 no longer points at a retired Ops tickets codex backend' "$FIND_NEXT"
without '各派一个实现者 worker 执行它的整节步骤' 'find-next step 3 does not call the codex-worker.sh worker an implementer' "$FIND_NEXT"
has '每张 task 票各派一个 worker 执行它的整节步骤' 'find-next step 3 dispatches one worker per task ticket' "$FIND_NEXT"
without '运维步骤由主会话派实现者执行' 'brief-task does not call the codex-worker.sh worker an implementer' "$TASK_TEMPLATE"
has '运维步骤由主会话派 worker 执行：`codex-worker.sh` 不带 `--read-only`' 'brief-task names codex-worker.sh as the worker of the ops steps' "$TASK_TEMPLATE"
# 规格 #199 票 #206: the ops worker of a find-next run installs this skill from
# the main checkout, not the integration workspace (install.sh refuses a linked
# worktree / non-main checkout unless the owner passes --allow-worktree, which a
# dispatched worker must not use). Both the SKILL.md dispatch paragraph and the
# brief-task writer say it; neither document may teach the flag.
has '运维票装本技能从主 checkout 跑 install.sh，不从集成工作区跑' \
  'find-next step 3 tells the ops worker to install this skill from the main checkout' "$FIND_NEXT"
has '运维票装本技能从主 checkout 跑 install.sh，不从集成工作区跑' \
  'brief-task tells the ops-step writer to install this skill from the main checkout' "$TASK_TEMPLATE"
without '--allow-worktree' \
  'find-next SKILL.md does not teach the owner-only worktree escape hatch' "$FIND_NEXT"
without '--allow-worktree' \
  'brief-task does not teach the owner-only worktree escape hatch' "$TASK_TEMPLATE"
# 规格 #151 Implementation Decisions「拆票规则」: a task ticket whose
# acceptance needs the owner (phone/real device, a physical action) is marked
# ready-for-human as a whole or has its human acceptance split into a
# ready-for-human sub-ticket, not handed to an implementer to cover in the
# report. The no-scope-change rule keeps an exception for that sub-ticket.
has '验收含主人动作（要用户本人身份 / 凭据 / 物理动作才能验收）的票：要么整张标 `ready-for-human`，要么拆出一张 `ready-for-human` 的人工验收子票，不派给实现者后再靠报告兜底' \
  'brief-task marks a ticket whose acceptance needs the owner ready-for-human or splits it' "$TASK_TEMPLATE"
has '（上一条拆出的人工验收子票除外）' \
  'brief-task keeps the human sub-ticket exception to the no-scope-change rule' "$TASK_TEMPLATE"

# --- the Unattended landing entry limits the install only, not the loose tickets (规格 #58 复审 Standards 判断项 5) ---

# The entry read "runs install.sh and turns each unexecuted loosening into a
# loose ticket — for a Spec on this skill's own repository only", so the dash
# clause seemed to limit the loose tickets too; step 9 opens one of those for a
# Spec on any repository, and only the install is this skill's own repository's.
# The limitation now sits on install.sh alone (the pin under "what doctor's hints
# say" above still holds the tail of the sentence).
without "turns each unexecuted loosening into a loose ticket — for a Spec on this skill's own repository only" \
  "GLOSSARY: the loose tickets are no longer read as limited to this skill's own repository" "$GLOSSARY"
has 'turns each unexecuted loosening into a loose ticket, whatever repository the Spec is on' \
  'GLOSSARY: the Unattended landing entry opens a loose ticket for a Spec on any repository' "$GLOSSARY"

# --- step 8 never picks an option that needs the owner's own hands (规格 #58 复审 Spec 7, 取舍 3 选 A) ---

# The parking triggers of step 8 were two: an item that needs the owner's
# identity or credentials, and an item with nothing reversible. find-next's
# step 6 also leaves a physical action to the human. Read literally, an item
# like "可自动采纳：否 — someone has to plug it into the real device and test"
# went to the reversibility rule, which picked an option the Run cannot carry
# out (it changes nothing, so it is the most "reversible" one), and only the fix
# role's report parked the Run. Such an option is now listed under 要你做的 of
# the landing report and never picked, the same exception as find-next's step 6;
# the parking categories are not touched. The third review fix (r3, trade-off
# 2 = A) names the category for the case that sentence left to "the two parking
# rules above": an item whose options are all hands-on, which neither rule hit
# when read literally, now parks as auth — the category's cases are identity,
# credentials or physical action — while the set of categories stays the same.
has "An option that needs the owner's own hands — a physical action the Run cannot carry out — is never picked either, whatever the rule above would pick: list it under 要你做的 in the landing report and decide among the remaining options as above; when no option is left, the item parks by the two parking rules above: with category \`auth\` when its options all need the owner's identity, credentials or physical action, with \`error\` when none of them is reversible." \
  "SKILL.md step 8 never picks an option that needs the owner's own hands, and parks an all-hands-on item as auth" "$SKILL"

# --- the two-clone shape of the clone-direct install is a known limitation (规格 #58 复审 Spec 6, 取舍 2 选 A) ---

# With ~/.claude/skills/implement-spec-split a clone of its own and a second,
# main checkout elsewhere, the landing runs install.sh from the main checkout,
# which sees the root skill's place as the real directory of another clone: one
# WARN it never clears (test-install.sh case 9 pins that on purpose), so every
# landing exits 1 and lists that manual step. Nothing changes in the script; the
# limitation is recorded in MAINTAINING 第 60 条 and in both setup guides.
has '已知限制：clone 直装形态下如果别处还有一份主 checkout' \
  'docs/setup.md states the two-clone limitation of the clone-direct install' "$SETUP"
has 'Known limitation: with the clone-direct shape and a second, main checkout elsewhere' \
  'docs/setup.en.md states the two-clone limitation of the clone-direct install' "$SETUP_EN"

# --- four wording points of the third review fix of 规格 #58 (r3: Standards 硬违规 3, 判断 5 / 6 / 7) ---

# The landing report and its ## 结论 block name their section 要你做的 (step
# 9.3, the local install paragraph, the report format); 要你做 is the name of
# find-next's wrap-up list and of its supervisor. The two-clone limitation the
# second fix added to both setup guides got the name wrong twice in each.
without '落地报告的「要你做」' 'docs/setup.md names the landing report section 要你做的' "$SETUP"
has '落地报告的「要你做的」会写一句 `git pull`' 'docs/setup.md says the git pull goes under 要你做的' "$SETUP"
has '落地报告的「要你做的」每次挂这一条' 'docs/setup.md says the two-clone manual step goes under 要你做的' "$SETUP"
without "landing report's 要你做 " 'docs/setup.en.md names the landing report section 要你做的' "$SETUP_EN"
has "the landing report's 要你做的 says \`git pull\`" 'docs/setup.en.md says the git pull goes under 要你做的' "$SETUP_EN"
has 'under 要你做的 each time' 'docs/setup.en.md says the two-clone manual step goes under 要你做的' "$SETUP_EN"
# The hands-on bullet of step 8 is a sibling of the loosening bullet and of the
# two parking rules above it, so the Release sentence after the blank line
# stays a paragraph of Design-level review items. As a top-level bullet it took
# that paragraph away from them. The pin is anchored at the line start, since
# the whole-sentence pin under "step 8 never picks an option" cannot see the
# indentation.
if grep -Eq '^  - An option that needs the owner'\''s own hands' "$SKILL" 2>/dev/null; then
  ok 'SKILL.md step 8: the hands-on bullet sits at the level of the two rules above it'
else
  bad 'SKILL.md step 8: the hands-on bullet sits at the level of the two rules above it' \
    "no line starts with two spaces and the hands-on bullet in ${SKILL#$ROOT/}"
fi
# The lead-in of the parking report says the supervisor reads its first
# section; the 现状 paragraph said it relays it verbatim, which is also what
# the rule below the table no longer says (only an error park's items are
# relayed one by one). Both now say the same thing.
without 'the first section the supervisor relays verbatim' \
  'SKILL.md no longer says the supervisor relays every first section verbatim' "$SKILL"
has 'because find-next'\''s supervisor reads its first section and keeper reads the two machine-readable lines' \
  'SKILL.md: the parking report lead-in says the supervisor reads its first section' "$SKILL"
has 'so the first section the supervisor reads and the two machine-readable lines keeper reads are untouched' \
  'SKILL.md: the 现状 paragraph says the supervisor reads the first section, as its lead-in does' "$SKILL"
# An ops step's rollback line names this machine next to the remote host, as
# the Ops tickets section of SKILL.md does: a local ops ticket never leaves
# this machine, which the Brief template's own new entry says.
without '远端改了什么、怎么回滚' 'find-next: the rollback line of an ops step no longer names the remote host alone' "$FIND_NEXT"
count_at_least '远端或本机改了什么、怎么回滚' 2 'find-next: both sentences on an ops step result name this machine too' "$FIND_NEXT"
without '远端改了什么、怎么回滚' 'Brief template: the rollback line no longer names the remote host alone' "$BRIEF_FIND_NEXT"
has '报告里写清远端或本机改了什么、怎么回滚' 'Brief template: the rollback line of the ops section names this machine too' "$BRIEF_FIND_NEXT"

# --- README's find-next bullets and docs/ai-agents.md's last rule follow the rules of 规格 #58 (r3: 主审补记 10、11) ---

# Two README sentences, older than 规格 #58, had been turned into wrong ones by
# its rules: the rest of a task ticket is no longer a checklist for the user —
# its steps go to a worker, the ops ones behind guardrails, and only identity,
# credentials or a physical action stay with the user — and the combined round
# is a decision round that reports and waits for no reply, after which the
# tracker is written. The intent is the same as the group above that keeps the
# user documents from calling the decision round a question round.
without 'a checklist for the rest' 'README no longer makes the rest of a task ticket a checklist for the user' "$ROOT/README.md"
has 'its steps go to a worker, the ops ones behind guardrails; only what needs your own identity, credentials or physical action becomes a checklist for you' \
  'README: the steps of a task ticket go to a worker, only identity, credentials or a physical action to the user' "$ROOT/README.md"
without 'all tracker writes wait for the combined round' 'README no longer says the tracker writes wait for the combined round' "$ROOT/README.md"
has 'decided in the combined decision round — a report that waits for no reply — and written to the tracker only after it has decided them' \
  'README: loose-ticket choices are decided by the round, which reports and waits for no reply' "$ROOT/README.md"
# docs/ai-agents.md still told every agent to ask before pushing, closing or
# publishing, while unattended landing — which asks nobody — has been the
# default since 规格 #58. The rule now names the Runs that keep their
# confirmations.
without '- Ask the user before pushing, closing issues, or publishing anything.' \
  'docs/ai-agents.md no longer tells every Run to ask before pushing' "$ROOT/docs/ai-agents.md"
has 'one started by typing `/implement-spec-split <n>` without `--auto-land`, or a Run of a batch started with `--no-auto-land`' \
  'docs/ai-agents.md keeps the confirmations to a typed Run and a --no-auto-land batch' "$ROOT/docs/ai-agents.md"
has 'An unattended Run that `launch-wave.sh` started — the default, with `--auto-land` — does not ask' \
  'docs/ai-agents.md says an unattended Run started by launch-wave does not ask' "$ROOT/docs/ai-agents.md"

# --- a Spec left with nothing but its loose source ticket (票 #99; 第 56 条遗留 ①) ---

# A loose source ticket is not an execution Ticket (票 #83), so a Spec whose
# open Tickets are all source tickets has nothing an implementer may take —
# the gap #91 left open on purpose. pipeline-status.sh keeps such a Spec out
# of 可以实现 and --order and lists it under 有规格、未拆票 (`--graph`:
# `source_only: true`, status `needs_tickets`), where it waits for /to-tickets
# like a Spec that names no implementation. The four sentences that say so are
# pinned whole: step 0 rule 3 keeps the rule as the backstop while find-next
# no longer starts the Spec in every wave; find-next's report leaves it out of
# group A and puts it in group B (one pin each); the glossary entry says where
# the Spec is listed. (#99 review r2, Spec (a)1: the fifth consumer place of
# the issue.)
has 'The same for a Spec left with nothing but its loose source ticket (票 #99): `pipeline-status.sh` keeps it out of 可以实现 and `--order` and lists it under 有规格、未拆票 for `/to-tickets`, so find-next no longer starts it in every wave only to release it here; the rule stays as the backstop for the same late-change case.' \
  'SKILL.md step 0 rule 3: a source-only Spec is kept out by pipeline-status.sh, the rule stays as the backstop' "$SKILL"
has 'A. 正在实现 / 可以实现（搁置票、待定票不算待实现；开票全是散源票的规格也不在此）' \
  'find-next report group A leaves a source-only Spec out' "$FIND_NEXT"
has 'B. 有规格、未拆票 → /to-tickets（含开票全是散源票的规格：散源票不是执行票，先拆出执行票）' \
  'find-next report group B lists the source-only Specs under 有规格、未拆票' "$FIND_NEXT"
has 'A Spec whose open tickets are all loose source tickets (shelved or human ones beside them) therefore has nothing to implement yet: `pipeline-status.sh` keeps it out of 可以实现 and `--order` and lists it under 有规格、未拆票 (`--graph`: `source_only: true`, status `needs_tickets`), waiting for `/to-tickets` to split execution tickets under the Spec.' \
  'GLOSSARY: a source-only Spec is kept out of 可以实现 and listed under 有规格、未拆票' "$GLOSSARY"

# --- the one-off cleanup of a claim=interrupted worktree (票 #132; 规格 #131) ---

# 规格 #131 (拍板 B) left the cleanup of a Spec whose `claim.sh status` still
# reads interrupted as a procedure rather than code: `sweep-worktrees.sh` and
# `claim.sh` keep their behaviour, so the exit is a one-page checklist a person
# runs by hand. Those worktrees sit behind the claim keep line and never reach
# the sweep; the keeper cannot clear them. The checklist is discoverable from
# find-next's 总控 section (one line, next to the 用途 paragraph and outside
# the numbered steps, since it is not part of the advance loop) and from
# MAINTAINING 第 68 条's 本机现状 (a dated note -- not pinned here, by 拍板 i;
# the only MAINTAINING reads in this script are 票 #111's keeper three).
# Pinned whole: the five section
# titles (证据格式 heads the seven-field table), the key sentences of steps 1,
# 2, 3, 7 and 8, the no-bypass sentence, both rollback commands and the -fix /
# branch-only scope, so that an edit cannot drop them silently. The 数量 is
# deliberately not pinned as a number: the checklist says it is taken from the
# dry run each time.
has '按 `docs/interrupted-worktree-cleanup.md` 的一页清单手工做' \
  'find-next 总控 points a claim=interrupted cleanup at the checklist' "$FIND_NEXT"
has 'claim=interrupted' 'find-next 总控 line names the claim=interrupted trigger' "$FIND_NEXT"
for section in '## 盘点来源|the checklist has the 盘点来源 section' \
  '## 证据格式|the checklist has the 证据格式 section' \
  '## 清理顺序|the checklist has the 清理顺序 section' \
  '## 回滚|the checklist has the 回滚 section' \
  '## -fix 与无工作区分支|the checklist has the -fix and branch-only section'; do
  has "${section%%|*}" "${section#*|}" "$CLEANUP_DOC"
done
has '`result.truncated === true` → 输出被截断、覆盖范围不可信，保留并报告' \
  'the checklist keeps everything when orca worktree ps is truncated' "$CLEANUP_DOC"
has '有认领（claim.sh status #N：interrupted），不删' \
  'the checklist takes its list from the dry run keep line of a claim=interrupted Spec' "$CLEANUP_DOC"
has '本文不写死工作区数量，每次执行现取' 'the checklist says the count is taken each time, never written down' "$CLEANUP_DOC"
has '**`status --porcelain` 全空**：工作区里没有未提交或未跟踪的更改' \
  'the checklist gates step 1 on an empty status --porcelain' "$CLEANUP_DOC"
has '`liveTerminalCount > 0` 或 `hasAttachedPty === true`' \
  'the checklist carries the worktree-level liveness rule' "$CLEANUP_DOC"
has '`run.json` 若写 `phase=parked`，不在范围、保留并报告' \
  'the checklist keeps a parked Spec Run root out of scope in step 3' "$CLEANUP_DOC"
has '一律 `git symbolic-ref refs/remotes/origin/HEAD`' \
  'the checklist reads the default branch through origin/HEAD only' "$CLEANUP_DOC"
has '不绕过任何检查、不用 `-D`、`worktree remove` 不带 force、不 fetch' \
  'the checklist forbids bypassing a check, -D, force and fetch' "$CLEANUP_DOC"
has 'git branch <分支> <删除前 SHA>' 'the checklist gives the first rollback command' "$CLEANUP_DOC"
has 'git worktree add <路径> <分支>' 'the checklist gives the second rollback command' "$CLEANUP_DOC"
has '出现未列过的该规格号 interrupted keep 行，就意味着同一认领下另有工作区存活' \
  'the checklist gives step 7 a sweep self-check that can fail' "$CLEANUP_DOC"
has '在目标仓主检出里跑 `bash <skill>/scripts/claim.sh release <n>` 清掉记录文件' \
  'the checklist offers the optional claim.sh release step' "$CLEANUP_DOC"
has '无工作区、不在本次范围' 'the checklist leaves a branch-only spec-* out of scope explicitly' "$CLEANUP_DOC"

# --- L1 is a manual diagnostic, not step 0's preflight (票 #147; 规格 #146) ---
without "run the executor's preflight" 'SKILL.md no longer runs a preflight from a Run' "$SKILL"
has "step 2's first exploration dispatch (the research route) is the first real route test" 'SKILL.md step 0 makes the first exploration dispatch the first route test' "$SKILL"
without '--only L1`）失败时' 'find-next no longer lists an L1 preflight failure as a report trigger' "$FIND_NEXT"

# --- the No-subscription preset of grill-router's SKILL.md (票 #106) ---

# grill-router's SKILL.md tells the user what the preset does and how to undo
# it with the existing reset (each stage back to its default), never a new
# subcommand; the step 2 command line names the preset command next to use and
# migrate. Pinned whole, so a later edit cannot quietly drop the reset.
GRILL_ROUTER=$ROOT/grill-router/SKILL.md
# The bare-model and profile-only rules read the stage's verified catalog (票
# #169): glm-5.3 where the stage lists it, glm-5.4 where it does not.
has '用户只说模型没说档案：按该阶段当前档案的已验证目录（`stage-route.sh --help` 的 Verified catalog 一节，只读）配' \
  'grill-router: the bare-model rule reads the stage'"'"'s verified catalog' "$GRILL_ROUTER"
has '调研起草是 `codex-glm`，审查、诊断、实现是 `claude-glm`' \
  'grill-router: the bare-model rule names claude-glm for the three work stages' "$GRILL_ROUTER"
has '用户只说了档案没说模型：按该阶段当前档案的已验证目录选模型（目录以 `stage-route.sh --help` 的 Verified catalog 一节为准，只读）——`claude` 配 `opus`，`codex-deepseek` 和 `claude-deepseek` 配 `deepseek-flash`，`codex-glm` 配 `glm-5.3`，`claude-glm` 配 `glm-5.3`，该阶段目录里没有 `claude-glm/glm-5.3`（例如讨论阶段）时配 `glm-5.4`；目录里没有能配的组合就不改并告诉用户。' \
  'grill-router: the profile-only rule picks glm-5.3, and glm-5.4 where the stage has no glm-5.3' "$GRILL_ROUTER"
has '「没有 Claude 订阅」「无订阅预设」「no-claude-subscription」：运行 `stage-route.sh preset no-claude-subscription`。它把档案为 `claude` 的路由（讨论、审查、诊断的默认，以及表里其它的 `claude` 行）一律改成 `claude-glm/glm-5.3/high`，其他路由不动，仍受已验证目录约束；没有 Claude 订阅的机器用它，讨论、审查、诊断不会去调 Opus。' \
  'grill-router: the skill says what the No-subscription preset does' "$GRILL_ROUTER"
has '还原就是对讨论、审查、诊断逐个设回各阶段默认：`use design=claude/opus/high`、`use review=claude/opus/high`、`use diagnosis=claude/opus/high`，其它自定义路由不动。' \
  'grill-router: the skill gives the reset as use to each default' "$GRILL_ROUTER"
has '没有 Claude 订阅时换成 `preset no-claude-subscription`，它不带阶段，也不带 `--until`/`--for`。' \
  'grill-router: step 2 names the preset command next to use and migrate' "$GRILL_ROUTER"
has 'No-subscription preset 也这样还原：对讨论、审查、诊断各设一次默认。' \
  'grill-router: the 切回 rule covers the preset' "$GRILL_ROUTER"
# 规格 #179 / 票 #180: a partially applied use tells the user what was refused
# and the alternative, but never substitutes or reruns on its own. Pinned in
# both step 2 (next to the exit-code 64 rule) and step 3 (next to the warning
# transcript rule).
has '把 stderr 原样告诉用户。stderr 有被拒阶段时，原样转述并把替代写法转告用户，可问用户要不要按替代写法再设；不擅自替换、不自动重跑。其他非 0 退出码' \
  'grill-router: step 2 relays a refused stage and its alternative without substituting' "$GRILL_ROUTER"
has '也原样转述。stderr 有被拒阶段时，原样转述并把替代写法转告用户，可问用户要不要按替代写法再设；不擅自替换、不自动重跑。空一行' \
  'grill-router: step 3 relays a refused stage and its alternative without substituting' "$GRILL_ROUTER"

# --- the launchers come from this repository (规格 #104 票 #109, ADR 0005) ---

# The two setup guides used to send the reader to the author's private launchers
# (`~/ops/services/claude-flash`, /opt/homebrew/bin/openclaude, a zsh script to
# copy, "Stage 4 targets mini6 only"). The repository now ships them, install.sh
# installs them, and the key comes from an environment variable or the
# conventional key file. Pinned whole where a later edit could quietly bring the
# private paths back; the README Requirements and Install sections name the same
# launchers.
without '本阶段只适配 mini6' 'docs/setup.md: Stage 4 no longer targets mini6 only' "$ROOT/docs/setup.md"
without 'This stage targets mini6 (macOS) only' 'docs/setup.en.md: Stage 4 no longer targets mini6 only' "$ROOT/docs/setup.en.md"
without '#!/bin/zsh' 'docs/setup.md: the DeepSeek launcher is no longer a zsh script to copy' "$ROOT/docs/setup.md"
without '#!/bin/zsh' 'docs/setup.en.md: the DeepSeek launcher is no longer a zsh script to copy' "$ROOT/docs/setup.en.md"
without '~/ops/services/claude-flash' "docs/setup.md no longer names the author's private launcher directory" "$ROOT/docs/setup.md"
without '~/ops/services/claude-flash' "docs/setup.en.md no longer names the author's private launcher directory" "$ROOT/docs/setup.en.md"
without '/opt/homebrew/bin/openclaude' "docs/setup.md no longer names the author's openclaude symlink" "$ROOT/docs/setup.md"
without '/opt/homebrew/bin/openclaude' "docs/setup.en.md no longer names the author's openclaude symlink" "$ROOT/docs/setup.en.md"
without '~/ops/state/claude-glm/apikey' 'docs/setup.md: the key file is the repository-wide convention' "$ROOT/docs/setup.md"
without '~/ops/state/claude-glm/apikey' 'docs/setup.en.md: the key file is the repository-wide convention' "$ROOT/docs/setup.en.md"
has '启动器由仓库提供，`./install.sh` 把它们装到 PATH（ADR 0005）' 'docs/setup.md: Stage 4 says the repository provides the launchers' "$ROOT/docs/setup.md"
has 'The launchers are provided by the repository and `./install.sh` puts them on PATH (ADR 0005)' 'docs/setup.en.md: Stage 4 says the repository provides the launchers' "$ROOT/docs/setup.en.md"
has 'implement-spec-split/keys/zhipu' 'docs/setup.md: the key file is the conventional one' "$ROOT/docs/setup.md"
has 'implement-spec-split/keys/zhipu' 'docs/setup.en.md: the key file is the conventional one' "$ROOT/docs/setup.en.md"
has '`openclaude` 垫片已经指向 `claude-flash`' 'docs/setup.md: install installs the openclaude shim' "$ROOT/docs/setup.md"
has 'the `openclaude` shim install.sh made already points at `claude-flash`' 'docs/setup.en.md: install installs the openclaude shim' "$ROOT/docs/setup.en.md"
has '`claude-deepseek` 启动器由仓库提供' 'docs/setup.md: the DeepSeek launcher comes from the repository' "$ROOT/docs/setup.md"
has 'The `claude-deepseek` launcher is provided by the repository' 'docs/setup.en.md: the DeepSeek launcher comes from the repository' "$ROOT/docs/setup.en.md"
has 'Launcher scripts.' 'README: install also installs the launchers' "$ROOT/README.md"
has 'on PATH the launchers this repository installs' 'README: the Requirements name the three launchers' "$ROOT/README.md"

# --- keeper comes from this repository (规格 #104 票 #111) ---

# The keeper's schedule used to be the author's launchd service in
# ~/ops/services/spec-keeper and its state lived under ~/ops. The repository
# installs it now, opt-in (`./install.sh --keeper`), and its state and log moved
# to ~/.local/state/implement-spec-split. Pinned where a later edit could bring
# the private paths back.
without '~/ops/services/spec-keeper' "SKILL.md no longer names the author's keeper service directory" "$SKILL"
has './install.sh --keeper' 'SKILL.md: install.sh --keeper installs the keeper' "$SKILL"
has '~/.local/state/implement-spec-split/' 'SKILL.md: the keeper state directory is the repository one' "$SKILL"
without '~/ops/services/spec-keeper' "MAINTAINING no longer names the author's keeper service directory" "$ROOT/MAINTAINING.md"
without '~/ops/state/spec-keeper' "MAINTAINING: the keeper pause flag left ~/ops" "$ROOT/MAINTAINING.md"
has './install.sh --keeper' 'MAINTAINING: the keeper is installed by install.sh --keeper' "$ROOT/MAINTAINING.md"
has './install.sh --keeper' 'docs/setup.md: the keeper is installed by install.sh --keeper' "$ROOT/docs/setup.md"
has '~/.local/state/implement-spec-split/' 'docs/setup.md: the keeper state directory is the repository one' "$ROOT/docs/setup.md"
has './install.sh --keeper' 'docs/setup.en.md: the keeper is installed by install.sh --keeper' "$ROOT/docs/setup.en.md"
has '~/.local/state/implement-spec-split/' 'docs/setup.en.md: the keeper state directory is the repository one' "$ROOT/docs/setup.en.md"

# --- quota recovery re-dispatches the failed dispatch, not an L1 preflight (规格 #146 票 #148) ---

# The probe used to reuse the step-0 L1 preflight, which tested a path no Run
# took; ticket #148 made it retry the dispatch that failed instead. Only the new
# wording is pinned here: the old one ("every 30 minutes run the executor's
# preflight") is a strict superstring of 票 #147's needle ("run the executor's
# preflight"), so a text that brought it back would fail that pin, and a second
# `without` for it could never fail on its own (票 #79 r3 dropped such a check).
has 're-dispatch the failed dispatch in the background' 'SKILL.md: quota recovery re-dispatches the failed dispatch' "$SKILL"

# --- step 7 carries a one-decision loose ticket's code/docs change to an implementation ticket (票 #161; 规格 #153) ---

# A one-decision loose ticket used to be closed at once with no one to
# implement the change. Step 7 now makes its Resolution carry a
# 落地改动清单（开实现票承接） section and, when the list is not empty, opens a
# mapless `ready-for-agent` carry-over ticket in the same round whose number is
# commented back before the decision ticket closes. The rule sentence and the
# example's section heading are pinned apart, so deleting either turns exactly
# one check red; the old one-liner is a `without` so it cannot return. The
# GLOSSARY rule sentence and the triage brief's cost wording carry the same
# rule to the worker and the glossary.
has '含代码/文档改动的，Resolution 必须带一节「落地改动清单（开实现票承接）」' \
  'find-next step 7 requires a carry-over change list in the Resolution' "$FIND_NEXT"
has '## 落地改动清单（开实现票承接）' \
  'find-next step 7 example writes the carry-over change-list heading' "$FIND_NEXT"
# The 回填 comment is what lets a closed decision ticket lead to its 承接实现票
# (User Story 4); pinned on its own so deleting the clause turns one check red.
has '关票前在决策票下评论一行「落地票：#<票号>」回填，再关决策票' \
  'find-next step 7 comments the carry-over ticket number back before closing' "$FIND_NEXT"
without '「单个决策」按推荐拍板后写 Resolution、关票' \
  'find-next step 7 no longer closes a one-decision loose ticket on adoption alone' "$FIND_NEXT"
has 'a non-empty list opens in the same round a mapless `ready-for-agent` carry-over implementation ticket' \
  'GLOSSARY: Loose ticket triage carries the one-decision code/docs rule' "$GLOSSARY"
has '要改仓库里的代码或文档就逐项点名改动落点' \
  'find-next brief-loose names the change points of a decision option' "$BRIEF_LOOSE"

# --- a carry-over ticket waits for next round's drafting, not this round's rescan (票 #162; 规格 #153) ---

# 票 #161 opens the carry-over ticket in step 7; #162 closes the loop. Step 8
# keeps the freshly opened ticket out of that round's rescan — it is recognized
# by its first line 来源决策：#N — step 4 and the triage brief send it to
# 直接起草规格 next round (the same sentence, pinned on both sides), and step
# 11 reports 本轮承接实现票. The routing sentence appears in SKILL.md and the
# brief, each pinned on its own, so deleting any one pinned sentence turns
# exactly its own check red.
has '第 7 步新开的承接实现票不进本轮再扫描' \
  "find-next step 8 keeps a carry-over ticket out of this round's rescan" "$FIND_NEXT"
has '接着列「**本轮承接实现票**」：决策票号 → 承接票号' \
  'find-next step 11 reports this round carry-over tickets' "$FIND_NEXT"
has '承接实现票（票面已有「要做的」「验收标准」两节' \
  'find-next step 4 routes a carry-over ticket to 直接起草规格' "$FIND_NEXT"
has '承接实现票（票面已有「要做的」「验收标准」两节' \
  'find-next brief-loose routes a carry-over ticket to 直接起草规格' "$BRIEF_LOOSE"

# --- the default-value sentences follow glm-5.3 across the documents (规格 #167 审查修复 r2; Standards 3) ---

# The second review of 规格 #167 found the default-value sentences changed by
# 337a0c9 had no `has` pin, so a later edit could quietly put a 5.4 back and
# nothing would go red. Each is pinned whole on the sentence the fix left (not
# on a line number), grouped here so switching a default back to 5.4 fails.
has 'default `glm-5.3`, effort `high`' \
  'SKILL.md: the codex-worker bullet defaults to glm-5.3 at high effort' "$SKILL"
has 'Both default to `glm-5.3` with effort `high`' \
  'SKILL.md: the Stage route paragraph defaults both stages to glm-5.3 at high effort' "$SKILL"
has '两者默认都是 glm-5.3 / high' \
  'find-next: the Stage route bullet defaults both stages to glm-5.3 / high' "$FIND_NEXT"
has '默认都是 glm-5.3 / high' \
  'global-claude-md template: the codex worker defaults to glm-5.3 / high' "$ROOT/templates/global-claude-md.md"
has 'both default to glm-5.3 / high' \
  'global-claude-md.en template: the codex worker defaults to glm-5.3 / high' "$ROOT/templates/global-claude-md.en.md"
has '调研起草 `codex-glm` / glm-5.3 / high；实现 `claude-glm` / glm-5.3 / high' \
  'docs/setup.md: the six-stage default table lists glm-5.3 for research and implementation' "$ROOT/docs/setup.md"
has 'research `codex-glm` / glm-5.3 / high; implementation `claude-glm` / glm-5.3 / high' \
  'docs/setup.en.md: the six-stage default table lists glm-5.3 for research and implementation' "$ROOT/docs/setup.en.md"
has 'glm-5.3 today' \
  'GLOSSARY: the Worker model entry names glm-5.3 as today'"'"'s model' "$GLOSSARY"
has 'the review, diagnosis and design Stages to with `/grill-router` (today glm-5.3)' \
  'GLOSSARY: the Judgment model entry names glm-5.3 as today'"'"'s model' "$GLOSSARY"
has 'moved to `claude-glm` on glm-5.3, the other routes are left alone, and resetting the routes undoes it' \
  'GLOSSARY: the No-subscription preset entry targets glm-5.3 and stays single-valued' "$GLOSSARY"
has '（2026-12-05 注：此前预设目标是 glm-5.4；旧预设写出的三行 glm-5.4 表不再算预设已开，doctor 点名并给出切换命令）' \
  'GLOSSARY: the No-subscription preset entry carries the 2026-12-05 date note' "$GLOSSARY"
has '开出的是 glm-5.3 会话（Orca 终端里跑对应的启动器，例如 `claude-glm --model '"'"'glm-5.3[1m]'"'"' --effort high`——模型参数要带引号，zsh 下裸 `glm-5.3[1m]` 会被当 glob 报 `no matches found`；界面 mock 由它自己做，不派 worker）' \
  'docs/setup.md: the Design-session example runs glm-5.3 with a quoted model' "$ROOT/docs/setup.md"
has 'open a glm-5.3 session (an Orca terminal running that launcher, e.g. `claude-glm --model '"'"'glm-5.3[1m]'"'"' --effort high`' \
  'docs/setup.en.md: the Design-session example runs glm-5.3 with a quoted model' "$ROOT/docs/setup.en.md"
has '旧的无订阅预设表（`design`、`review`、`diagnosis` 三行都是 `claude-glm/glm-5.4/high`）不再算预设已开，分工标记检查照常判定；`doctor` 会点名并给出切换命令 `stage-route.sh preset no-claude-subscription`。' \
  'docs/setup.md: the upgrade note names the old preset table and the switch command' "$ROOT/docs/setup.md"
has 'An old No-subscription preset table (design, review and diagnosis all on `claude-glm/glm-5.4/high`) no longer counts as the preset on, and the division-marker check stands as usual; `doctor` names it and gives the switch command `stage-route.sh preset no-claude-subscription`.' \
  'docs/setup.en.md: the upgrade note names the old preset table and the switch command' "$ROOT/docs/setup.en.md"
has '/grill-router use review=claude-glm/glm-5.3/high design=claude-glm/glm-5.4/high' \
  'README: the Opus-quota fallback sets review to glm-5.3 and design to glm-5.4' "$ROOT/README.md"
has '| 模型 | GLM-5.3，经本地代理 |' \
  'docs/setup.md: the verification table lists glm-5.3 as the model' "$ROOT/docs/setup.md"
has '| Model | GLM-5.3, through a local proxy |' \
  'docs/setup.en.md: the verification table lists glm-5.3 as the model' "$ROOT/docs/setup.en.md"
has '路由：审查（review）claude-glm / glm-5.3 / medium · <time>' \
  'SKILL.md: the findings first-line example names a glm-5.3 review' "$SKILL"
has '路由：审查（review）claude-glm / glm-5.3 / high（强度未生效）· <时间>（会话内子代理）' \
  'find-next: the in-session first-line example names a glm-5.3 review' "$FIND_NEXT"
has '路由：审查（review）claude-glm / glm-5.3 / medium · <时间>' \
  'find-next: the findings first-line example names a glm-5.3 review' "$FIND_NEXT"
has 'use design=claude-glm/glm-5.4/high review=claude-glm/glm-5.3/medium' \
  'grill-router: the two-setting example keeps design on glm-5.4 and review on glm-5.3' "$ROOT/grill-router/SKILL.md"

# --- what close-self leaves behind (票 #190; 规格 #189) -----------------------

# Step 10's close-self paragraph says the script appends its decisions, and a
# worktree removal's exit code and output, to <Spec Run root>/close-self.log
# before it closes the terminal; the Spec Run root entry lists that log among
# the Run's files. Each pin is on what this ticket added, so deleting either
# sentence turns its check red.
has 'Before it closes the terminal it appends what it decided — the exit it took and why, including that its own Spec worktree is left for Landed cleanup — to `<Spec Run root>/close-self.log`, so a Run that dies can still be read afterwards.' \
  'SKILL.md: close-self appends its decisions before closing the terminal' "$SKILL"
has 'to `<Spec Run root>/close-self.log`' \
  'SKILL.md: close-self writes the log under the Spec Run root' "$SKILL"
has 'the `close-self.log` the closing session appends its last decisions to' \
  'GLOSSARY: the Spec Run root entry lists close-self.log' "$GLOSSARY"

# --- the temporary landing worktree's cleanup is checked (票 #191; 规格 #189) --
# Step 9.3 removes the temporary land-<n> worktree and says the close-self step
# checks whether it is gone and records the cleanup result in its log. The pin
# is on the sentence this ticket added, so deleting it turns the check red.
has 'The close-self step checks whether it is gone and records the cleanup result in its log.' \
  'SKILL.md: close-self checks and records the land worktree cleanup' "$SKILL"

# --- landing leftovers are named at both trigger points (票 #192; 规格 #189) ---
# The supervisor section tells the session that a --next-wave run relays the
# naming lines it prints itself, and that only before the ALL_DONE summary does
# it run the read-only --list-leftovers switch and relay that output; the pin is
# on the sentence this ticket added, so deleting it turns the check red.
has '残留点名：`--next-wave` 补开下一波时，它自己输出的点名行（landing 收尾遗留的 `spec-<n>` / `land-<n>` 工作区逐行输出为 ` #<n>（残留工作区：…；close-self：<exit>/<reason>）`；close-self 的最后一行为 `deferred_to_landed_cleanup`（规格工作区留给 Landed cleanup）时输出 ` #<n>（残留工作区：…；等待 keeper 清理）`；keeper 跑过一轮、日志里有 sweep 决定行（`landed_cleanup=kept` / `*_failed`）时，不论 close-self 的最后一行为何，点名都再带上 `；sweep 保留理由：…` 或 `；sweep 删除失败：<step> rc=<n>`）原样转述进给用户读的进度行；`ALL_DONE` 总结前才运行 `launch-wave.sh --repo <owner/name> --list-leftovers` 只读开关，把它的输出同样原样转述进总结。这些行都不改写、不省略。' \
  'find-next: the two trigger points relay the landing leftover naming to the user' "$FIND_NEXT"

# --- test-all.sh runs in parallel with a serial group (票 #194; 规格 #193) -----
# MAINTAINING's 自测 entry now describes the default parallelism, -j, and the
# serial group; each pin is on a sentence this ticket added, so deleting one (or
# dropping a serial member) turns a check red.
has '`test-all.sh` 默认按 `max(1, 核数的一半)` 并行，`-j N` 指定并行度、裸 `-j` 用默认、`-j 1` 退回逐项串行' \
  'MAINTAINING 自测: test-all.sh runs in parallel with -j and a serial -j 1 fallback' "$ROOT/MAINTAINING.md"
has '会写共享状态的套件（`test-doctor.sh`、`test-design-session.sh`、`selftest-codex.sh --only V1`、`test_scan.py`）归入串行组，排在所有并行套件之后逐个运行' \
  'MAINTAINING 自测: the shared-state suites form the serial group' "$ROOT/MAINTAINING.md"

# --- the Release trusts CI clearance (票 #196; 规格 #193) --------------------
# GLOSSARY's Release entry now says a CI clearance can stand in for the local
# self-tests and points at the CI clearance entry; MAINTAINING 第 66 条 records
# the same judgement and the test-all.sh -j fallback. Each pin is on a sentence
# this ticket added, so deleting any of them turns the check red.
has 'a **CI clearance** (see **CI clearance**) can stand in for them: when the required Ubuntu and macOS CI jobs succeeded on the very commit about to be tagged the local run is skipped' \
  'GLOSSARY: the Release entry lets a CI clearance stand in for the self-tests' "$GLOSSARY"
has '（2026-12-06 注，票 #196：自测闸门先看 **CI clearance**' \
  'MAINTAINING 第 66 条: the Release gate looks for a CI clearance first' "$ROOT/MAINTAINING.md"
has '退回本机时直接调用 `scripts/test-all.sh -j` 并以它的退出码为准' \
  'MAINTAINING 第 66 条: the fallback runs test-all.sh -j and takes its exit code' "$ROOT/MAINTAINING.md"

# --- "the checkout the script runs from" is not the main checkout (票 #226; 规格 #225) —
# The main checkout is the checkout install.sh may write from — the platform layer's
# main working tree of a linked worktree, or the directory itself when it is not
# one — while the checkout a script happens to run from is called "the checkout
# the script runs from / 运行脚本的 checkout". GLOSSARY words the split, and the
# four user documents no longer carry the old identity. Each pin is on text this
# ticket added or removed, so deleting the entry or bringing an old sentence back
# turns the check red. (The installer's own old sentence belongs to ticket #227.)
has '**Main checkout (主 checkout)**:' \
  'GLOSSARY: the Main checkout entry is defined' "$GLOSSARY"
without '以自己所在的 checkout 为主 checkout' \
  'docs/setup.md: the old sense of main checkout is gone' "$ROOT/docs/setup.md"
without 'takes the checkout it runs in as the main checkout' \
  'docs/setup.en.md: the old sense of main checkout is gone' "$ROOT/docs/setup.en.md"
without 'The main checkout is the one the script runs from' \
  'README: the old sense of main checkout is gone' "$ROOT/README.md"
without 'the script takes the checkout it runs in as the main checkout' \
  'SKILL.md: the old sense of main checkout is gone' "$SKILL"

# --- install.sh refuses a checkout it may not write from (票 #205; 规格 #199) —
# Every run that writes refuses a linked worktree, a checkout off main and a
# detached HEAD; --allow-worktree is owner-only and rescues the ordinary install
# only, never --keeper. The three bracketed usage lines carry the flag together,
# and the README and both setup documents say who may pass it. Each pin is on
# text this ticket added, so deleting or changing it turns the check red.
has 'Only the owner may pass it; agents must not.' \
  'install.sh help: --allow-worktree is owner-only' "$ROOT/install.sh"
count_at_least './install.sh [--check] [--json] [--allow-worktree] [--help] [--keeper [--uninstall]]' 3 \
  'install.sh: all three usage lines carry --allow-worktree' "$ROOT/install.sh"
has 'Without `--check`, the install refuses (exit 2, after naming the reason) a linked worktree, a checkout that is not on `main`, and a detached HEAD' \
  'README: the install refuses a linked worktree, an off-main checkout and a detached HEAD' "$ROOT/README.md"
has '`--allow-worktree` is the escape hatch of the ordinary install only (never `--keeper`)' \
  'README: --allow-worktree never rescues the keeper' "$ROOT/README.md"
has 'Only the owner may pass it; agents must not.' \
  'README: --allow-worktree is owner-only' "$ROOT/README.md"
has '当前在 `main` 分支上、不是 detached HEAD；不带 `--check` 的安装否则以退出码 2 拒绝' \
  'docs/setup.md: the install needs the main checkout on main' "$ROOT/docs/setup.md"
has '`./install.sh --json` 单独出现仍是安装形态，照常受这份主 checkout 判定' \
  'docs/setup.md: --json alone is an install shape under the judgment' "$ROOT/docs/setup.md"
has '`--allow-worktree` 只给普通安装的 owner 用，只跳过默认安装段的判定：仅 owner 可传、代理不得传' \
  'docs/setup.md: --allow-worktree is owner-only for the ordinary install' "$ROOT/docs/setup.md"
has 'must have `main` checked out, and must not be a detached HEAD; without `--check` the install otherwise refuses with exit 2' \
  'docs/setup.en.md: the install needs the main checkout on main' "$ROOT/docs/setup.en.md"
has '`./install.sh --json` alone is still an install shape and stays subject to that main-checkout judgment' \
  'docs/setup.en.md: --json alone is an install shape under the judgment' "$ROOT/docs/setup.en.md"
has '`--allow-worktree` is owner-only and skips only the judgment of the ordinary install: only the owner may pass it; agents must not.' \
  'docs/setup.en.md: --allow-worktree is owner-only for the ordinary install' "$ROOT/docs/setup.en.md"

# --- the installer's own checkout is not the main checkout (票 #227; 规格 #225) —
# 主 checkout now keeps only the guard's sense. install.sh defines the checkout it
# runs from as such and says so in its user output, while the --json key
# mainCheckout keeps its name, order and value. Each pin is on text changed here,
# so restoring the old sentence (or weakening a pin) turns the check red.
without '主 checkout = 运行本脚本的那份 checkout' \
  'install.sh: the old "主 checkout = the checkout the script runs from" sentence is gone' "$ROOT/install.sh"
has '运行脚本的 checkout 指运行本脚本的那份 checkout（脚本所在目录的仓库根，按物理路径）' \
  'install.sh: the checkout the script runs from is defined as such' "$ROOT/install.sh"
has 'mainCheckout 是历史键名' \
  'install.sh: the --json shape marks mainCheckout as a historical key name' "$ROOT/install.sh"
has '运行脚本的 checkout：%s' \
  'install.sh: the human output labels the checkout the script runs from' "$ROOT/install.sh"
# The renamed installer and doctor wording (票 #227 selection A): each old phrase
# is gone from the fixed points, so restoring it turns the matching check red.
without '已指向主 checkout' \
  'install.sh: the old "已指向主 checkout" wording is gone' "$ROOT/install.sh"
without '（主 checkout 是 ${target}）' \
  'install.sh: the old "（主 checkout 是 ${target}）" wording is gone' "$ROOT/install.sh"
without '（主 checkout 是 ${target}）' \
  'scripts/doctor.sh: the old "（主 checkout 是 ${target}）" wording is gone' "$ROOT/scripts/doctor.sh"
without '(the main checkout is ${target})' \
  'scripts/doctor.sh: the old "(the main checkout is ${target})" wording is gone' "$ROOT/scripts/doctor.sh"

# --- 票 #261: the CI evidence upload step -------------------------------------
# The workflow uploads the run's evidence after the test step whatever its
# outcome: without `if: always()` a red Windows job would never reach the
# upload, which is exactly the run whose logs matter. The artifact name must
# name the platform, because the evidence command downstream consumes the
# Windows artifact by name, and the path must be the fixed evidence directory
# test-all.sh writes (TEST_ALL_EVIDENCE_DIR) rather than its random mktemp
# scratch. Each pin is on text this ticket added; removing any turns the check
# red.
has 'if: always()' \
  'test.yml: the evidence upload runs even when the test step fails' "$TEST_WORKFLOW"
has 'actions/upload-artifact@v4' \
  'test.yml: the evidence upload uses upload-artifact v4' "$TEST_WORKFLOW"
has 'name: test-evidence-${{ matrix.os }}' \
  'test.yml: the evidence artifact name tells the platforms apart' "$TEST_WORKFLOW"
has 'TEST_ALL_EVIDENCE_DIR: ${{ runner.temp }}/test-evidence' \
  'test.yml: the test step writes its evidence to a fixed path' "$TEST_WORKFLOW"
has 'path: ${{ runner.temp }}/test-evidence' \
  'test.yml: the upload takes the fixed evidence directory' "$TEST_WORKFLOW"

# --- 票 #263: platform CI evidence drives the close (规格 #252) ----------------
# An enabled Spec (a standalone `平台 CI：Windows` line in its body) makes the
# merger defer every close and print a machine-readable status; the session then
# runs the evidence command and closes through `merge-ticket.sh --close-only`,
# which keeps item 6's guard. `frontier.sh` moves a merged-but-open Ticket to
# `# blocked` with `（等平台 CI 证据）`, and landing-check.sh still counts it
# `# open`. Each pin is on a sentence this ticket added, so deleting one turns
# the check red.
has '**On an enabled Spec** — one whose body carries a standalone `平台 CI：Windows` line' \
  'SKILL.md step 5 says the merger reads an enabled Spec body itself' "$SKILL"
has 'merge-ticket: platform_ci=deferred spec=<n> ticket=<m> reason=<enabled|body-unreadable|no-spec-number>' \
  'SKILL.md step 5 quotes the deferred status format' "$SKILL"
has 'merge-ticket.sh --close-only --worktree <integration worktree> --integration spec-<n> --close-ticket <m> --sidecar <its sidecar> --evidence-sha <sha>' \
  'SKILL.md step 5 gives the --close-only invocation with --evidence-sha' "$SKILL"
has 'the frontier lists it under `# blocked` as `（等平台 CI 证据）`' \
  'SKILL.md says the frontier lists a merged-but-open Ticket under # blocked' "$SKILL"
has 'a merged Ticket is not hand-closed, however it merged' \
  'SKILL.md step 5 does not hand-close any merged Ticket on an enabled Spec' "$SKILL"
has 'a merged Ticket under `# open` waits for platform CI evidence' \
  'SKILL.md step 9 does not hand-close a merged Ticket waiting for evidence' "$SKILL"
has 'Closed tickets count as already merged; only the open ones form the frontier. An open Ticket already merged into the integration branch' \
  'SKILL.md Recovery says a merged-but-open Ticket is not re-dispatched' "$SKILL"
has '（2026-12-08 注，票 #263：启用规格（正文独立一行 `平台 CI：Windows`）下，merger 在测试通过后不关票' \
  'MAINTAINING 第 55 条: the close is deferred for an enabled Spec' "$ROOT/MAINTAINING.md"
has '84. **2026-12-08：平台 CI 证据接入关票——merger 延迟关票、共用关票路径与前沿口径' \
  'MAINTAINING 第 84 条: the platform CI close decision is recorded' "$ROOT/MAINTAINING.md"
has '`--close-only`（`merge-ticket.sh --close-only --worktree <集成工作区> --integration spec-<n> --close-ticket <m> --sidecar <该票 sidecar>`，`--close-ticket` 可重复，`--report` 亦可替代 `--sidecar`；必传 `--evidence-sha <sha>`' \
  'MAINTAINING 第 84 条: the --close-only invocation carries the required --evidence-sha' "$ROOT/MAINTAINING.md"
has 'On an enabled Spec (a standalone `平台 CI：Windows` line in the Spec body) the merger closes nothing as it merges' \
  'issue-tracker Close: the merger defers on an enabled Spec' "$TRACKER_DOC"
has '`scripts/merge-ticket.sh --close-only --worktree <integration worktree> --integration spec-<n> --close-ticket <m> --sidecar <path> --evidence-sha <sha>`' \
  'issue-tracker Close: the close-only path is named with --evidence-sha and --worktree' "$TRACKER_DOC"
has '（2026-12-08 注，票 #263：启用规格（正文独立一行 `平台 CI：Windows`）下' \
  'GLOSSARY Unattended landing notes the enabled-Spec deferral' "$GLOSSARY"
has '`frontier.sh` 把已合入待证据的票列在 `# blocked` 并注明「等平台 CI 证据」' \
  'GLOSSARY Unattended landing notes the frontier blocked line' "$GLOSSARY"

# --- 票 #264: the platform CI red-green loop and its cleanup (规格 #252) ------
# A red evidence run goes to one fix role (step 8's form) that attributes the red
# from the evidence first and may re-push an empty commit for a flake; at most 2
# rounds per Ticket, the count read from the Ticket's evidence comments, and a
# second red parks with `error`. A still-running run is re-hung under the
# session idle cap (≤3000 s, no `nohup`). An unavailable run carries
# `category=transient|error`, with the session-fixed and hand-close reasons
# exempt and everything else defaulting to `error`. A baseline without its
# artifact parks with `error` (产物缺失). Attended Runs ask before the first
# push; Unattended landings take the enable line, never for main. Fix commits are
# reviewed once before landing, a resumed Run reruns the evidence command, and
# the landing cleanup deletes only an evidenced, already-in-main remote branch,
# non-force. Each pin is on a sentence this ticket added.
has 'dispatch one fix role in the step-8 form' \
  'SKILL.md platform CI red: one fix role in step 8 form' "$SKILL"
has 'its exit code and its machine-readable line decide the next move, never a local result' \
  'SKILL.md the evidence exit code decides, never a local result' "$SKILL"
has 'no `--ticket`, the integration worktree and the integration branch' \
  'SKILL.md the platform CI fix role has no ticket and works on the integration branch' "$SKILL"
has 'the parking report lists each round'"'"'s run id, feature hits and new failures' \
  'SKILL.md the second-red parking report lists the rounds' "$SKILL"
has 'the session sets the same-level 3000-second fallback wake-up' \
  'SKILL.md the platform CI wait sets the same-level fallback wake-up' "$SKILL"
without 'concurrency:' 'test.yml: no concurrency group, so an in-progress Windows run never blocks another branch'"'"'s merge' "$TEST_WORKFLOW"
has 'with a Brief carrying the run id, the per-suite index, the failure-feature hits, the baseline diff and the complete failure-log artifact link' \
  'SKILL.md platform CI fix Brief carries the full evidence' "$SKILL"
has 're-pushes one empty commit for a fresh run (that round counts)' \
  'SKILL.md platform CI fix re-pushes an empty commit for a suspected flake' "$SKILL"
has 'At most 2 rounds per Ticket, and the rounds used are the evidence comments on the Ticket minus one (the first red comment is not a round' \
  'SKILL.md platform CI loop is capped at 2 rounds, counted as evidence comments minus one' "$SKILL"
has 'the evidence command'"'"'s `evidence_comments=<k>` line makes this k − 1' \
  'SKILL.md names the evidence_comments field as the round source' "$SKILL"
has 'A second red parks with category `error` and never a third round' \
  'SKILL.md a second red parks with error, never a third round' "$SKILL"
has '建议：无建议：<原因>' \
  'SKILL.md the platform CI parking item carries no recommendation' "$SKILL"
has 'One wait lasts at most 3000 seconds and is re-armed after it exits' \
  'SKILL.md the platform CI wait obeys the 3000-second session idle cap' "$SKILL"
has '`nohup` never detaches the wait from the session' \
  'SKILL.md the platform CI wait forbids nohup' "$SKILL"
has 'while a Ticket waits for evidence, other execution Tickets keep merging and each pushes its own run' \
  'SKILL.md other Tickets keep merging while evidence is awaited' "$SKILL"
has 'while a platform CI fix role is live, no other Ticket is merged' \
  'SKILL.md no Ticket merges while a platform CI fix role is live' "$SKILL"
has 'park by the `category=` field on the unavailable line' \
  'SKILL.md an unavailable run parks by the category field' "$SKILL"
has 'Any other reason with no `category=` falls to the same default: `error`.' \
  'SKILL.md the category fallback default is error' "$SKILL"
has 'a baseline whose Windows artifact or result index is missing parks with category `error` (产物缺失)' \
  'SKILL.md a baseline without its artifact parks with error (产物缺失)' "$SKILL"
has 'the recovery is to rerun the evidence command once main has a qualifying push run with a Windows artifact' \
  'SKILL.md the baseline artifact recovery is named' "$SKILL"
has 'ask the user before the first push of the integration branch' \
  'SKILL.md an attended Run asks before the first platform CI push' "$SKILL"
has 'it never authorises a push to main' \
  'SKILL.md the enable line never authorises a push to main' "$SKILL"
has 'Platform CI fix commits are reviewed once before they land' \
  'SKILL.md platform CI fix commits are reviewed once before landing' "$SKILL"
has 'A resumed Run reruns the evidence command for every merged Ticket still waiting for evidence' \
  'SKILL.md a resumed Run reruns the evidence command' "$SKILL"
has 'Landing cleanup deletes `origin/spec-<n>` only when the Spec'"'"'s execution tickets carry an evidence comment' \
  'SKILL.md the remote branch cleanup needs an evidence comment' "$SKILL"
has 'with a non-force `git push origin --delete spec-<n>`' \
  'SKILL.md the remote branch delete is non-force' "$SKILL"
has 'a historical remote branch without an evidence comment is never touched' \
  'SKILL.md a historical remote branch is never touched' "$SKILL"
has '**Platform CI red-green loop (平台 CI 红绿闭环)**:' \
  'GLOSSARY defines the platform CI red-green loop' "$GLOSSARY"
has 'a red run goes to one fix role, at most 2 rounds per Ticket' \
  'GLOSSARY: the red loop goes to a fix role, 2 rounds' "$GLOSSARY"
has 'an exit 2 with `status=waiting` is re-hung, never parked' \
  'GLOSSARY: waiting is re-hung, never parked' "$GLOSSARY"
has 'the delete is non-force and only when the branch is already in `origin/main`' \
  'GLOSSARY: the remote branch cleanup is non-force and only when in main' "$GLOSSARY"
has 'Evidence that is red or unavailable never closes a Ticket' \
  'issue-tracker Close: red or unavailable evidence never closes a Ticket' "$TRACKER_DOC"
has '85. **2026-12-08：平台 CI 红绿闭环' \
  'MAINTAINING 第 85 条: the red-green loop decision is recorded' "$ROOT/MAINTAINING.md"
has '不可得行带 `category=transient|error`' \
  'MAINTAINING 第 85 条: the category field is recorded' "$ROOT/MAINTAINING.md"
has '落地收尾只删本机制推上去且已并入 `origin/main` 的 `origin/spec-<n>`' \
  'MAINTAINING 第 85 条: the remote branch cleanup is recorded' "$ROOT/MAINTAINING.md"
has '不可得行带 `category=transient|error`（产物缺失为 error、gh 调用失败为 transient）' \
  'MAINTAINING 自测: the platform CI entry covers the category field' "$ROOT/MAINTAINING.md"
has '落地收尾只删本机制推上去、已并入 `origin/main` 的远端 `spec-<n>`' \
  'MAINTAINING 自测: the close-self entry covers the remote branch cleanup' "$ROOT/MAINTAINING.md"

# --- Landed cleanup exit (规格 #281 票 #282) ----------------------------------
# The sweep now has a Landed cleanup exit, the one place a Spec worktree is
# removed from outside, and only when the issue is closed, the branch is
# merged, the tree is clean, no agent runs and the claim is not active
# (interrupted no longer blocks). Pinned on the sentences this ticket added,
# with a `without` that it does not overreach into the remote branch.
has '86. **2026-12-11：keeper sweep 新增 Landed cleanup 出口' \
  'MAINTAINING 第 86 条: the Landed cleanup exit is recorded' "$ROOT/MAINTAINING.md"
has '只由 keeper 每轮的 `scripts/sweep-worktrees.sh` 从外部删' \
  'MAINTAINING 第 86 条: the sweep is the only remover' "$ROOT/MAINTAINING.md"
has 'claim 读作 `interrupted` 也放行' \
  'MAINTAINING 第 86 条: an interrupted claim no longer blocks a landed Spec' "$ROOT/MAINTAINING.md"
has 'SWEEP_GH="$GH"' \
  'MAINTAINING 第 86 条: keeper passes the gh seam through' "$ROOT/MAINTAINING.md"
has '2026-12-11 注：自第 86 条起' \
  'MAINTAINING 第 48 条: a dated note records the Landed cleanup exception' "$ROOT/MAINTAINING.md"
without 'Landed cleanup 删除远端分支' \
  'MAINTAINING 第 86 条: the exit does not touch the remote branch' "$ROOT/MAINTAINING.md"

# --- close-self defers its own Spec worktree to Landed cleanup (票 #283) ------
# The landing close no longer removes the worktree it runs in (Orca refuses it);
# it records `exit=deferred_to_landed_cleanup` and the leftover naming names the
# Spec as waiting for the keeper's Landed cleanup, with the sweep's keep reason
# once the keeper has had a round. Each pin is on a sentence this ticket added,
# with a `without` that the old self-removal reading is gone; the #282 pins above
# are left untouched.
has '87. **2026-12-11：close-self 不再删除自己所在的规格工作区' \
  'MAINTAINING 第 87 条: close-self no longer removes its own Spec worktree' "$ROOT/MAINTAINING.md"
has 'close-self 不再删除自己所在的规格工作区，改记 deferred、留给 Landed cleanup' \
  'MAINTAINING 第 87 条: the deferral to Landed cleanup is recorded' "$ROOT/MAINTAINING.md"
has 'exit=deferred_to_landed_cleanup' \
  'MAINTAINING 第 87 条: the deferred exit key is recorded' "$ROOT/MAINTAINING.md"
has '等待 keeper 清理' \
  'MAINTAINING 第 87 条: a deferred leftover is named as waiting for the keeper' "$ROOT/MAINTAINING.md"
has 'last_landed_cleanup_record()' \
  'MAINTAINING 第 87 条: the sweep keep reason is read by its own helper' "$ROOT/MAINTAINING.md"
has '2026-12-11 注（规格 #281 票 #283）：落地收尾不再删自己所在的规格工作区' \
  'MAINTAINING 第 29 条: a dated note records the close-self deferral' "$ROOT/MAINTAINING.md"
has '2026-12-11 已证实并由 Landed cleanup 处理（规格 #281 票 #283）' \
  'MAINTAINING 第 48 条: the unverified removal point is confirmed and handled by Landed cleanup' "$ROOT/MAINTAINING.md"
without 'the worktree removal below does it' \
  'SKILL.md: the partial landing no longer assumes the close removes its worktree' "$SKILL"
has 'its own terminal and its Ticket worktrees, never its own Spec worktree, which Orca will not remove from a terminal inside it' \
  'GLOSSARY: Unattended landing leaves its own Spec worktree to Landed cleanup' "$GLOSSARY"
has 'that worktree goes by **Landed cleanup** (2026-12-11, ADR 0007)' \
  'GLOSSARY: the Unattended landing entry names Landed cleanup and ADR 0007' "$GLOSSARY"

# --- r1: review fixes on the Landed cleanup exit (规格 #281) -------------------
# The user documents no longer say close-self removes the Spec worktree; the
# partial-landing contradiction (Spec 6 / 取舍 1 C) gets its dated note in
# SKILL.md and GLOSSARY; MAINTAINING 86 says the keeper log keeps only the final
# line and records the private-fake deviation of the sweep suite (取舍 5 A).
has 'leaves the Spec worktree for the keeper' \
  'README: close-self leaves the Spec worktree for the keeper sweep' "$ROOT/README.md"
has '规格工作区留给 keeper 每轮 sweep 的 Landed cleanup' \
  'docs/setup.md: the Spec worktree is left for Landed cleanup' "$SETUP"
has "leaves the Spec worktree for the keeper sweep's Landed cleanup" \
  'docs/setup.en.md: the Spec worktree is left for Landed cleanup' "$SETUP_EN"
has 'keeper 的日志只留每个工作区的最终行' \
  'MAINTAINING 第 86 条: the keeper log keeps only the final line' "$ROOT/MAINTAINING.md"
has '共享假 orca 不支持 `worktree ps`' \
  'MAINTAINING 第 86 条: the private-fake deviation of the sweep suite is recorded' "$ROOT/MAINTAINING.md"
has '无人值守部分落地是上面这句的例外' \
  'SKILL.md step 10: the partial-landing exception has its dated note' "$SKILL"
has '无人值守部分落地例外' \
  'GLOSSARY: the Partial landing entry carries the dated exception' "$GLOSSARY"
has '不再需要这份清单' \
  'docs/interrupted-worktree-cleanup.md: Landed cleanup supersedes the checklist for closed Specs' "$CLEANUP_DOC"
has '2026-12-11 注，规格 #281 票 #283：close-self 不再删自己所在的规格工作区' \
  'MAINTAINING 第 48 条: the dispatch note records close-self no longer removing its own worktree' "$ROOT/MAINTAINING.md"

# --- r3: review fixes on the docs and the partial-landing keeper (规格 #281) ---
# The docs catch up with the post-ticket behaviour: rule 87's "keeper.sh is not
# changed" note, the 会话自关 wording that still says close-self removes its own
# worktree, the keeper/sweep self-test lists, the sweep suite's fake-command
# header, the parked-then-merged-manually exception, and the spec-keeper
# partial-landing rule (frontier first).
has 'f03fe98，把部分落地残留记成等待' \
  'MAINTAINING 第 87 条: the "keeper.sh unchanged" note records the later keeper fix' "$ROOT/MAINTAINING.md"
has '自第 87 条起，`--remove-worktree` 指向本终端自己的规格工作区时 close-self 不再自删' \
  'MAINTAINING 会话自关: a dated note corrects the old self-removal wording' "$ROOT/MAINTAINING.md"
has 'keeper 恢复前先问 `KEEPER_FRONTIER` 指的假 `frontier.sh`' \
  'MAINTAINING 自测: the keeper entry covers the partial-landing frontier cases' "$ROOT/MAINTAINING.md"
has '假 orca 另答 `terminal list` / `terminal close`' \
  'MAINTAINING 自测: the sweep entry covers terminal list/close and the fake gh' "$ROOT/MAINTAINING.md"
has '停车（`run.json` phase=parked）后被手工合并并关票的规格不在此列' \
  'docs/interrupted-worktree-cleanup.md: the parked-then-manually-merged exception is noted' "$CLEANUP_DOC"
has 'a partially landed Spec (its last report is a landing report and its claim is only the branch' \
  'SKILL.md spec-keeper: the partial landing resumes only when frontier names a startable ticket' "$SKILL"

# --- daemon group freeze (规格 #320 票 #324) -----------------------------------
# The top-level design points get one new entry that freezes the daemon group:
# no new daemon and no new exit — "exit" meaning a new class of automatic
# actions in those scripts, anchored on rule 86's Landed cleanup exit — with
# the five daemon roles named and "merge sweep into keeper" recorded only as a
# long-term direction, not this wave. Each pin is on a sentence this ticket
# adds; keeper and sweep behaviour itself is untouched.
has '89. **2026-12-14：守护进程群冻结' \
  'MAINTAINING 第 89 条: the daemon-group freeze decision is recorded' "$ROOT/MAINTAINING.md"
has '不新增 daemon 与出口' \
  'MAINTAINING 第 89 条: the freeze pins the source rule verbatim' "$ROOT/MAINTAINING.md"
has 'keeper、sweep、watch-specs、watchdog、close-self' \
  'MAINTAINING 第 89 条: the frozen daemon group is named as a list' "$ROOT/MAINTAINING.md"
has '先例是第 86 条的 Landed cleanup 出口' \
  'MAINTAINING 第 89 条: the exit notion anchors on rule 86'"'"'s Landed cleanup exit' "$ROOT/MAINTAINING.md"
has '把 sweep 并入 keeper 只记为远期方向' \
  'MAINTAINING 第 89 条: merging sweep into keeper is only a long-term direction' "$ROOT/MAINTAINING.md"

# --- r1: review findings on the platform CI loop (规格 #252) ------------------
# The deferred status line's no-spec-number exception, the failure-feature
# registration rule, the exact evidence-command invocation and smoke exception,
# the deferred-line/release disambiguation, the evidence-comment round count,
# and the MAINTAINING date notes pointing entries 7/35 at 84/85. Each pin is on
# text this round added.
has '`reason=no-spec-number` carries no `spec=` field' \
  'SKILL.md: the deferred status line names the no-spec-number exception' "$SKILL"
has '其余不可得原因都由命令显式归类；万一出现不带 category 的新原因，会话按默认 `error` 停车' \
  'MAINTAINING 第 85 条: the category examples are the command-typed default' "$ROOT/MAINTAINING.md"
has 'add one rule to every implementer'"'"'s Brief: at the start of attribution, copy this family'"'"'s failure identifier verbatim from the baseline run'"'"'s Windows artifact `results.jsonl`' \
  'SKILL.md: the failure-feature registration rule is written into every Brief' "$SKILL"
has '平台 CI 失败特征：<标识>' \
  'SKILL.md: the registration line form is named' "$SKILL"
has '平台 CI 失败特征：<标识>' \
  'find-next Brief template: the registration rule is carried' "$BRIEF_FIND_NEXT"
has '平台 CI 失败特征：<标识>' \
  'root Brief template: the registration rule is carried' "$BRIEF_ROOT_TEMPLATE"
# 规格 #320 票 #323: three cross-platform pitfalls are written back into both
# implement-Brief templates as fixed reminders (root: 固定条款; find-next:
# 要求 items 9-11); the reason no static check is built is an inline note on
# the root reminder only. The r1 review fix of 规格 #320 (取舍 3 = B) marks
# the lock.sh pointer as this skill repo's own (real mutex primitive,
# scripts/lock.sh ready-made here) and pins each reminder from its rule head.
has '`mkdir(1)` 不能当锁：Ubuntu（GitHub ubuntu-latest 的 uutils coreutils）上多进程对同一路径并发 `mkdir(1)` 可以全部成功；互斥走真互斥原语，本技能仓库现成的是 `scripts/lock.sh`（出处同在该仓库：`scripts/lock.sh:3-8`、`docs/fake-orca-concurrency-2026-12-13.md' \
  'root Brief template: the mkdir(1)-is-no-lock reminder is carried from its rule head' "$BRIEF_ROOT_TEMPLATE"
has '条目认领必须带真互斥，不能靠先查后建' \
  'root Brief template: the entry-consumption mutex reminder is carried' "$BRIEF_ROOT_TEMPLATE"
has '不写死在 `/tmp/<固定名>`，一律 `mktemp -d`' \
  'root Brief template: the no-hardcoded-/tmp reminder is carried' "$BRIEF_ROOT_TEMPLATE"
has '不为此建静态检查脚本，靠 Brief 文字与审查把关' \
  'root Brief template: the no-static-check reason is an inline note on the reminders' "$BRIEF_ROOT_TEMPLATE"
has '`mkdir(1)` 不能当锁：Ubuntu（GitHub ubuntu-latest 的 uutils coreutils）上多进程对同一路径并发 `mkdir(1)` 可以全部成功；互斥走真互斥原语，本技能仓库现成的是 `scripts/lock.sh`（出处同在该仓库：`scripts/lock.sh:3-8`、`docs/fake-orca-concurrency-2026-12-13.md' \
  'find-next Brief template: the mkdir(1)-is-no-lock reminder is carried from its rule head' "$BRIEF_FIND_NEXT"
has '条目认领必须带真互斥，不能靠先查后建' \
  'find-next Brief template: the entry-consumption mutex reminder is carried' "$BRIEF_FIND_NEXT"
has '不写死在 `/tmp/<固定名>`，一律 `mktemp -d`' \
  'find-next Brief template: the no-hardcoded-/tmp reminder is carried' "$BRIEF_FIND_NEXT"
has 'bash scripts/platform-ci-evidence.sh --branch spec-<n> --ticket <m>' \
  'SKILL.md: the exact evidence-command invocation is named' "$SKILL"
has 'Run it in the clean integration worktree on `spec-<n>`' \
  'SKILL.md: the evidence command runs in the clean integration worktree' "$SKILL"
has 'In smoke mode (`--smoke`) zero failure-feature registrations are allowed, and a red smoke run is only recorded' \
  'SKILL.md: smoke mode allows zero registrations and records a red without a fix role' "$SKILL"
has 'invoked as `bash scripts/platform-ci-evidence.sh --branch spec-<n> --ticket <m>` in the clean integration worktree' \
  'GLOSSARY: the evidence-command invocation is named' "$GLOSSARY"
has 'In smoke mode (`--smoke`) zero failure-feature registrations are allowed and a red run is only recorded' \
  'GLOSSARY: smoke mode is named' "$GLOSSARY"
has 'the deferred line does not hold the implementer: read it, release the implementer as for `0` and go to step 6 at once' \
  'SKILL.md: a deferred line releases the implementer before the evidence wait' "$SKILL"
has 'the evidence wait is always a background hang (each wait ≤3000 seconds, re-armed' \
  'SKILL.md: the evidence wait is always a background hang' "$SKILL"
has 'the rounds used are the evidence comments on the Ticket minus one (the first red comment is not a round' \
  'GLOSSARY: the round count is evidence comments minus one' "$GLOSSARY"
has '已用轮数 = 票面证据评论条数 − 1（首条判红评论不算轮）' \
  'MAINTAINING 第 85 条: the round count is evidence comments minus one' "$ROOT/MAINTAINING.md"
has '（2026-12-08 注，规格 #252 票 #263/#264：启用规格（正文独立一行 `平台 CI：Windows`）下' \
  'MAINTAINING 第 7 条: the enabled-Spec push exception points at 84/85' "$ROOT/MAINTAINING.md"
has '2026-12-08 注（规格 #252 票 #263）：已合入集成分支但仍开着的执行票不进前沿' \
  'MAINTAINING 第 35 条: the frontier merged-ticket note points at 84' "$ROOT/MAINTAINING.md"
has '先查规格的原生 sub-issues（`gh api --paginate repos/{owner}/{repo}/issues/<n>/sub_issues`）' \
  'MAINTAINING 第 85 条: the execution tickets come from sub-issues' "$ROOT/MAINTAINING.md"

# --- r2: review findings on the platform CI loop (规格 #252) ------------------
# --close-only requires --evidence-sha in all three call forms; the three
# session-fixed/hand-close exceptions are aligned in the tracker doc; the
# merger's enabled-Spec exception reaches docs/ai-agents.md; a red arriving
# while a fix role runs is recorded, not dispatched; the remote branch is deleted
# only in the unattended close and an abandoned pushed Run needs a manual
# delete; a rejected attended push parks with error.
has '`--evidence-sha <sha>` is required, not optional' \
  'SKILL.md: --evidence-sha is required, not optional' "$SKILL"
has 'exits 64 and closes no Ticket' \
  'SKILL.md: a close-only without --evidence-sha exits 64 and closes nothing' "$SKILL"
has '`--evidence-sha <sha>` is required, not optional' \
  'issue-tracker Close: --evidence-sha is required, not optional' "$TRACKER_DOC"
has 'exits 64 and closes no Ticket' \
  'issue-tracker Close: a close-only without --evidence-sha exits 64 and closes nothing' "$TRACKER_DOC"
has '必传 `--evidence-sha <sha>`（证据命令输出' \
  'MAINTAINING 第 84 条: --evidence-sha is required' "$ROOT/MAINTAINING.md"
without '可传 `--evidence-sha <sha>`' \
  'MAINTAINING 第 84 条: the old optional --evidence-sha wording is gone' "$ROOT/MAINTAINING.md"
has 'except the three reasons that carry none: `工作区不干净` and `不在该分支` are the session'"'"'s own to clear, and `规格未启用` takes the hand-close path' \
  'issue-tracker Close: the three uncategorised reasons do not park' "$TRACKER_DOC"
has 'On an enabled Spec (a standalone `平台 CI：Windows` line in the Spec body) the merger closes nothing as it merges and prints `merge-ticket: platform_ci=deferred' \
  'docs/ai-agents.md: the merger defers on an enabled Spec' "$ROOT/docs/ai-agents.md"
has 'closes the Ticket through `merge-ticket.sh --close-only … --evidence-sha <sha>`' \
  'docs/ai-agents.md: the enabled-Spec close goes through --close-only' "$ROOT/docs/ai-agents.md"
has 'A red that reaches the session while a platform CI fix role is running is only recorded, not dispatched' \
  'SKILL.md: a red during a fix role is recorded, not dispatched' "$SKILL"
has 'rerun the evidence command for each recorded Ticket at the new tip and take that three-way result' \
  'SKILL.md: recorded reds are judged at the new tip after the fix role' "$SKILL"
has 'This delete runs only in the unattended landing'"'"'s close (`close-self.sh --remove-worktree`)' \
  'SKILL.md: the remote branch delete runs only in the unattended close' "$SKILL"
has 'abandoning a pushed Run needs the old remote branch deleted by hand too, or the new Run'"'"'s first evidence push is rejected non-fast-forward' \
  'SKILL.md: an abandoned pushed Run needs the old remote branch deleted' "$SKILL"
has 'run only in the unattended landing'"'"'s close (`close-self.sh --remove-worktree`)' \
  'GLOSSARY: the remote branch delete runs only in the unattended close' "$GLOSSARY"
has 'attended Run'"'"'s landing leaves `origin/spec-<n>` for the user to delete after confirming' \
  'GLOSSARY: an attended landing leaves the remote branch for the user' "$GLOSSARY"
has 'then park with category `error`, and the Ticket stays merged and unclosed' \
  'SKILL.md: a rejected attended push parks with error, Ticket stays merged' "$SKILL"

# --- r3: review findings on the platform CI loop (规格 #252) ------------------
# A `3` or `4` that merged on an enabled Spec waits for evidence, not the hand
# close; the exception covers every merge path; a background evidence wait is
# something in flight at step 9, not a parking reason; and a --close-only that
# exits 1 or 2 has a named recovery. Each pin is on text this round added.
has 'and step 6. On an enabled Spec the Ticket then waits for platform CI evidence instead of the hand close' \
  'SKILL.md step 5 `3` row: an enabled Spec waits for evidence, not the hand close' "$SKILL"
has 'then park. On an enabled Spec the Ticket then waits for platform CI evidence instead of the hand close' \
  'SKILL.md step 5 `4` row: an enabled Spec waits for evidence, not the hand close' "$SKILL"
has 'a merged Ticket is not hand-closed, however it merged' \
  'SKILL.md step 5: every enabled-Spec merge path skips the hand close' "$SKILL"
has 'That background wait is something in flight' \
  'SKILL.md step 9: an evidence wait is in flight, not a parking reason' "$SKILL"
has 'a second `1` parks with category `error`' \
  'SKILL.md platform CI: a second --close-only 1 parks with error' "$SKILL"
has '`--close-only` exiting `1` (a stale evidence commit, or a Ticket not on the integration branch'"'"'s merge record) or `2` (its worktree gate) closes nothing' \
  'SKILL.md platform CI: a --close-only 1 or 2 closes nothing and is recovered' "$SKILL"

summary
exit "$FAILED"
