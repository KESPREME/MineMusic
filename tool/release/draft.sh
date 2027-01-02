#!/usr/bin/env bash
# Creates or refreshes a DRAFT GitHub release with signed test files.
# Never publishes, never marks pre-release, never creates a git tag, and leaves
# /releases/latest untouched.
set -euo pipefail

dir="${1:?usage: draft.sh <folder>}"
: "${NAME:?}" "${BUILD:?}" "${SHA:?}" "${GITHUB_REPOSITORY:?}" "${GH_TOKEN:?}"
REF="${REF:-}"
DRAFT_TITLE="Mine Music $NAME (draft test build)"
# GitHub's POST /releases endpoint requires a non-empty tag_name field even for
# drafts, but does NOT create a git tag ref while draft=true.
DRAFT_TAG="draft-$NAME-test"

files=()
while IFS= read -r f; do files+=("$f"); done \
  < <(find "$dir" -maxdepth 1 -type f \( -name 'MineMusic-*' -o -name update.json -o -name update-app.json \) | sort)
[ -f "$dir/update.json" ] || { echo "::error::update.json is missing"; exit 1; }
[ -f "$dir/update-app.json" ] || { echo "::error::update-app.json is missing"; exit 1; }

shopt -s nullglob
bins=("$dir"/*.bin "$dir"/*.bin.sha256)
shopt -u nullglob
if [ "${#bins[@]}" != 0 ]; then
  echo "::error::unexpected .bin files in draft directory"
  exit 1
fi

latest_before="$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name 2>/dev/null || echo none)"

# Delete any previous DRAFT with the same test-build title. Never touch
# published releases or tags.
old_ids="$(gh api "repos/$GITHUB_REPOSITORY/releases?per_page=30" \
  | jq -r --arg t "$DRAFT_TITLE" '.[] | select(.draft == true and .name == $t) | .id')"
for id in $old_ids; do
  echo "Removing previous draft release id=$id"
  gh api -X DELETE "repos/$GITHUB_REPOSITORY/releases/$id"
done

body_file="$RUNNER_TEMP/draft-body.md"
{
  echo "DRAFT TEST BUILD — NOT PUBLISHED."
  echo
  echo "- Ref: \`$REF\`"
  echo "- Commit: \`$SHA\`"
  echo "- Build: \`$NAME+$BUILD\`"
  echo "- Do not publish this draft directly. Publish 1.5.0 only via Actions -> Release -> Run workflow on \`master\` with \`phone_tested\` checked."
  echo
  cat "$dir/notes.md"
} > "$body_file"

# Create a draft-only release (draft: true, prerelease: false; no git tag ref).
created="$(jq -n \
  --arg tag "$DRAFT_TAG" \
  --arg name "$DRAFT_TITLE" \
  --arg sha "$SHA" \
  --rawfile body "$body_file" \
  '{tag_name: $tag, target_commitish: $sha, name: $name, body: $body, draft: true, prerelease: false}' \
  | gh api -X POST "repos/$GITHUB_REPOSITORY/releases" --input -)"

draft_id="$(echo "$created" | jq -r .id)"
draft_url="$(echo "$created" | jq -r .html_url)"
upload_base="$(echo "$created" | jq -r '.upload_url' | sed 's/{?name,label}$//')"

if [ -z "$draft_id" ] || [ "$draft_id" = "null" ]; then
  echo "::error::failed to create draft release"
  exit 1
fi

for f in "${files[@]}"; do
  base="$(basename "$f")"
  encoded="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$base")"
  echo "Uploading $base..."
  curl -fsS -X POST \
    -H "Authorization: Bearer $GH_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "Content-Type: application/octet-stream" \
    --data-binary "@$f" \
    "${upload_base}?name=${encoded}" > /dev/null
done

# Verify draft state, exact asset list/sizes, no git tag created, latest unchanged.
verify="$(gh api "repos/$GITHUB_REPOSITORY/releases/$draft_id")"
is_draft="$(echo "$verify" | jq -r .draft)"
is_pre="$(echo "$verify" | jq -r .prerelease)"
if [ "$is_draft" != "true" ] || [ "$is_pre" != "false" ]; then
  echo "::error::draft release has unexpected flags (draft=$is_draft prerelease=$is_pre)"
  exit 1
fi

echo "$verify" | jq -r '.assets[] | "\(.name) \(.size)"' | sort > uploaded.txt
for f in "${files[@]}"; do echo "$(basename "$f") $(stat -c %s "$f")"; done | sort > expected.txt
if ! diff expected.txt uploaded.txt; then
  echo "::error::uploaded draft assets do not match built files"
  exit 1
fi

for forbidden_tag in "v$NAME+$BUILD" "$DRAFT_TAG"; do
  if gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/$forbidden_tag" >/dev/null 2>&1; then
    echo "::error::unexpected git tag $forbidden_tag exists after draft creation"
    exit 1
  fi
done

latest_after="$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name 2>/dev/null || echo none)"
if [ "$latest_before" != "$latest_after" ]; then
  echo "::error::releases/latest changed from $latest_before to $latest_after"
  exit 1
fi

echo "Draft test release ready: $draft_url (draft=$is_draft prerelease=$is_pre latest=$latest_after)"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Draft test release (not published)"
    echo "- Draft page: $draft_url"
    echo "- Latest public release unchanged: \`$latest_after\`"
    echo "- Files uploaded:"
    for f in "${files[@]}"; do
      echo "  - \`$(basename "$f")\` ($(stat -c %s "$f") bytes)"
    done
  } >> "$GITHUB_STEP_SUMMARY"
fi
