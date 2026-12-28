#!/usr/bin/env bash
set -euo pipefail
script="$(cd "$(dirname "$0")" && pwd)/detect_changed_areas.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/repo"
cd "$tmp/repo"
git init --object-format=sha256 -q
git -c user.name=Fixture -c user.email=fixture@example.test commit --allow-empty -qm base
base=$(git rev-parse HEAD)
mkdir -p app backend
echo android > app/change.txt
git add app
git -c user.name=Fixture -c user.email=fixture@example.test commit -qm android
first=$(git rev-parse HEAD)
echo backend > backend/change.txt
git add backend
git -c user.name=Fixture -c user.email=fixture@example.test commit -qm backend
check() {
  local before="$1" event="$2" expected="$3"
  : > "$tmp/out"
  PUSH_BEFORE="$before" GITHUB_EVENT_NAME="$event" GITHUB_OUTPUT="$tmp/out" bash "$script" >/dev/null
  test "$(sort "$tmp/out" | tr '\n' ' ')" = "$expected"
}
check "$base" push 'android=true backend=true site=false web=false '
check "$first" push 'android=false backend=true site=false web=false '
check "" push 'android=true backend=true site=true web=true '
check "$(printf '%064d' 0)" push 'android=true backend=true site=true web=true '
check "$first" workflow_dispatch 'android=true backend=true site=true web=true '
git clone --depth=2 "file://$tmp/repo" "$tmp/shallow" -q
cd "$tmp/shallow"
! git cat-file -e "$base^{commit}" 2>/dev/null
check "$base" push 'android=true backend=true site=false web=false '
git remote remove origin
check "$(printf '%064d' 1)" push 'android=true backend=true site=true web=true '
echo '7 changed-area fixtures passed.'
