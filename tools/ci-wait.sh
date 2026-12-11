#!/bin/bash
# 一次性：轮询某个 CI run 直到结束，打印 conclusion 与 jobs
set -u
RUN="${1:-45987055545}"
REPO="spasmodiczz/ios-redmi2-msm8916"
# Proxy is only needed when GitHub is unreachable directly; set
# NO_PROXY_GITHUB=1 (or define HTTPS_PROXY yourself) to skip it.
if [ -z "${HTTPS_PROXY:-}" ] && [ -z "${NO_PROXY_GITHUB:-}" ]; then
  export HTTPS_PROXY=http://127.0.0.1:7897
  export HTTP_PROXY=http://127.0.0.1:7897
fi
MAX_MIN="${2:-45}"
deadline=$(( $(date +%s) + MAX_MIN * 60 ))
while [ "$(date +%s)" -lt "$deadline" ]; do
  js=$(curl -s --max-time 20 "https://api.github.com/repos/$REPO/actions/runs/$RUN")
  line=$(printf '%s' "$js" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print(d.get('status'), d.get('conclusion'), d.get('updated_at'))
except Exception as e:
    print('parse-error', e)
")
  echo "[$(date +%H:%M:%S)] $line"
  case "$line" in
    completed*) echo "=== DONE ==="; rc=0; break;;
  esac
  sleep 40
done
if [ "${rc:-1}" -ne 0 ]; then
  echo "=== TIMEOUT after ${MAX_MIN} min (still not completed) ==="
fi
echo "--- jobs ---"
curl -s --max-time 20 "https://api.github.com/repos/$REPO/actions/runs/$RUN/jobs" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
except Exception as e:
    print('jobs query failed:', e); raise SystemExit(0)
for j in d.get('jobs',[]):
    print(j['name'], '|', j['status'], '|', j.get('conclusion'))
    for s in j.get('steps',[]):
        if s.get('conclusion') not in (None,'success','skipped'):
            print('   FAILED STEP:', s['name'], s.get('conclusion'))
"
exit "${rc:-2}"
