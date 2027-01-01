#!/usr/bin/env bash
# Publishes a prepared release in one step, then checks what a phone would see.
#
#   TAG=v1.2.0+105 NAME=1.2.0 BUILD=105 PRERELEASE=false SHA=<commit> \
#     GH_TOKEN=... GITHUB_REPOSITORY=owner/repo bash tool/release/publish.sh build/release
#
# The files go up to a DRAFT, which no phone can see, and the draft is published
# only once every file is there. Publishing first and uploading after leaves a
# few minutes in which the app finds a release with nothing to install.
set -euo pipefail

dir="${1:?usage: publish.sh <folder>}"
: "${TAG:?}" "${NAME:?}" "${BUILD:?}" "${SHA:?}" "${GITHUB_REPOSITORY:?}"
PRERELEASE="${PRERELEASE:-false}"

files=()
while IFS= read -r f; do files+=("$f"); done \
  < <(find "$dir" -maxdepth 1 -type f \( -name 'MineMusic-*' -o -name update.json -o -name update-app.json \) | sort)
[ -f "$dir/update.json" ] || { echo "::error::update.json is missing"; exit 1; }
if [ "$BUILD" -ge 110 ]; then
  test -f "$dir/update-app.json"
  ls "$dir"/MineMusic-*.apk.bin >/dev/null
  # The old REST fallback recognises every .apk. Never upload a stale
  # ordinary APK next to a later manifest.
  shopt -s nullglob
  visible=("$dir"/MineMusic-*.apk)
  shopt -u nullglob
  if [ "$BUILD" = 110 ]; then
    [ "$TAG" = v1.5.0+110 ] && [ "${#visible[@]}" = 2 ] || exit 1
    for file in "${visible[@]}"; do [[ "$file" == "$dir"/MineMusic-Bridge-*.apk ]] || exit 1; done
  elif [ "${#visible[@]}" != 0 ]; then
    echo "::error::unexpected legacy APK in successor release"
    exit 1
  fi
else
  ls "$dir"/MineMusic-*.apk >/dev/null
fi

flags=()
[ "$PRERELEASE" = "true" ] && flags+=(--prerelease)

state="$(gh release view "$TAG" --json isDraft --jq .isDraft 2>/dev/null || echo none)"
if [ "$state" = "false" ]; then
  # Re-running a job keeps its build number. Never replace bytes under a
  # published manifest, even if the previous job failed its visibility check.
  echo "::error::$TAG is already published. Use a new build number for changes."
  exit 1
fi
if [ "$state" = "true" ]; then
  # Left by a run that stopped half way; nobody has seen it.
  gh release delete "$TAG" --yes
  state=none
fi
if [ "$state" = "none" ]; then
  gh release create "$TAG" --draft --target "$SHA" --title "Mine Music $NAME" \
    --notes-file "$dir/notes.md" ${flags[@]+"${flags[@]}"}
fi
gh release upload "$TAG" "${files[@]}"

# Every file, at its full size, or it stays a draft.
gh release view "$TAG" --json assets --jq '.assets[] | "\(.name) \(.size)"' | sort > uploaded.txt
for f in "${files[@]}"; do echo "$(basename "$f") $(stat -c %s "$f")"; done | sort > expected.txt
if ! diff expected.txt uploaded.txt; then
  echo "::error::the uploaded files are not the ones that were built; the release stays a draft"
  exit 1
fi

if [ "$PRERELEASE" = "true" ]; then
  gh release edit "$TAG" --draft=false --prerelease
else
  gh release edit "$TAG" --draft=false --latest
fi

# The same three questions the app asks, in the same order.
url_tag="${TAG//+/%2B}"
base="https://github.com/$GITHUB_REPOSITORY/releases/download/$url_tag"
for try in 1 2 3 4 5 6 7 8 9 10; do
  if [ "$PRERELEASE" = "true" ]; then
    latest="$(gh api "repos/$GITHUB_REPOSITORY/releases?per_page=10" \
      --jq 'map(select(.draft | not))[0].tag_name' || true)"
  else
    latest="$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name || true)"
  fi
  # What phones download, not the copy on this machine.
  curl -fsSL "$base/update.json" > public.json || echo '{}' > public.json
  build="$(jq -r .build public.json || true)"
  bad=0
  if [ "$BUILD" -ge 110 ]; then
    curl -fsSL "$base/update-app.json" > app.json || bad=1
    cmp -s app.json "$dir/update-app.json" || bad=1
    [ "$build" = 110 ] || bad=1
    build="$(jq -r .successor.build public.json || true)"
  fi
  while read -r url size; do
    got="$(curl -fsSIL "$url" | tr -d '\r' | awk 'tolower($1)=="content-length:"{n=$2} END{print n}' || true)"
    [ "$got" = "$size" ] || bad=1
  done < <(jq -r '(.assets[]?, .successor.assets[]?) | "\(.url) \(.size)"' public.json)
  cmp -s public.json "$dir/update.json" || bad=1
  if [ "$latest" = "$TAG" ] && [ "$build" = "$BUILD" ] && [ "$bad" = 0 ]; then
    echo "the app will find $TAG"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
      echo "Published and checked: https://github.com/$GITHUB_REPOSITORY/releases/tag/$url_tag" \
        >> "$GITHUB_STEP_SUMMARY"
    fi
    exit 0
  fi
  echo "not visible yet (latest=$latest build=$build bad=$bad), try $try"
  sleep "${PUBLISH_WAIT:-6}"
done
echo "::error::the release was published but phones cannot see it"
exit 1
