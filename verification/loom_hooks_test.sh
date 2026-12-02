#!/usr/bin/env bash
# Exercise the installed SessionStart setting in both gitfile layouts.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
command=$(jq -er '
  [.hooks.SessionStart[].hooks[].command | select(contains("gh-front-env.sh"))]
  | if length == 1 then .[0] else error("expected one gh-front-env.sh command") end
' "$repo/.claude/settings.json")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

primary="$scratch/primary"
linked="$scratch/linked worktree"
separate="$scratch/separate project"
git init -q "$primary"
git -C "$primary" -c user.name=Fixture -c user.email=fixture@example.invalid \
  -c commit.gpgSign=false -c core.hooksPath=/dev/null commit -qm 'Create fixture' --allow-empty
git -C "$primary" -c core.hooksPath=/dev/null worktree add -q --detach "$linked"

mkdir "$scratch/metadata"
git init -q --separate-git-dir="$scratch/metadata/.git" "$separate"

# The linked worktree must find the hooks installed in its primary checkout.
for project in "$primary" "$separate"; do
  hooks="$project/.loom/hooks"
  mkdir -p "$hooks"
  cp "$repo/.loom/hooks/hook-wiring.sh" "$hooks/"
  # An echo of the payload proves dispatch, even on a noexec temp filesystem.
  ln -s "$(type -P cat)" "$hooks/gh-front-env.sh"
done

for project in "$linked" "$separate"; do
  mkdir "$project/nested"
  result=$(cd "$project/nested" && CLAUDE_PROJECT_DIR="$project" bash -c "$command" <<< 'hook payload')
  if [[ $result != 'hook payload' ]]; then
    echo "SessionStart hook did not echo its input in ${project##*/}" >&2
    exit 1
  fi
  echo "SessionStart hook ran in ${project##*/}"
done
