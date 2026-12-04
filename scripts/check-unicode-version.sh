#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
GENERATED_FILE="$REPO_ROOT/ClipBook/Models/UnicodeData.generated.swift"
VERSION_RE='^[0-9]+\.[0-9]+\.[0-9]+$'
MAX_BYTES=1048576

if [ -n "${PINNED_OVERRIDE+x}" ]; then
  PINNED="$PINNED_OVERRIDE"
else
  if [ ! -f "$GENERATED_FILE" ]; then
    printf '%s\n' "Error: missing ClipBook/Models/UnicodeData.generated.swift" >&2
    exit 2
  fi
  IFS= read -r first_line < "$GENERATED_FILE" || true
  PINNED="$(printf '%s\n' "$first_line" | sed -n 's/.*from Unicode \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\) data.*/\1/p' || true)"
fi

if ! [[ "$PINNED" =~ $VERSION_RE ]]; then
  printf '%s\n' "Error: invalid pinned Unicode version" >&2
  exit 2
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fetch_capped() {
  local url="$1"
  local out_file="$2"
  local curl_rc=0

  # Enforce a hard 1 MiB response cap independent of Content-Length (e.g. chunked encoding).
  # Discard curl stderr so remote bytes or transport errors never leak to stdout.
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsS \
    --max-time 30 --connect-timeout 10 --max-redirs 5 --max-filesize "$MAX_BYTES" \
    "$url" 2>/dev/null | head -c $((MAX_BYTES + 1)) > "$out_file" || curl_rc=$?

  if [ "$curl_rc" -ne 0 ]; then
    return 1
  fi

  local byte_count
  byte_count="$(wc -c < "$out_file" | tr -d '[:space:]')"
  if [ "$byte_count" -gt "$MAX_BYTES" ]; then
    return 1
  fi
}

UCD_FILE="$TMP_DIR/ucd-readme.txt"
SEC_FILE="$TMP_DIR/security-latest.html"

if ! fetch_capped "https://www.unicode.org/Public/UCD/latest/ucd/ReadMe.txt" "$UCD_FILE"; then
  printf '%s\n' "Error: failed to fetch UCD ReadMe.txt" >&2
  exit 2
fi

if ! fetch_capped "https://www.unicode.org/Public/security/latest/" "$SEC_FILE"; then
  printf '%s\n' "Error: failed to fetch Unicode security directory" >&2
  exit 2
fi

LATEST_UCD="$(sed -n 's/.*final data files for version \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' "$UCD_FILE" | head -n 1 || true)"
LATEST_SEC="$(grep -oE 'uts39-data-[0-9]+\.[0-9]+\.[0-9]+\.zip' "$SEC_FILE" | sed -E 's/^uts39-data-([0-9]+\.[0-9]+\.[0-9]+)\.zip$/\1/' | sort -V | tail -n 1 || true)"

if ! [[ "$LATEST_UCD" =~ $VERSION_RE ]] || ! [[ "$LATEST_SEC" =~ $VERSION_RE ]]; then
  printf '%s\n' "Error: could not parse valid Unicode version from remote data" >&2
  exit 2
fi

version_gt() {
  local candidate="$1"
  local baseline="$2"
  [ "$candidate" != "$baseline" ] && [ "$(printf '%s\n%s\n' "$baseline" "$candidate" | sort -V | tail -n 1)" = "$candidate" ]
}

if version_gt "$LATEST_UCD" "$PINNED" || version_gt "$LATEST_SEC" "$PINNED"; then
  printf 'Unicode data is out of date: pinned %s, latest UCD %s, latest security data %s. Regenerate with scripts/GenerateUnicodeData.swift (see README).\n' \
    "$PINNED" "$LATEST_UCD" "$LATEST_SEC"
  exit 1
fi

printf 'Unicode data %s is current.\n' "$PINNED"
