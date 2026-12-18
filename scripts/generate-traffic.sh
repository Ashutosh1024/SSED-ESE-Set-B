#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
DURATION_SECONDS="${DURATION_SECONDS:-120}"
INTERVAL_SECONDS="${INTERVAL_SECONDS:-0.5}"
PID_FILE="${PID_FILE:-}"

if [[ -n "$PID_FILE" ]]; then
  echo $$ > "$PID_FILE"
  trap 'rm -f "$PID_FILE"; exit 0' INT TERM EXIT
else
  trap 'exit 0' INT TERM
fi

start_epoch=$(date +%s)
count=0
menu_ok=0
order_ok=0
errors=0

echo "Starting controlled traffic against ${BASE_URL} (duration=${DURATION_SECONDS}s, interval=${INTERVAL_SECONDS}s, pid=$$)"

while true; do
  now=$(date +%s)
  elapsed=$((now - start_epoch))
  if [[ "$DURATION_SECONDS" -gt 0 && "$elapsed" -ge "$DURATION_SECONDS" ]]; then
    break
  fi

  count=$((count + 1))
  if (( count % 3 == 0 )); then
    code=$(curl -sS -o /dev/null -w "%{http_code}" -X POST "${BASE_URL}/api/orders" \
      -H "Content-Type: application/json" \
      -d '{"items":[{"id":1,"name":"Margherita Pizza","price":249}]}' || echo "000")
    if [[ "$code" == "200" ]]; then
      order_ok=$((order_ok + 1))
    else
      errors=$((errors + 1))
    fi
  else
    code=$(curl -sS -o /dev/null -w "%{http_code}" "${BASE_URL}/api/menu" || echo "000")
    if [[ "$code" == "200" ]]; then
      menu_ok=$((menu_ok + 1))
    else
      errors=$((errors + 1))
    fi
  fi

  sleep "$INTERVAL_SECONDS"
done

echo "Traffic run finished: total=${count}, menu_200=${menu_ok}, order_200=${order_ok}, errors=${errors}"
