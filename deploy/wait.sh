#!/usr/bin/env bash
# Waits until the stack of this folder serves: the vocabulary loader exited 0 and the real-time process logged its start
# (it does so once the semantic service answered its list of manifests, so the whole stack is up then). Exit code 0
# then; the logs of what failed otherwise.
#   ./wait.sh                              the production profile (docker compose up -d)
#   ./wait.sh -f compose.yaml -f lab.yaml  the lab profile: the same -f options as the up command
set -euo pipefail
cd "$(dirname "$0")"
compose() { docker compose "$@"; }
files=("$@")

status="$(docker inspect -f '{{.State.ExitCode}}' "$(compose "${files[@]}" ps -aq vocabulary)" 2> /dev/null || echo missing)"
if [ "$status" != 0 ]; then
  echo "the vocabulary loader did not succeed (exit code $status)"
  compose "${files[@]}" logs --no-log-prefix vocabulary | tail -20
  compose "${files[@]}" logs --no-log-prefix fuseki | tail -20
  exit 1
fi
compose "${files[@]}" logs --no-log-prefix vocabulary | grep "vocabulary and units loaded" || true

echo "waiting for the semantic service and the real-time process"
# The grep reads to the end: under pipefail a grep -q that stops at the first match makes docker compose logs fail.
for i in $(seq 1 120); do
  if compose "${files[@]}" logs --no-log-prefix realtime 2> /dev/null | grep "OPC UA server started" > /dev/null; then
    echo "up after ${i} s: $(compose "${files[@]}" logs --no-log-prefix realtime | grep "OPC UA server started" | tail -1 | sed 's/.*OPC UA server started/OPC UA server started/' | cut -c1-160)"
    exit 0
  fi
  sleep 1
done
echo "the stack did not come up in 120 s"
compose "${files[@]}" ps
compose "${files[@]}" logs --no-log-prefix --tail 40 semantic
compose "${files[@]}" logs --no-log-prefix --tail 40 realtime
exit 1
