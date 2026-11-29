#!/usr/bin/env bash
# Git reading library: the one way release.sh and completion-report.sh read the
# git state they share (票 #121).
#
# Source it and call its functions. The two scripts read the same three things
# the same way — the default branch, the latest tag at a ref and the commits
# past it, and the directory claim records live in — so that is written here
# once; what each script concludes from what it read stays in the script. The
# ref is the caller's: release.sh hands the remote SHA it already checked,
# completion-report.sh `origin/<default branch>`. The `git fetch` and its
# failure, release.sh's block on an empty default branch, its cleaning of the
# unpublished count and its exit 0 with nothing to release, and
# completion-report.sh's TAG_EPOCH stay with them too.
#
#   shell   git_default_branch   origin/HEAD → origin/main → origin/master
#           git_release_content  the latest tag at a ref, and the commits past it
#           git_claims_dir       <git-common-dir>/implement-spec-split/claims
#
# git_default_branch sets GIT_DEFAULT_BRANCH, git_release_content sets
# GIT_LATEST_TAG and GIT_UNPUBLISHED, and git_claims_dir sets GIT_CLAIMS_DIR;
# each is empty when the repository has nothing to say, and none of them blocks
# or exits — that stays with the caller. Nothing here runs a tool while it is
# sourced.

# The directory of this file, read without a tool (a bare file name means the
# current directory). Kept to line up with lib-graph.sh's structure (the
# precedent); nothing reads it today.
GIT_LIB_DIR=${BASH_SOURCE[0]%/*}
[ "$GIT_LIB_DIR" != "${BASH_SOURCE[0]}" ] || GIT_LIB_DIR=.

# --- reads -------------------------------------------------------------------

git_default_branch() { # <repo dir>: sets GIT_DEFAULT_BRANCH
  local repo=$1
  GIT_DEFAULT_BRANCH=$(git -C "$repo" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)
  GIT_DEFAULT_BRANCH=${GIT_DEFAULT_BRANCH#origin/}
  if [ -z "$GIT_DEFAULT_BRANCH" ]; then
    if git -C "$repo" rev-parse -q --verify origin/main >/dev/null 2>&1; then
      GIT_DEFAULT_BRANCH=main
    elif git -C "$repo" rev-parse -q --verify origin/master >/dev/null 2>&1; then
      GIT_DEFAULT_BRANCH=master
    fi
  fi
}

git_release_content() { # <repo dir> <ref>: sets GIT_LATEST_TAG and GIT_UNPUBLISHED
  local repo=$1 ref=${2:-}
  GIT_LATEST_TAG=
  GIT_UNPUBLISHED=
  [ -n "$ref" ] || return 0
  GIT_LATEST_TAG=$(git -C "$repo" describe --tags --abbrev=0 "$ref" 2>/dev/null || true)
  if [ -n "$GIT_LATEST_TAG" ]; then
    GIT_UNPUBLISHED=$(git -C "$repo" rev-list --count "$GIT_LATEST_TAG..$ref" 2>/dev/null || true)
  fi
}

git_claims_dir() { # <repo dir>: sets GIT_CLAIMS_DIR
  local repo=$1 common
  GIT_CLAIMS_DIR=
  common=$(git -C "$repo" rev-parse --git-common-dir 2>/dev/null || true)
  if [ -n "$common" ] && (cd "$common" >/dev/null 2>&1); then
    GIT_CLAIMS_DIR=$(cd "$common" 2>/dev/null && pwd)/implement-spec-split/claims
  fi
}
