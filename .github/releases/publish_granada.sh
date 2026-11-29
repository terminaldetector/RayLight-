#!/usr/bin/env bash
set -euo pipefail

out="$1"
notes="$2"
repo="$GITHUB_REPOSITORY"
tag="$RELEASE_TAG"
revision="$REVISION"
mode="$RELEASE_MODE"
work="$(mktemp -d "$RUNNER_TEMP/granada-release.XXXXXX")"

remote_tag() {
  git ls-remote --tags "https://github.com/$repo.git" "refs/tags/$tag" "refs/tags/$tag^{}" |
    awk 'NR == 1 { object=$1 } /\^\{\}$/ { object=$1 } END { print object }'
}

find_release() {
  gh api --paginate "repos/$repo/releases?per_page=100" |
    jq -s --arg tag "$tag" '[.[][] | select(.tag_name == $tag)] |
      if length == 0 then null elif length == 1 then .[0] else error("Duplicate release tag") end'
}

read_release() {
  gh api "repos/$repo/releases/$release_id" > "$work/release.json"
  jq -e --arg tag "$tag" --arg rev "$revision" '
    .tag_name == $tag and .target_commitish == $rev' "$work/release.json"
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
find_release > "$work/release.json"
if jq -e '. == null' "$work/release.json" >/dev/null; then
  gh release create "$tag" --repo "$repo" --target "$revision" --draft \
    --title "Half-Life: Abaddon — Granada" --notes-file "$notes"
  find_release > "$work/release.json"
fi
release_id="$(jq -er '.id' "$work/release.json")"
read_release
compare_assets
if jq -e '.draft' "$work/release.json" >/dev/null; then
  missing=()
  for name in "${!expected[@]}"; do
    [[ -n "${remote[$name]-}" ]] || missing+=("$out/$name")
  done
  if (( ${#missing[@]} )); then
    gh release upload "$tag" --repo "$repo" "${missing[@]}"
  fi
  read_release
  compare_assets
fi
[[ "${#remote[@]}" == "${#expected[@]}" ]]
if [[ "$mode" == publish ]] && jq -e '.draft' "$work/release.json" >/dev/null; then
  gh release edit "$tag" --repo "$repo" --draft=false
  read_release
  compare_assets
fi
[[ "${#remote[@]}" == "${#expected[@]}" ]]
if jq -e '.draft == false' "$work/release.json" >/dev/null; then
  [[ "$(remote_tag)" == "$revision" ]]
elif [[ "$mode" == publish ]]; then
  exit 1
fi
jq -r '.html_url' "$work/release.json" >> "$GITHUB_STEP_SUMMARY"
jq -r '.assets[] | (.digest | sub("^sha256:";"")) + "  " + .name' "$work/release.json" |
  sort >> "$GITHUB_STEP_SUMMARY"
