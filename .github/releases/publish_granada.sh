#!/usr/bin/env bash
set -euo pipefail

out="$1"
notes="$2"
repo="$GITHUB_REPOSITORY"
tag="$RELEASE_TAG"
revision="$REVISION"
mode="$RELEASE_MODE"
prerelease="${RELEASE_PRERELEASE:-false}"
release_id="${RELEASE_ID:-}"
work="$(mktemp -d "$RUNNER_TEMP/granada-release.XXXXXX")"

remote_tag() {
  git ls-remote --tags "https://github.com/$repo.git" "refs/tags/$tag" "refs/tags/$tag^{}" |
    awk 'NR == 1 { object=$1 } /\^\{\}$/ { object=$1 } END { print object }'
}

read_release() {
  gh api "repos/$repo/releases/$release_id" > "$work/release.json"
  jq -e --arg tag "$tag" --arg rev "$revision" --argjson prerelease "$prerelease" '
    .tag_name == $tag and .target_commitish == $rev and .prerelease == $prerelease' "$work/release.json"
}

find_or_create_release() {
  local ids
  ids="$(gh api --paginate "repos/$repo/releases?per_page=100" |
    jq -s --arg tag "$tag" '[.[][] | select(.tag_name == $tag) | .id]')"
  if jq -e 'length == 1' <<< "$ids" >/dev/null; then
    jq -r '.[0]' <<< "$ids"
    return
  fi
  jq -e 'length == 0' <<< "$ids" >/dev/null
  jq -n --arg tag "$tag" --arg rev "$revision" --arg title "${RELEASE_TITLE:?Set the release title}" \
    --argjson prerelease "$prerelease" --rawfile body "$notes" \
    '{tag_name:$tag, target_commitish:$rev, name:$title, body:$body, draft:true, prerelease:$prerelease}' \
    > "$work/create.json"
  gh api --method POST "repos/$repo/releases" --input "$work/create.json" | jq -er '.id'
}

wait_for_draft_tag() {
  local summary
  for attempt in {1..8}; do
    if summary="$(gh release view "$tag" --repo "$repo" --json tagName,targetCommitish,isDraft 2>/dev/null)" &&
      jq -e --arg tag "$tag" --arg rev "$revision" \
        '.tagName == $tag and .targetCommitish == $rev and .isDraft' <<< "$summary" >/dev/null; then
      return
    fi
    sleep 2
  done
  printf 'Draft tag lookup did not resolve the approved revision\n' >&2
  return 1
}

compare_assets() {
  local asset_fields
  asset_fields="$(jq -r '
    .assets[] | if (.digest | test("^sha256:[0-9a-f]{64}$")) then
      [(.digest | sub("^sha256:"; "")), .name] | @tsv
    else error("GitHub asset has no SHA-256") end' "$work/release.json")"
  remote=()
  while IFS=$'\t' read -r sha name; do
    [[ -n "$name" ]] || continue
    if [[ ! "$name" =~ ^[-_A-Za-z0-9.]+$ || "${expected[$name]-}" != "$sha" || -n "${remote[$name]-}" ]]; then
      printf 'Unrecognized or changed remote asset: %s\n' "$name" >&2
      return 1
    fi
    remote["$name"]="$sha"
  done <<< "$asset_fields"
}

[[ "$mode" == draft || "$mode" == publish ]]
[[ "$prerelease" == true || "$prerelease" == false ]]
[[ "$revision" =~ ^[a-f0-9]{40}$ ]]
[[ "$(realpath "$out")" == "$(realpath "$RUNNER_TEMP")/release" ]]
(cd "$out" && sha256sum --check SHA256SUMS.txt)
declare -A expected=() remote=()
while read -r sha name; do
  [[ "$sha" =~ ^[a-f0-9]{64}$ && "$name" =~ ^[-_A-Za-z0-9.]+$ && -z "${expected[$name]-}" ]]
  expected["$name"]="$sha"
done < "$out/SHA256SUMS.txt"
expected[SHA256SUMS.txt]="$(sha256sum "$out/SHA256SUMS.txt" | cut -d' ' -f1)"

tag_revision="$(remote_tag)"
[[ -z "$tag_revision" || "$tag_revision" == "$revision" ]]
if [[ -z "$release_id" ]]; then release_id="$(find_or_create_release)"; fi
[[ "$release_id" =~ ^[1-9][0-9]*$ ]]
read_release
compare_assets
if jq -e '.draft' "$work/release.json" >/dev/null; then
  wait_for_draft_tag
  missing=()
  for name in "${!expected[@]}"; do
    [[ -n "${remote[$name]-}" ]] || missing+=("$out/$name")
  done
  if (( ${#missing[@]} )); then
    if [[ "$mode" == publish && "${REQUIRE_COMPLETE_DRAFT:-false}" == true ]]; then
      printf 'Run draft verification before promoting this release\n' >&2
      exit 1
    fi
    gh release upload "$tag" --repo "$repo" "${missing[@]}"
  fi
  read_release
  compare_assets
fi
[[ "${#remote[@]}" == "${#expected[@]}" ]]
if [[ "$mode" == publish ]] && jq -e '.draft' "$work/release.json" >/dev/null; then
  release_flags=(--latest)
  if [[ "$prerelease" == true ]]; then release_flags=(--prerelease); fi
  gh release edit "$tag" --repo "$repo" --draft=false "${release_flags[@]}" --notes-file "$notes"
  read_release
  compare_assets
fi
[[ "${#remote[@]}" == "${#expected[@]}" ]]
if jq -e '.draft == false' "$work/release.json" >/dev/null; then
  for attempt in {1..5}; do
    tag_revision="$(remote_tag)"
    [[ "$tag_revision" == "$revision" ]] && break
    [[ -z "$tag_revision" ]] || exit 1
    sleep 2
  done
  [[ "$tag_revision" == "$revision" ]]
elif [[ "$mode" == publish ]]; then
  exit 1
fi
jq -r '.html_url' "$work/release.json" >> "$GITHUB_STEP_SUMMARY"
jq -r '.assets[] | (.digest | sub("^sha256:";"")) + "  " + .name' "$work/release.json" |
  sort >> "$GITHUB_STEP_SUMMARY"
