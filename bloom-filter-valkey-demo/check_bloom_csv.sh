#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <csv_file> [bloom_key]"
  echo "Example: $0 present_urls.csv crawled:urls"
  exit 1
fi

CSV_FILE="$1"
KEY="${2:-crawled:urls}"

if [[ ! -f "$CSV_FILE" ]]; then
  echo "CSV file not found: $CSV_FILE" >&2
  exit 1
fi

find_container() {
  local c
  c="$(docker ps --format '{{.Names}}' | grep -Eim1 'valkey')" || true
  if [[ -z "${c:-}" ]]; then
    c="$(docker ps --format '{{.Names}}' | grep -Eim1 'redis')" || true
  fi
  if [[ -z "${c:-}" ]]; then
    echo "No running Valkey/Redis container found." >&2
    exit 1
  fi
  echo "$c"
}

find_cli() {
  local container="$1"
  if docker exec "$container" sh -lc 'command -v valkey-cli >/dev/null 2>&1'; then
    echo "valkey-cli"
  elif docker exec "$container" sh -lc 'command -v redis-cli >/dev/null 2>&1'; then
    echo "redis-cli"
  else
    echo "No valkey-cli/redis-cli found in container: $container" >&2
    exit 1
  fi
}

CONTAINER="$(find_container)"
CLI="$(find_cli "$CONTAINER")"

if ! docker exec "$CONTAINER" "$CLI" BF.INFO "$KEY" >/dev/null 2>&1; then
  echo "Bloom filter '$KEY' not found (or BF module unavailable)." >&2
  exit 1
fi

printf "Container: %s\n" "$CONTAINER"
printf "Bloom key: %s\n\n" "$KEY"
printf "%-4s | %-11s | %s\n" "No." "BF Result" "URL"
printf "%s\n" "--------------------------------------------------------------------------------"

total=0
present=0
not_present=0

while IFS=, read -r url _rest; do
  url="${url%$'\r'}"
  if [[ -z "$url" ]]; then
    continue
  fi
  if [[ "$url" == "url" ]]; then
    continue
  fi

  total=$((total + 1))
  exists_raw="$(docker exec "$CONTAINER" "$CLI" BF.EXISTS "$KEY" "$url" | tr -d '\r')"

  if [[ "$exists_raw" == "1" ]]; then
    result="PRESENT"
    present=$((present + 1))
  else
    result="NOT PRESENT"
    not_present=$((not_present + 1))
  fi

  printf "%-4s | %-11s | %s\n" "$total" "$result" "$url"
done < "$CSV_FILE"

printf "\nSummary\n"
printf "%s\n" "-------"
printf "Total URLs checked : %d\n" "$total"
printf "Present            : %d\n" "$present"
printf "Not present        : %d\n" "$not_present"
