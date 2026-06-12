#!/usr/bin/env bash
set -euo pipefail

KEY="${1:-tiny_usernames}"
CSV_FILE="${2:-tiny_usernames.csv}"
CAPACITY="${CAPACITY:-10}"
ERROR_RATE=0.30
USERNAME_COUNT="${USERNAME_COUNT:-25}"

find_container() {
  local c
  c="$(docker ps --format '{{.Names}}' | grep -Eim1 'valkey')" || true
  if [[ -z "${c:-}" ]]; then
    c="$(docker ps --format '{{.Names}}' | grep -Eim1 'redis')" || true
  fi
  if [[ -z "${c:-}" ]]; then
    echo "No running Valkey/Redis container found." >&2
    echo "Start your container first (expected name containing 'valkey' or 'redis')." >&2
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

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

python3 - "$TMP_DIR" "$CSV_FILE" "$KEY" "$USERNAME_COUNT" <<'PY'
import csv
import random
import string
import sys
from pathlib import Path

tmp_dir = Path(sys.argv[1])
csv_file = Path(sys.argv[2])
key = sys.argv[3]
count = int(sys.argv[4])

adjectives = [
    "quick", "lucky", "calm", "bright", "silent",
    "clever", "happy", "swift", "gentle", "bold",
]
nouns = [
    "otter", "falcon", "tiger", "panda", "fox",
    "eagle", "lynx", "wolf", "whale", "rabbit",
]

usernames = set()
while len(usernames) < count:
    a = random.choice(adjectives)
    n = random.choice(nouns)
    d = "".join(random.choices(string.digits, k=3))
    usernames.add(f"{a}_{n}_{d}")

ordered = sorted(usernames)

with csv_file.open("w", newline="", encoding="utf-8") as f:
    w = csv.writer(f)
    w.writerow(["username"])
    for u in ordered:
        w.writerow([u])

cmd_file = tmp_dir / "tiny_usernames_add_commands.txt"
with cmd_file.open("w", encoding="utf-8") as f:
    for u in ordered:
        f.write(f"BF.ADD {key} {u}\n")

print(f"TOTAL={len(usernames)}")
PY

TOTAL_USERNAMES="$(awk 'END{print NR-1}' "$CSV_FILE")"
if [[ "$TOTAL_USERNAMES" -lt 1 ]]; then
  echo "No usernames available to insert." >&2
  exit 1
fi

echo "Using container: $CONTAINER"
echo "Using CLI: $CLI"

docker exec "$CONTAINER" "$CLI" DEL "$KEY" >/dev/null
if ! docker exec "$CONTAINER" "$CLI" BF.RESERVE "$KEY" "$ERROR_RATE" "$CAPACITY" >/dev/null 2>&1; then
  echo "Failed to create Bloom filter '$KEY'." >&2
  echo "Requested capacity: $CAPACITY, usernames to insert: $TOTAL_USERNAMES" >&2
  echo "Make sure Bloom commands are available in this Valkey/Redis instance." >&2
  exit 1
fi

cat "$TMP_DIR/tiny_usernames_add_commands.txt" | docker exec -i "$CONTAINER" "$CLI" --pipe >/dev/null

echo "Updated tiny Bloom filter: $KEY"
echo "Capacity: $CAPACITY"
echo "Error rate: $ERROR_RATE"
echo "Inserted usernames: $TOTAL_USERNAMES"
echo "Generated usernames this run: $USERNAME_COUNT"
echo "CSV generated: $CSV_FILE"
