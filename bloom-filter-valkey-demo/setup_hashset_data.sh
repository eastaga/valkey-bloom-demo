#!/usr/bin/env bash
set -euo pipefail

SET_KEY="${1:-crawled:set}"
COUNT="${COUNT:-100000}"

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

python3 - "$TMP_DIR" "$COUNT" "$SET_KEY" <<'PY'
import random
import sys
from pathlib import Path

tmp_dir = Path(sys.argv[1])
N = int(sys.argv[2])
set_key = sys.argv[3]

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

cmd_file = tmp_dir / "set_add_commands.txt"
with cmd_file.open("w", encoding="utf-8") as f:
    for i in range(N):
        url = gen_url(i + 1)
        f.write(f"SADD {set_key} {url}\n")
PY

echo "Using container: $CONTAINER"
echo "Using CLI: $CLI"

docker exec "$CONTAINER" "$CLI" DEL "$SET_KEY" >/dev/null
cat "$TMP_DIR/set_add_commands.txt" | docker exec -i "$CONTAINER" "$CLI" --pipe >/dev/null

inserted="$(docker exec "$CONTAINER" "$CLI" SCARD "$SET_KEY" | tr -d '\r')"

if [[ "$inserted" != "$COUNT" ]]; then
  echo "Inserted count mismatch. Expected: $COUNT, Actual: $inserted" >&2
  exit 1
fi

echo "Created set key: $SET_KEY"
echo "Inserted URLs: $inserted"
