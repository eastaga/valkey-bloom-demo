#!/usr/bin/env bash
set -euo pipefail

KEY="${3:-crawled:urls}"
CAPACITY="${CAPACITY:-100000}"
ERROR_RATE="${ERROR_RATE:-0.01}"
PRESENT_CSV="${1:-present_urls.csv}"
ABSENT_CSV="${2:-absent_urls.csv}"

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

python3 - "$TMP_DIR" "$CAPACITY" "$KEY" "$PRESENT_CSV" "$ABSENT_CSV" <<'PY'
import csv
import random
import sys
from pathlib import Path

tmp_dir = Path(sys.argv[1])
N = int(sys.argv[2])
key = sys.argv[3]
present_csv = Path(sys.argv[4])
absent_csv = Path(sys.argv[5])

domains = [
    "valkey.io", "github.com", "stackoverflow.com", "medium.com",
    "dev.to", "techcrunch.com", "wired.com", "news.ycombinator.com",
    "infoq.com", "highscalability.com", "martin.kleppmann.com",
    "engineering.linkedin.com", "netflixtechblog.com", "discord.com",
]
paths = [
    "blog", "articles", "posts", "engineering", "open-source",
    "databases", "distributed-systems", "caching", "performance",
    "redis", "valkey", "bloom-filters", "data-structures", "infra",
]

def gen_url(seed: int) -> str:
    r = random.Random(seed)
    d = domains[r.randrange(len(domains))]
    p1 = paths[r.randrange(len(paths))]
    p2 = paths[r.randrange(len(paths))]
    ident = r.randrange(99999) + 10000
    return f"https://{d}/{p1}/{p2}/{ident}"

urls = [gen_url(i + 1) for i in range(N)]
cmd_file = tmp_dir / "bf_add_commands.txt"
with cmd_file.open("w", encoding="utf-8") as f:
    for url in urls:
        f.write(f"BF.ADD {key} {url}\n")

step = max(1, N // 100)
present = [urls[i * step] for i in range(100)]
absent = [gen_url(500001 + i) for i in range(100)]

with present_csv.open("w", newline="", encoding="utf-8") as f:
    w = csv.writer(f)
    w.writerow(["url"])
    for u in present:
        w.writerow([u])

with absent_csv.open("w", newline="", encoding="utf-8") as f:
    w = csv.writer(f)
    w.writerow(["url"])
    for u in absent:
        w.writerow([u])
PY

echo "Using container: $CONTAINER"
echo "Using CLI: $CLI"

docker exec "$CONTAINER" "$CLI" DEL "$KEY" >/dev/null
if ! docker exec "$CONTAINER" "$CLI" BF.RESERVE "$KEY" "$ERROR_RATE" "$CAPACITY" NONSCALING >/dev/null 2>&1; then
  echo "Failed to create Bloom filter '$KEY'." >&2
  echo "Make sure Bloom commands are available in this Valkey/Redis instance." >&2
  exit 1
fi

cat "$TMP_DIR/bf_add_commands.txt" | docker exec -i "$CONTAINER" "$CLI" --pipe >/dev/null

echo "Created Bloom filter: $KEY"
echo "Inserted URLs: $CAPACITY"
echo "Present CSV: $PRESENT_CSV"
echo "Absent CSV: $ABSENT_CSV"
