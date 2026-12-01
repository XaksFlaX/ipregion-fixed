#!/usr/bin/env bash
# Checks SCRIPT_VERSION of ipregion.sh:
# - it has the YYYY.MM.DD.N format;
# - if ipregion.sh changed since BASE (the commit before a push, or the base of a pull request), it grew;
#   without a usable BASE (a new branch, a force-push) the latest release tag v* is the base;
# - on a tag push (TAG given), the tag is v<SCRIPT_VERSION>.
# Usage: check_version_bump.sh BASE_COMMIT [TAG]   (BASE all zeros or empty = no base)

base="${1:-}"
tag="${2:-}"

version_in() {
  grep -m1 -oP '^SCRIPT_VERSION="\K[^"]*(?=")'
}

new=$(version_in <ipregion.sh)

if [[ ! "$new" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]+$ ]]; then
  echo "::error file=ipregion.sh::SCRIPT_VERSION=\"$new\" is missing or not in the YYYY.MM.DD.N format"
  exit 1
fi

if [[ -n "$tag" ]]; then
  if [[ "$tag" != "v$new" ]]; then
    echo "::error::tag $tag does not match SCRIPT_VERSION $new (expected v$new)"
    exit 1
  fi
  echo "tag $tag matches SCRIPT_VERSION"
  exit 0
fi

if [[ -z "$base" || "$base" =~ ^0+$ ]] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
  if ! base=$(git describe --tags --abbrev=0 --match 'v*' HEAD 2>/dev/null); then
    echo "No base commit and no release tag: only the format of $new is checked"
    exit 0
  fi
  echo "No base commit: comparing with the latest release tag $base"
fi

# A commit is shortened in the log, a tag name is not
label=$base
if [[ "$base" =~ ^[0-9a-f]{40}$ ]]; then
  label=${base:0:12}
fi

if git diff --quiet "$base" HEAD -- ipregion.sh; then
  echo "ipregion.sh unchanged since $label"
  exit 0
fi

old=$(git show "$base:ipregion.sh" | version_in)

echo "before $label: ${old:-none}"
echo "now:          $new"

# sort -V orders 2026.10.23.9 before 2026.10.23.10
newest=$(printf '%s\n%s\n' "$old" "$new" | sort -V | tail -n 1)
if [[ "$new" == "$old" || "$newest" != "$new" ]]; then
  echo "::error file=ipregion.sh::ipregion.sh changed but SCRIPT_VERSION did not grow ($old -> $new)"
  exit 1
fi
