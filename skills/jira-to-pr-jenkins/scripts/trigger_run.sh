#!/usr/bin/env bash
# Trigger one Jenkins AI agent run on a personal branch of ai-agent-jenkins-runner.
#
# Usage: trigger_run.sh <AGENT_MODE> <OVERRIDE_PROPERTIES> \
#          [--failed-build-url <url>] [--jira-comment-url <url>]
# Env:   AI_AGENT_RUNNER_BRANCH (default: alan-prasetyo)
# Also records the run as an empty commit on that branch (best effort).
set -euo pipefail

branch=${AI_AGENT_RUNNER_BRANCH:-alan-prasetyo}
case "$branch" in
  main|master|ai-main|develop|release/*) echo "Error: '$branch' is a shared branch" >&2; exit 2 ;;
esac

mode=${1:-}
props=${2:-}
[ $# -ge 2 ] || { sed -n '2,8p' "$0" >&2; exit 2; }
shift 2
failed_url=""
comment_url=""
while [ $# -gt 0 ]; do
  case "$1" in
    --failed-build-url) failed_url=${2:?}; shift 2 ;;
    --jira-comment-url) comment_url=${2:?}; shift 2 ;;
    *) echo "Error: unknown flag '$1'" >&2; exit 2 ;;
  esac
done

case "$mode" in
  PLAN|IMPLEMENTATION|FIX_BUILD_ERROR|FIX_CODE_REVIEW|FIX_MERGE_CONFLICT|FIX_FROM_JIRA_COMMENT|CODE_REVIEW|FULL_DEVELOPMENT_CYCLE) ;;
  *) echo "Error: unknown AGENT_MODE '$mode'" >&2; exit 2 ;;
esac
[ "$mode" != FIX_BUILD_ERROR ] || [ -n "$failed_url" ] || { echo "Error: --failed-build-url required" >&2; exit 2; }
[ "$mode" != FIX_FROM_JIRA_COMMENT ] || [ -n "$comment_url" ] || { echo "Error: --jira-comment-url required" >&2; exit 2; }

: "${JENKINS_CI_URL:?not set}" "${JENKINS_CI_USER_ID:?not set}" "${JENKINS_CI_TOKEN:?not set}"
job="${JENKINS_CI_URL%/}/job/GitHub/job/gdncomm/job/GDN/job/RND-APPS/job/ai-agent-jenkins-runner/job/${branch//\//%252F}"
auth=(-u "$JENKINS_CI_USER_ID:$JENKINS_CI_TOKEN")

# Check the job first, so nothing is logged for a run that cannot start.
status=$(curl -s --max-time 30 -o /dev/null -w '%{http_code}' "${auth[@]}" "$job/api/json") || true
if [ "$status" != 200 ]; then
  echo "Error: no Jenkins job for branch '$branch' (HTTP $status)." >&2
  echo "Create the branch from main in gdncomm/ai-agent-jenkins-runner, then let Jenkins scan it." >&2
  exit 3
fi

log_run() {
  local dir repo=git@github.com:gdncomm/ai-agent-jenkins-runner.git
  dir=$(mktemp -d) || return 1
  git clone --quiet --depth 1 -b "$branch" "$repo" "$dir" &&
    git -C "$dir" commit --quiet --allow-empty -m "$mode

AGENT_MODE=$mode
FAILED_BUILD_URL=$failed_url
JIRA_COMMENT_URL=$comment_url

$props" &&
    git -C "$dir" push --quiet origin "HEAD:refs/heads/$branch"
  local rc=$?
  rm -rf "$dir"
  return $rc
}
log_run || echo "Warning: run not logged on '$branch'; triggering anyway." >&2

args=(--data-urlencode "AGENT_MODE=$mode" --data-urlencode "OVERRIDE_PROPERTIES=$props")
[ -z "$failed_url" ] || args+=(--data-urlencode "FAILED_BUILD_URL=$failed_url")
[ -z "$comment_url" ] || args+=(--data-urlencode "JIRA_COMMENT_URL=$comment_url")

headers=$(curl -s --max-time 60 -D - -o /dev/null -X POST "${auth[@]}" "${args[@]}" "$job/buildWithParameters")
status=$(awk 'NR==1{print $2}' <<<"$headers")
queue=$(awk 'tolower($1)=="location:"{print $2}' <<<"$headers" | tr -d '\r')
case "$status" in
  200|201|302) echo "Queue URL: $queue"; echo "Job URL: $job/" ;;
  *) echo "Error: trigger failed (HTTP $status). A new branch needs one manual build before it accepts parameters." >&2; exit 1 ;;
esac
