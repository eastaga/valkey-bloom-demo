#!/usr/bin/env bash
set -euo pipefail

KEY="${1:-tiny_usernames}"
PREFIX="${PREFIX:-random}"
START="${START:-1}"
SLEEP_SECONDS="${SLEEP_SECONDS:-1}"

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
printf "Bloom key : %s\n" "$KEY"
printf "Pattern   : %s<N> starting at %s\n" "$PREFIX" "$START"
printf "Interval  : %ss\n\n" "$SLEEP_SECONDS"
printf "Press Ctrl+C to stop.\n\n"

n="$START"
while true; do
  candidate="${PREFIX}${n}"
  exists_raw="$(docker exec "$CONTAINER" "$CLI" BF.EXISTS "$KEY" "$candidate" | tr -d '\r')"

  if [[ "$exists_raw" == "1" ]]; then
    result="PRESENT"
  else
    result="NOT PRESENT"
  fi

  printf "%s | %-11s | %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" "$result" "$candidate"

  n=$((n + 1))
  sleep "$SLEEP_SECONDS"
done
