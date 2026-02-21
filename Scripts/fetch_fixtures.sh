#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$REPO_ROOT/Tests/PBXProjKitTests/Fixtures/OSS"
mkdir -p "$DEST"

FORCE=0; [[ "${1:-}" == "--force" ]] && FORCE=1

# Curated list: "DisplayName owner/repo"
PROJECTS=(
  "Alamofire       Alamofire/Alamofire"
  "CryptoSwift     krzyzanowskim/CryptoSwift"
  "SwiftyJSON      SwiftyJSON/SwiftyJSON"
  "SwiftFormat     nicklockwood/SwiftFormat"
  "Lottie          airbnb/lottie-ios"
  "Realm           realm/realm-swift"
  "Nuke            kean/Nuke"
  "SnapKit         SnapKit/SnapKit"
  "Charts          danielgindi/Charts"
  "RxSwift         ReactiveX/RxSwift"
  "SQLite          stephencelis/SQLite.swift"
  "KeychainAccess  kishikawakatsumi/KeychainAccess"
  "Yams            jpsim/Yams"
  "Quick           Quick/Quick"
  "Moya            Moya/Moya"
  "SDWebImage      SDWebImage/SDWebImage"
  "Euclid          nicklockwood/Euclid"
  "iCarousel       nicklockwood/iCarousel"
  "Rswift          mac-cain13/R.swift"
  "AFNetworking    AFNetworking/AFNetworking"
)

# Metadata accumulator for SOURCES.md
declare -a SOURCES_ROWS=()

# GitHub code search: 10 requests/minute for authenticated users.
SEARCH_DELAY=7

# Safe gh api: captures stdout only on success (exit 0); returns empty string on failure.
gh_api_safe() {
  local out
  if out=$(gh api "$@" 2>/dev/null); then
    echo "$out"
  fi
}

download_fixture() {
  local name="$1" owner_repo="$2"
  local pbx_dest="$DEST/${name}.pbxproj"
  local lic_dest="$DEST/${name}.LICENSE"

  echo "==> $name ($owner_repo)"

  # ── pbxproj ──────────────────────────────────────────────────────────────
  if [[ ! -f "$pbx_dest" || "$FORCE" -eq 1 ]]; then
    # Need to download: first find the file path via code search.
    local search_out
    search_out=$(gh_api_safe \
      "search/code?q=filename:project.pbxproj+repo:${owner_repo}&per_page=10")

    local pbx_path=""
    if [[ -n "$search_out" ]]; then
      pbx_path=$(echo "$search_out" | \
        jq -r '(.items // []) | map(select(.name == "project.pbxproj")) | .[0].path // empty' \
        2>/dev/null || true)
    fi

    if [[ -z "$pbx_path" || "$pbx_path" == "null" ]]; then
      echo "  [skip] $name: project.pbxproj not found (SPM-only repo, or rate-limited)"
      return 1
    fi

    echo "  found: $pbx_path"
    echo "  downloading pbxproj..."

    local raw
    if raw=$(gh_api_safe "repos/${owner_repo}/contents/${pbx_path}" \
        --header "Accept: application/vnd.github.v3.raw"); then
      printf '%s' "$raw" > "$pbx_dest"
    else
      rm -f "$pbx_dest"
      echo "  [fail] $name: could not download pbxproj"
      return 1
    fi

    # Validate it looks like a real pbxproj
    if ! head -1 "$pbx_dest" | grep -q '// !\$\*UTF8\*\$!'; then
      echo "  [fail] $name: downloaded file does not start with // !\$*UTF8*\$!"
      rm -f "$pbx_dest"
      return 1
    fi
  else
    echo "  [cache] pbxproj already present"
  fi

  # ── LICENSE ───────────────────────────────────────────────────────────────
  local spdx="unknown"
  if [[ ! -f "$lic_dest" || "$FORCE" -eq 1 ]]; then
    echo "  downloading license..."
    local lic_meta
    lic_meta=$(gh_api_safe "repos/${owner_repo}/license")
    if [[ -n "$lic_meta" ]]; then
      spdx=$(echo "$lic_meta" | jq -r '.license.spdx_id // "unknown"')
      echo "$lic_meta" | jq -r '.content // empty' | base64 --decode > "$lic_dest" 2>/dev/null || true
      [[ -s "$lic_dest" ]] || rm -f "$lic_dest"
    fi
  else
    echo "  [cache] LICENSE already present"
    local lic_meta
    lic_meta=$(gh_api_safe "repos/${owner_repo}/license" || true)
    [[ -n "$lic_meta" ]] && spdx=$(echo "$lic_meta" | jq -r '.license.spdx_id // "unknown"')
  fi

  # ── record metadata ───────────────────────────────────────────────────────
  local repo_url="https://github.com/${owner_repo}"
  local today; today=$(date -u +%Y-%m-%d)
  SOURCES_ROWS+=("| $name | [$owner_repo]($repo_url) | $spdx | $today |")

  return 0
}

SUCCEEDED=()
FAILED=()
NEED_SEARCH=0  # whether the next project will call the search API

for entry in "${PROJECTS[@]}"; do
  read -r name owner_repo <<< "$entry"
  local_pbx="$DEST/${name}.pbxproj"

  # Only rate-limit-throttle when we actually need to call the search API.
  if [[ ! -f "$local_pbx" || "$FORCE" -eq 1 ]]; then
    if [[ "$NEED_SEARCH" -eq 1 ]]; then
      echo "  (waiting ${SEARCH_DELAY}s — code search rate limit)"
      sleep "$SEARCH_DELAY"
    fi
    NEED_SEARCH=1
  fi

  if download_fixture "$name" "$owner_repo"; then
    SUCCEEDED+=("$name")
  else
    FAILED+=("$name")
  fi
  echo ""
done

# ── SOURCES.md ────────────────────────────────────────────────────────────────
SOURCES_MD="$DEST/SOURCES.md"
{
  echo "# OSS Fixture Sources"
  echo ""
  echo "These \`.pbxproj\` files are collected from open-source projects for round-trip testing."
  echo "Each file is redistributed under its original license with attribution."
  echo ""
  echo "| Project | Repository | License | Fetched |"
  echo "|---------|-----------|---------|---------|"
  for row in "${SOURCES_ROWS[@]}"; do
    echo "$row"
  done
  echo ""
  echo "_Generated by \`Scripts/fetch_fixtures.sh\` on $(date -u +%Y-%m-%d)_"
} > "$SOURCES_MD"

echo "============================================"
echo "Succeeded (${#SUCCEEDED[@]}): ${SUCCEEDED[*]:-none}"
echo "Failed    (${#FAILED[@]}):    ${FAILED[*]:-none}"
echo "SOURCES.md → $SOURCES_MD"
echo "============================================"

[[ ${#FAILED[@]} -gt 0 ]] && exit 1 || exit 0
