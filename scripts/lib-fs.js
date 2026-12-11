'use strict';

// The one real-path helper the sweep's node segments share (审查 r3 Standards 1).
//
// Many indexes are keyed on a worktree's real path -- the candidate rows, the
// worker list, the ps index, the terminal index and the Ticket worktree list --
// and a path resolved one way by bash (`cd -P && pwd` gives `/c/...` under Git
// Bash) and another by node (`fs.realpathSync` gives `C:\...`) would miss every
// join. Each segment resolves a path here, the same spelling the candidate rows
// use, falling back to the path as given when it cannot be resolved.
//
// This does I/O (realpath), so it stays out of the pure state model
// (lib-state.js: no fs, no git, no clock -- MAINTAINING 第 83 条). A caller
// loads it by the path relative to its own directory, the way lib-state.js is
// loaded, so it loads from the installed skill directory (a symlink) too.
const fs = require('fs');

function realPath(path) {
  try {
    return fs.realpathSync(path);
  } catch (_) {
    return path;
  }
}

module.exports = {realPath};
