'use strict';

// A flash orchestrator session exports FLASH_ORCHESTRATOR=1, which switches
// delegate-guard.js into flash mode. Only the flash mode cases below set the
// variable; every other case runs as an ordinary session, whatever session
// started this test.
delete process.env.FLASH_ORCHESTRATOR;

const assert = require('assert');
const childProcess = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const hookPath = path.join(__dirname, 'delegate-guard.js');
let passed = 0;
let failed = 0;

function makeTempHome() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'delegate-guard-'));
}

function withTempHome(test) {
  const home = makeTempHome();
  try {
    return test(home);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
}

function runHook(stdin, home, extraEnv = {}) {
  const result = childProcess.spawnSync('node', [hookPath], {
    input: stdin,
    encoding: 'utf8',
    env: { ...process.env, DELEGATE_GUARD_HOME: home, ...extraEnv },
  });
  assert.strictEqual(result.error, undefined);
  return result;
}

function lines(count, lineEnding = '\n') {
  return Array.from({ length: count }, (_, index) => `line ${index + 1}`).join(
    lineEnding
  );
}

function hookPayload(
  toolName,
  toolInput,
  cwd = process.cwd(),
  extraPayload = {}
) {
  return JSON.stringify({
    session_id: 'test-session',
    transcript_path: 'test-transcript',
    cwd,
    hook_event_name: 'PreToolUse',
    tool_name: toolName,
    tool_input: toolInput,
    ...extraPayload,
  });
}

function setOverride(home, content) {
  const stateDir = path.join(home, '.claude', 'state');
  fs.mkdirSync(stateDir, { recursive: true });
  fs.writeFileSync(path.join(stateDir, 'allow-direct-edit'), content);
}

function makeProjectDir(levels = 2) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'delegate-guard-project-'));
  let current = root;
  for (let index = 0; index < levels; index += 1) {
    current = path.join(current, `level-${index}`);
  }
  fs.mkdirSync(current, { recursive: true });
  return { root, cwd: current };
}

function writeProjectConfig(directory, content) {
  const configDir = path.join(directory, '.claude');
  fs.mkdirSync(configDir, { recursive: true });
  fs.writeFileSync(
    path.join(configDir, 'delegate-guard.json'),
    typeof content === 'string' ? content : JSON.stringify(content)
  );
}

function readLog(home) {
  return fs.readFileSync(
    path.join(home, '.claude', 'state', 'delegate-guard.log'),
    'utf8'
  );
}

function writePayload(cwd, count = 50) {
  return hookPayload(
    'Write',
    { file_path: path.join(cwd, 'a.ts'), content: lines(count) },
    cwd
  );
}

function parseDeny(result) {
  assert.strictEqual(result.status, 0);
  assert.notStrictEqual(result.stdout, '');
  const output = JSON.parse(result.stdout);
  assert.strictEqual(output.hookSpecificOutput.hookEventName, 'PreToolUse');
  assert.strictEqual(
    output.hookSpecificOutput.permissionDecision,
    'deny'
  );
  return output.hookSpecificOutput.permissionDecisionReason;
}

function assertAllow(result) {
  assert.strictEqual(result.status, 0);
  assert.strictEqual(result.stdout, '');
}

function testCase(name, run) {
  try {
    withTempHome(run);
    passed += 1;
    console.log(`PASS ${name}`);
  } catch (error) {
    failed += 1;
    console.log(`FAIL ${name}`);
    console.log(error && error.stack ? error.stack : error);
  }
}

testCase('.ts Write 50 lines denies', home => {
  const result = runHook(
    hookPayload('Write', {
      file_path: 'C:/WorkSpace/x/src/a.ts',
      content: lines(50),
    }),
    home
  );
  const reason = parseDeny(result);
  assert.match(reason, /50/);
  assert.match(reason, /10/);
  assert.ok(!reason.includes('allow-direct-edit'));
});

testCase('.ts Edit 3 lines allows', home => {
  assertAllow(
    runHook(
      hookPayload('Edit', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        old_string: lines(2),
        new_string: lines(3),
      }),
      home
    )
  );
});

testCase('.py Edit with 11-line new string denies', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Edit', {
        file_path: 'C:/WorkSpace/x/src/a.py',
        old_string: lines(2),
        new_string: lines(11),
      }),
      home
    )
  );
  assert.match(reason, /11/);
});

testCase('.py Edit exactly 10 lines allows', home => {
  assertAllow(
    runHook(
      hookPayload('Edit', {
        file_path: 'C:/WorkSpace/x/src/a.py',
        old_string: lines(2),
        new_string: lines(10),
      }),
      home
    )
  );
});

testCase('.md Write 500 lines allows', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/docs/a.md',
        content: lines(500),
      }),
      home
    )
  );
});

testCase('uppercase .JSON Write 500 lines allows', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/config/a.JSON',
        content: lines(500),
      }),
      home
    )
  );
});

testCase('.gitignore Write 50 lines allows', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/.gitignore',
        content: lines(50),
      }),
      home
    )
  );
});

testCase('.bat Write 20 lines denies', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/scripts/a.bat',
        content: lines(20),
      }),
      home
    )
  );
  assert.match(reason, /20/);
});

testCase('memory .md Write 300 lines allows', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path:
          'C:/Users/x/.claude/projects/y/memory/a.md',
        content: lines(300),
      }),
      home
    )
  );
});

testCase('future ISO override allows', home => {
  setOverride(home, new Date(Date.now() + 3600_000).toISOString());
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(50),
      }),
      home
    )
  );
});

testCase('future epoch override allows', home => {
  setOverride(home, String(Math.ceil(Date.now() / 1000) + 3600));
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(50),
      }),
      home
    )
  );
});

testCase('expired override denies', home => {
  setOverride(home, new Date(Date.now() - 3600_000).toISOString());
  parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(50),
      }),
      home
    )
  );
});

testCase('invalid override content denies', home => {
  setOverride(home, 'not a timestamp');
  parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(50),
      }),
      home
    )
  );
});

testCase('invalid JSON allows with no output', home => {
  assertAllow(runHook('{invalid', home));
});

testCase('missing file_path allows with no output', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        content: lines(50),
      }),
      home
    )
  );
});

testCase('Bash tool allows with no output', home => {
  assertAllow(runHook(hookPayload('Bash', { command: 'node -v' }), home));
});

testCase('flash mode Write one source line denies', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(1),
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
  // The reason points at the dispatch module and the review, the same two as
  // subagent-guard's; the review is named by its route (票 #84): the official
  // route's opus-review.sh, or the GLM route's in-session read-only subagents
  // (the type subagent-guard allows). It no longer names a writing subagent or
  // codex worker, which a flash session would be denied a second time for.
  assert.match(reason, /flash 会话不写源码：实现、fix、冲突解算经派发模块按「实现」路由派发/);
  assert.match(reason, /stage-dispatch\.sh dispatch --stage implementation --brief <file>/);
  assert.match(reason, /审查走 `scripts\/opus-review\.sh`（官方路由）/);
  assert.match(reason, /GLM 路由的会话内审查走只读子代理/);
  assert.doesNotMatch(reason, /glm-5\.4 子代理|codex worker/);
});

testCase('flash mode Edit one source line denies but documents allow', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Edit', {
        file_path: 'C:/WorkSpace/x/src/a.py',
        old_string: 'old',
        new_string: 'new',
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
  assert.match(reason, /flash 会话不写源码/);
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/docs/a.md',
        content: lines(500),
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
});

testCase('flash mode Bash sed source write denies', home => {
  const commands = [
    "sed -i 's/old/new/' src/a.ts",
    "'sed' -i 's/old/new/' src/a.ts",
  ];
  for (const command of commands) {
    assert.match(
      parseDeny(
        runHook(hookPayload('Bash', { command }), home, {
          FLASH_ORCHESTRATOR: '1',
        })
      ),
      /flash 会话不写源码/
    );
  }
});

testCase('flash mode Bash sed through xargs denies', home => {
  const result = runHook(
    hookPayload('Bash', {
      command: "find src -name '*.ts' -print0 | xargs -0 sed -i 's/old/new/'",
    }),
    home,
    { FLASH_ORCHESTRATOR: '1' }
  );
  assert.match(parseDeny(result), /flash 会话不写源码/);
});

testCase('flash mode Bash redirect source write denies', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Bash', {
        command: 'printf line > src/a.ts',
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
  assert.match(reason, /flash 会话不写源码/);
});

// 规格 #26：实现不再由 flash 的会话内子代理完成（子代理拦截 hook 另行拦住派发），
// 子代理与主线程一样不写源码；非源码文件照旧放行。
testCase('flash mode subagent Write source denies', home => {
  assert.match(
    parseDeny(
      runHook(
        hookPayload(
          'Write',
          {
            file_path: 'C:/WorkSpace/x/src/a.ts',
            content: lines(50),
          },
          process.cwd(),
          { agent_id: 'test-agent', agent_type: 'general-purpose' }
        ),
        home,
        { FLASH_ORCHESTRATOR: '1' }
      )
    ),
    /flash 会话不写源码/
  );
  assertAllow(
    runHook(
      hookPayload(
        'Write',
        {
          file_path: 'C:/WorkSpace/x/docs/a.md',
          content: lines(500),
        },
        process.cwd(),
        { agent_id: 'test-agent', agent_type: 'general-purpose' }
      ),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
});

testCase('flash mode subagent Bash source redirect denies', home => {
  assert.match(
    parseDeny(
      runHook(
        hookPayload(
          'Bash',
          { command: 'printf line > src/a.ts' },
          process.cwd(),
          { agent_id: 'test-agent', agent_type: 'general-purpose' }
        ),
        home,
        { FLASH_ORCHESTRATOR: '1' }
      )
    ),
    /flash 会话不写源码/
  );
});

testCase('flash mode empty agent_id still denies source writes', home => {
  assert.match(
    parseDeny(
      runHook(
        hookPayload(
          'Write',
          {
            file_path: 'C:/WorkSpace/x/src/a.ts',
            content: lines(1),
          },
          process.cwd(),
          { agent_id: '' }
        ),
        home,
        { FLASH_ORCHESTRATOR: '1' }
      )
    ),
    /flash 会话不写源码/
  );
  assert.match(
    parseDeny(
      runHook(
        hookPayload(
          'Bash',
          { command: 'printf line > src/a.ts' },
          process.cwd(),
          { agent_id: '' }
        ),
        home,
        { FLASH_ORCHESTRATOR: '1' }
      )
    ),
    /flash 会话不写源码/
  );
});

testCase('agent_id does not change ordinary threshold behavior', home => {
  const reason = parseDeny(
    runHook(
      hookPayload(
        'Write',
        {
          file_path: 'C:/WorkSpace/x/src/a.ts',
          content: lines(50),
        },
        process.cwd(),
        { agent_id: 'test-agent' }
      ),
      home
    )
  );
  assert.match(reason, /50/);
  assert.match(reason, /10/);
  assert.ok(!reason.includes('flash 会话不写源码'));
});

testCase('flash mode Bash tee source write denies', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Bash', {
        command: "printf line | tee -a src/a.py",
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
  assert.match(reason, /flash 会话不写源码/);
});

testCase('flash mode Bash non-source writes allow', home => {
  const commands = [
    "sed -i 's/old/new/' docs/a.md",
    'printf line >> docs/a.md',
    "printf line | tee config/a.json",
    'ls 2>/dev/null',
    'echo hi > /tmp/out.log',
    'scripts/x.sh > run/out',
  ];
  for (const command of commands) {
    assertAllow(
      runHook(hookPayload('Bash', { command }), home, {
        FLASH_ORCHESTRATOR: '1',
      })
    );
  }
});

testCase('ordinary mode still treats unknown extensions as source', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/run/output',
        content: lines(50),
      }),
      home
    )
  );
  assert.match(reason, /50/);
});

testCase('flash mode allows fd and combined redirections', home => {
  const commands = [
    'node scripts/check.js &> src/a.ts',
    'node scripts/check.js &>> src/a.ts',
    'node scripts/check.js 2> src/a.ts',
    'node scripts/check.js 2>> src/a.ts',
    'node scripts/check.js 2>&1',
    'node scripts/check.js >&2',
  ];
  for (const command of commands) {
    assertAllow(
      runHook(hookPayload('Bash', { command }), home, {
        FLASH_ORCHESTRATOR: '1',
      })
    );
  }
});

testCase('flash mode ignores redirections inside heredoc bodies', home => {
  assertAllow(
    runHook(
      hookPayload('Bash', {
        command: "cat <<'EOF' > docs/notes.md\nif a > b then write it\nEOF",
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
});

testCase('flash mode allows Edit and Write files without source extensions', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/run/output',
        content: lines(50),
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/run/output.log',
        content: lines(50),
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
});

testCase('flash mode Bash perl source write denies', home => {
  const commands = [
    "perl -pi -e 's/old/new/' src/a.js",
    "perl -i -pe 's/old/new/' src/a.js",
  ];
  for (const command of commands) {
    assert.match(
      parseDeny(
        runHook(hookPayload('Bash', { command }), home, {
          FLASH_ORCHESTRATOR: '1',
        })
      ),
      /flash 会话不写源码/
    );
  }
});

testCase('flash mode Bash perl non-source write allows', home => {
  assertAllow(
    runHook(
      hookPayload('Bash', {
        command: "perl -pi -e 's/old/new/' docs/a.md",
      }),
      home,
      { FLASH_ORCHESTRATOR: '1' }
    )
  );
});

testCase('flash mode Bash non-writing redirect syntax allows', home => {
  const commands = [
    "echo '>' src/a.ts",
    'node scripts/check.js >&2',
    'printf line | tee docs/a.md\nnode src/a.ts',
  ];
  for (const command of commands) {
    assertAllow(
      runHook(hookPayload('Bash', { command }), home, {
        FLASH_ORCHESTRATOR: '1',
      })
    );
  }
});

testCase('flash mode Bash heredoc and append source writes deny', home => {
  const commands = [
    "cat <<'EOF' > src/a.ts\nconst value = 1;\nEOF",
    'printf line >> src/a.ts',
  ];
  for (const command of commands) {
    assert.match(
      parseDeny(
        runHook(hookPayload('Bash', { command }), home, {
          FLASH_ORCHESTRATOR: '1',
        })
      ),
      /flash 会话不写源码/
    );
  }
});

testCase('flash mode wins over disable and direct-edit override', home => {
  setOverride(home, new Date(Date.now() + 3600_000).toISOString());
  const result = runHook(
    hookPayload('Write', {
      file_path: 'C:/WorkSpace/x/src/a.ts',
      content: lines(1),
    }),
    home,
    { FLASH_ORCHESTRATOR: '1', DELEGATE_GUARD_DISABLE: '1' }
  );
  assert.match(parseDeny(result), /flash 会话不写源码/);
});

testCase('DELEGATE_GUARD_DISABLE without flash still allows', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(50),
      }),
      home,
      { DELEGATE_GUARD_DISABLE: '1' }
    )
  );
});

testCase('bare codex exec denies in ordinary sessions', home => {
  const commands = [
    'codex exec hi',
    '/opt/homebrew/bin/codex exec -C /tmp -s workspace-write "hi"',
    'cd /tmp && codex exec hi',
    'codex -C /tmp exec hi',
    'codex --cd /tmp exec hi',
    'env FOO=bar nohup timeout 30 time codex exec hi',
    '(codex exec hi)',
    'false || codex exec hi',
    'echo start; codex exec hi',
    'nohup codex exec hi &',
  ];
  for (const command of commands) {
    assert.match(
      parseDeny(runHook(hookPayload('Bash', { command }), home)),
      /不要直接调 codex exec：它没有卡死检测.*codex-worker\.sh 启动；票的实现由 scripts\/stage-dispatch\.sh 派发的 Orca worker 在自己的工作区里写，规格会话自己不写代码。$/
    );
  }
});

testCase('bare codex exec denies subagents, flash and disabled sessions', home => {
  const payload = hookPayload(
    'Bash',
    { command: 'codex exec hi' },
    process.cwd(),
    { agent_id: 'impl-t1' }
  );
  assert.match(
    parseDeny(runHook(payload, home)),
    /不要直接调 codex exec/
  );
  assert.match(
    parseDeny(
      runHook(payload, home, { FLASH_ORCHESTRATOR: '1' }),
    ),
    /不要直接调 codex exec/
  );
  assert.match(
    parseDeny(
      runHook(hookPayload('Bash', { command: 'codex exec hi' }), home, {
        DELEGATE_GUARD_DISABLE: '1',
      })
    ),
    /不要直接调 codex exec/
  );
});

testCase('codex wrappers and non-exec codex commands allow', home => {
  const commands = [
    'codex --version',
    'codex login status',
    'codex e hi',
    '~/.claude/skills/implement-spec-split/scripts/codex-worker.sh --cwd /tmp --brief b.md --run-dir /tmp/r',
    'scripts/selftest-codex.sh --only L1',
    'echo "run codex exec please"',
    "cat <<'EOF' > docs/a.md\ncodex exec hi\nEOF",
  ];
  for (const command of commands) {
    assertAllow(
      runHook(hookPayload('Bash', { command }), home, {
        FLASH_ORCHESTRATOR: '1',
      })
    );
  }
});

testCase('flash mode allows deterministic Go formatting writes', home => {
  const commands = [
    'gofmt -w internal/a.go',
    'goimports -w internal/a.go',
    'go fmt ./...',
  ];
  for (const command of commands) {
    assertAllow(
      runHook(hookPayload('Bash', { command }), home, {
        FLASH_ORCHESTRATOR: '1',
      })
    );
  }
});

testCase('NotebookEdit 20 lines denies', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('NotebookEdit', {
        notebook_path: 'C:/WorkSpace/x/notebooks/a.ipynb',
        new_source: lines(20),
      }),
      home
    )
  );
  assert.match(reason, /20/);
});

testCase('CRLF newline counting', home => {
  parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(11, '\r\n'),
      }),
      home
    )
  );
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: 'a\nb\n',
      }),
      home
    )
  );
});

testCase('DELEGATE_GUARD_LIMIT=20 allows 15 lines', home => {
  assertAllow(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(15),
      }),
      home,
      { DELEGATE_GUARD_LIMIT: '20' }
    )
  );
});

testCase('DELEGATE_GUARD_LIMIT=20 denies 21 lines with threshold 20', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(21),
      }),
      home,
      { DELEGATE_GUARD_LIMIT: '20' }
    )
  );
  assert.match(reason, /20/);
});

testCase('invalid DELEGATE_GUARD_LIMIT falls back to 10', home => {
  const reason = parseDeny(
    runHook(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(11),
      }),
      home,
      { DELEGATE_GUARD_LIMIT: 'abc' }
    )
  );
  assert.match(reason, /10/);
});

testCase('project enabled=false allows', home => {
  const { root, cwd } = makeProjectDir(2);
  try {
    writeProjectConfig(root, { enabled: false });
    assertAllow(runHook(writePayload(cwd, 50), home));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('project limit=30 allows 25 lines and denies 31 lines', home => {
  const { root, cwd } = makeProjectDir(2);
  try {
    writeProjectConfig(root, { limit: 30 });
    assertAllow(runHook(writePayload(cwd, 25), home));
    assert.match(parseDeny(runHook(writePayload(cwd, 31), home)), /30/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('project limit overrides DELEGATE_GUARD_LIMIT', home => {
  const { root, cwd } = makeProjectDir(2);
  try {
    writeProjectConfig(root, { limit: 30 });
    assertAllow(
      runHook(writePayload(cwd, 25), home, { DELEGATE_GUARD_LIMIT: '5' })
    );
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('nearest project config wins', home => {
  const { root, cwd } = makeProjectDir(2);
  const nearest = path.dirname(cwd);
  try {
    writeProjectConfig(root, { limit: 5 });
    writeProjectConfig(nearest, { limit: 50 });
    assertAllow(runHook(writePayload(cwd, 50), home));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('malformed project config is ignored and logged', home => {
  const { root, cwd } = makeProjectDir(2);
  try {
    writeProjectConfig(root, 'not json');
    const reason = parseDeny(runHook(writePayload(cwd, 11), home));
    assert.match(reason, /10/);
    assert.match(readLog(home), / warn /);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('invalid project limit is ignored and logged', home => {
  const { root, cwd } = makeProjectDir(2);
  try {
    writeProjectConfig(root, { limit: -1 });
    const reason = parseDeny(runHook(writePayload(cwd, 11), home));
    assert.match(reason, /10/);
    assert.match(readLog(home), / warn /);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('missing cwd uses default threshold', () => {
  withTempHome(home => {
    const payload = JSON.parse(
      hookPayload('Write', {
        file_path: 'C:/WorkSpace/x/src/a.ts',
        content: lines(11),
      })
    );
    delete payload.cwd;
    assert.match(
      parseDeny(runHook(JSON.stringify(payload), home)),
      /10/
    );
  });
});

testCase('DELEGATE_GUARD_LANG=en uses an English reason', home => {
  const reason = parseDeny(
    runHook(writePayload(process.cwd(), 50), home, {
      DELEGATE_GUARD_LANG: 'en',
    })
  );
  assert.match(reason, /50/);
  assert.match(reason, /10/);
  assert.match(reason, /codex worker/);
  assert.ok(!/[^\x00-\x7f]/.test(reason));
  assert.ok(!reason.includes('allow-direct-edit'));
});

testCase('override wins over project limit', home => {
  const { root, cwd } = makeProjectDir(2);
  try {
    writeProjectConfig(root, { limit: 1 });
    setOverride(home, new Date(Date.now() + 3600_000).toISOString());
    assertAllow(runHook(writePayload(cwd, 50), home));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('internal exception fails open with no output', home => {
  const fixture = path.join(home, 'throw-on-stdout.js');
  fs.writeFileSync(
    fixture,
    'process.stdout.write = () => { throw new Error("test stdout failure"); };'
  );
  assertAllow(
    runHook(writePayload(process.cwd(), 50), home, {
      NODE_OPTIONS: `--require ${fixture}`,
    })
  );
  assert.match(readLog(home), / error /);
});

testCase('invalid JSON does not write a log', home => {
  const logPath = path.join(home, '.claude', 'state', 'delegate-guard.log');
  fs.mkdirSync(path.dirname(logPath), { recursive: true });
  fs.writeFileSync(logPath, '');
  assertAllow(runHook('{invalid', home));
  assert.strictEqual(fs.readFileSync(logPath, 'utf8'), '');
});

testCase('oversized log is truncated before appending', home => {
  const { root, cwd } = makeProjectDir(2);
  const logPath = path.join(home, '.claude', 'state', 'delegate-guard.log');
  fs.mkdirSync(path.dirname(logPath), { recursive: true });
  fs.writeFileSync(logPath, 'x'.repeat(1024 * 1024));
  try {
    writeProjectConfig(root, 'not json');
    parseDeny(runHook(writePayload(cwd, 11), home));
    assert.ok(fs.statSync(logPath).size < 1024 * 1024);
    assert.match(fs.readFileSync(logPath, 'utf8'), / warn /);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

testCase('median of 20 runs is under 200ms', () => {
  const input = hookPayload('Write', {
    file_path: 'C:/WorkSpace/x/src/a.ts',
    content: lines(50),
  });
  const durations = [];
  withTempHome(home => {
    for (let index = 0; index < 20; index += 1) {
      const started = process.hrtime.bigint();
      const result = runHook(input, home);
      const elapsedMs = Number(process.hrtime.bigint() - started) / 1e6;
      assert.strictEqual(result.status, 0);
      durations.push(elapsedMs);
    }
  });
  durations.sort((a, b) => a - b);
  const median = (durations[9] + durations[10]) / 2;
  assert.ok(median < 200, `median was ${median.toFixed(2)}ms`);
  console.log(`Median execution time: ${median.toFixed(2)}ms`);
});

testCase('median with five-level cwd and no config is under 200ms', () => {
  const { root, cwd } = makeProjectDir(5);
  const input = writePayload(cwd, 50);
  const durations = [];
  try {
    withTempHome(home => {
      for (let index = 0; index < 20; index += 1) {
        const started = process.hrtime.bigint();
        const result = runHook(input, home);
        const elapsedMs = Number(process.hrtime.bigint() - started) / 1e6;
        assert.strictEqual(result.status, 0);
        durations.push(elapsedMs);
      }
    });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
  durations.sort((a, b) => a - b);
  const median = (durations[9] + durations[10]) / 2;
  assert.ok(median < 200, `median was ${median.toFixed(2)}ms`);
  console.log(`Median execution time: ${median.toFixed(2)}ms`);
});

console.log(`Summary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exitCode = 1;
