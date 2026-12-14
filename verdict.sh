#!/usr/bin/env bash
# Compares every supported dependency manifest the pull request changed against its version on the
# base branch, asks SoterSec for a verdict, and posts or updates one comment on the PR.
set -uo pipefail

SUPPORTED=" package.json package-lock.json pnpm-lock.yaml requirements.txt poetry.lock Pipfile.lock pom.xml go.mod Cargo.toml Gemfile Gemfile.lock "
MAX_FILES=5
MARKER="<!-- sotersec-pr-verdict -->"

if [ -z "${BASE_REF:-}" ]; then
  echo "This action only runs on pull_request events."
  echo "verdict=none" >> "${GITHUB_OUTPUT:-/dev/null}"
  exit 0
fi

git fetch --no-tags --quiet origin "$BASE_REF" 2>/dev/null || true
BASE="origin/$BASE_REF"
if ! git rev-parse --verify --quiet "$BASE" >/dev/null; then
  echo "::error::Cannot find $BASE. Use actions/checkout with fetch-depth: 0."
  exit 1
fi

rank() { case "$1" in safe) echo 0 ;; review) echo 1 ;; unknown) echo 2 ;; block) echo 3 ;; *) echo 2 ;; esac; }

worst="safe"
checked=0
sections=""
TMP="$(mktemp -d)"

CHANGED="$(git diff --name-only "$BASE...HEAD")"

# A lockfile is the exact tree that gets installed, so when it changed too the declaration file
# adds nothing and would only double the analysis.
has_lockfile_change() {
  local dir
  dir="$(dirname "$1")"
  case "$2" in
    package.json)
      grep -qxF "${dir#.}/package-lock.json" <<<"$CHANGED" ||
        grep -qxF "${dir#.}/pnpm-lock.yaml" <<<"$CHANGED" ||
        { [ "$dir" = "." ] && grep -qxE "package-lock.json|pnpm-lock.yaml" <<<"$CHANGED"; } ;;
    Gemfile)
      grep -qxF "${dir#.}/Gemfile.lock" <<<"$CHANGED" ||
        { [ "$dir" = "." ] && grep -qxF "Gemfile.lock" <<<"$CHANGED"; } ;;
    *) return 1 ;;
  esac
}

while IFS= read -r path; do
  [ -z "$path" ] && continue
  name="$(basename "$path")"
  case "$SUPPORTED" in *" $name "*) ;; *) continue ;; esac
  has_lockfile_change "$path" "$name" && continue
  [ -f "$path" ] || continue
  git cat-file -e "$BASE:$path" 2>/dev/null || continue
  [ "$checked" -ge "$MAX_FILES" ] && break

  git show "$BASE:$path" > "$TMP/base-$name"
  code=$(curl -sS -o "$TMP/out.json" -w "%{http_code}" -X POST "$API_URL/api/v1/ci-gate/pr-verdict" \
    -H "Authorization: Bearer $SOTERSEC_API_KEY" \
    -F "base_file=@$TMP/base-$name;filename=$name" \
    -F "head_file=@$path;filename=$name")
  checked=$((checked + 1))

  if [ "$code" = "200" ] && jq -e .verdict "$TMP/out.json" >/dev/null 2>&1; then
    verdict="$(jq -r .verdict "$TMP/out.json")"
    body="$(jq -r .summary_markdown "$TMP/out.json" | grep -v "^$MARKER")"
  else
    verdict="unknown"
    detail="$(jq -r '.detail // empty' "$TMP/out.json" 2>/dev/null)"
    body="### ❓ SoterSec: UNKNOWN"$'\n\n'"The analysis could not be completed (HTTP $code). ${detail:-} This is not a pass."
    echo "::warning::SoterSec answered HTTP $code for $path. ${detail:-}"
  fi

  echo "$path: $verdict"
  sections="${sections}"$'\n'"#### \`$path\`"$'\n'"${body}"$'\n'
  [ "$(rank "$verdict")" -gt "$(rank "$worst")" ] && worst="$verdict"
done <<<"$CHANGED"

if [ "$checked" -eq 0 ]; then
  echo "No dependency manifest changed in this pull request."
  echo "verdict=none" >> "${GITHUB_OUTPUT:-/dev/null}"
  exit 0
fi

echo "verdict=$worst" >> "${GITHUB_OUTPUT:-/dev/null}"

if [ "${COMMENT:-true}" = "true" ] && [ -n "${PR_NUMBER:-}" ]; then
  printf '%s\n%s\n' "$MARKER" "$sections" > "$TMP/comment.md"
  ID=$(gh api "repos/$REPO/issues/$PR_NUMBER/comments" --paginate \
    --jq "[.[] | select(.body | startswith(\"$MARKER\"))][0].id // empty" 2>/dev/null)
  if [ -n "$ID" ]; then
    gh api -X PATCH "repos/$REPO/issues/comments/$ID" -F "body=@$TMP/comment.md" >/dev/null \
      || echo "::warning::Could not update the pull request comment."
  else
    gh pr comment "$PR_NUMBER" --body-file "$TMP/comment.md" \
      || echo "::warning::Could not post the pull request comment (forks have a read-only token)."
  fi
fi

case "${FAIL_ON:-block}" in
  never) exit 0 ;;
  review) [ "$(rank "$worst")" -ge 1 ] && { echo "::error::SoterSec verdict: $worst"; exit 1; } ;;
  *) [ "$(rank "$worst")" -ge 2 ] && { echo "::error::SoterSec verdict: $worst"; exit 1; } ;;
esac
exit 0
