#!/usr/bin/env bash
# Wait for ONE Jenkins AI agent run to finish. Read-only: GET requests only.
#
# Usage: wait_build.sh <queue item URL | build URL> [timeout-minutes]
# Output: build_url=..., result=..., description=...
# Exit:   0 SUCCESS, 1 any other result, 2 usage/auth error, 3 timeout
set -euo pipefail

target=${1:-}
timeout_min=${2:-120}
: "${JENKINS_CI_URL:?not set}" "${JENKINS_CI_USER_ID:?not set}" "${JENKINS_CI_TOKEN:?not set}"
base=${JENKINS_CI_URL%/}

# Rebuild the URL on JENKINS_CI_URL so credentials never go to another host.
case "$target" in
  */queue/item/*) id=${target%/}; url="$base/queue/item/${id##*/}" ;;
  */job/*)        url="$base/job/${target#*/job/}"; url=${url%/} ;;
  *) echo "usage: wait_build.sh <queue item URL | build URL> [timeout-minutes]" >&2; exit 2 ;;
esac

get() { curl -fsSg --max-time 30 -u "$JENKINS_CI_USER_ID:$JENKINS_CI_TOKEN" "$1/api/json"; }
field() { python3 -I -c 'import sys,json
d=json.load(sys.stdin)
for k in sys.argv[1].split("."):
    d=(d or {}).get(k)
print("" if d is None else str(d).replace("\n"," "))' "$1"; }

deadline=$(( $(date +%s) + timeout_min * 60 ))
failures=0
while [ "$(date +%s)" -lt "$deadline" ]; do
  if json=$(get "$url"); then
    failures=0
    if [[ $url == */queue/item/* ]]; then
      [ "$(field cancelled <<<"$json")" = "True" ] && { echo "result=CANCELLED"; exit 1; }
      build=$(field executable.url <<<"$json")
      if [ -n "$build" ]; then
        url="$base/job/${build#*/job/}"; url=${url%/}
        echo "build_url=$url/"
        continue
      fi
    else
      result=$(field result <<<"$json")
      if [ -n "$result" ]; then
        echo "build_url=$url/"
        echo "result=$result"
        echo "description=$(field description <<<"$json")"
        [ "$result" = "SUCCESS" ] && exit 0 || exit 1
      fi
    fi
  else
    failures=$((failures + 1))
    [ "$failures" -ge 5 ] && { echo "error=cannot read $url" >&2; exit 2; }
  fi
  sleep 30
done
echo "result=TIMEOUT"
echo "url=$url"
exit 3
