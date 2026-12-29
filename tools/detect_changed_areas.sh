#!/usr/bin/env bash
set -euo pipefail
all_areas() {
  printf '%s\n' backend=true android=true site=true web=true >> "$GITHUB_OUTPUT"
}
# A PR/manual run covers every area. Push events must cover the entire push,
# not just the tip commit. A missing/unavailable base is an all-area build.
if [[ "${GITHUB_EVENT_NAME:-}" != push ]]; then
  all_areas
  exit 0
fi
before="${PUSH_BEFORE:-}"
if [[ ! "$before" =~ ^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$ ]] || [[ "$before" =~ ^0+$ ]]; then
  all_areas
  exit 0
fi
if ! git cat-file -e "$before^{commit}" 2>/dev/null; then
  if ! git fetch --no-tags --depth=1 origin "$before" || ! git cat-file -e "$before^{commit}" 2>/dev/null; then
    all_areas
    exit 0
  fi
fi
if ! CHANGED=$(git diff --name-only "$before" HEAD); then
  all_areas
  exit 0
fi
# A backend-only repair after an unsuccessful Android release must not
# drop Android changes that never reached the latest published release.
# No release base (first release/API or fetch failure) means conservatively
# build all areas rather than silently leave the APK stale.
if [[ "${CHECK_PENDING_RELEASE:-false}" == true ]]; then
  release_base="${PUBLISHED_RELEASE_BASE:-}"
  if [[ ! "$release_base" =~ ^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$ ]] ||
      ! git cat-file -e "$release_base^{commit}" 2>/dev/null ||
      ! UNRELEASED=$(git diff --name-only "$release_base" HEAD); then
    all_areas
    exit 0
  fi
  if grep -qE '^(app/|config/|tools/verify_kingdoms\.py$|\.github/workflows/ci-android\.yml$|tools/(detect_changed_areas|test_detect_changed_areas)\.sh$)' <<< "$UNRELEASED"; then
    CHANGED=$(printf '%s\n%s\n' "$CHANGED" "$UNRELEASED" | sort -u)
  fi
fi
printf 'Changed files:\n%s\n' "$CHANGED"
BACKEND=false
ANDROID=false
SITE=false
WEB=false
if grep -qE '^(backend/|config/|\.github/workflows/ci-android\.yml$|tools/(detect_changed_areas|test_detect_changed_areas)\.sh$)' <<< "$CHANGED"; then BACKEND=true; fi
if grep -qE '^(app/|config/|tools/verify_kingdoms\.py$|\.github/workflows/ci-android\.yml$|tools/(detect_changed_areas|test_detect_changed_areas)\.sh$)' <<< "$CHANGED"; then ANDROID=true; fi
if grep -qE '^(site/|\.github/workflows/ci-android\.yml$|tools/(detect_changed_areas|test_detect_changed_areas)\.sh$)' <<< "$CHANGED"; then SITE=true; fi
if grep -qE '^(web/|config/|\.github/workflows/ci-android\.yml$|tools/(detect_changed_areas|test_detect_changed_areas)\.sh$)' <<< "$CHANGED"; then WEB=true; fi
printf '%s\n' "backend=$BACKEND" "android=$ANDROID" "site=$SITE" "web=$WEB" >> "$GITHUB_OUTPUT"
printf 'Flags => backend=%s android=%s site=%s web=%s\n' "$BACKEND" "$ANDROID" "$SITE" "$WEB"
