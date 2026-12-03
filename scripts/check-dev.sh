#!/usr/bin/env bash
# Run after the workload rollout and gateway release. Starts one short-lived probe job.
set -euo pipefail
cd "$(dirname "$0")/.."
dev=$(terraform output -json dev)
group=$(jq -er .resource_group <<<"$dev")
portal=$(jq -er .portal_url <<<"$dev")
api=$(jq -er .api_name <<<"$dev")
job=$(jq -er .job_name <<<"$dev")
test "$(az containerapp show -g "$group" -n "$api" --query properties.configuration.ingress.external -o tsv | tr '[:upper:]' '[:lower:]')" = false
curl -fsS "$portal/config.json" | jq -e '(.apiScope | endswith("/access_as_user")) and (.tenantId | length > 0) and (.clientId | length > 0)' >/dev/null
test "$(curl -sS -o /dev/null -w '%{http_code}' "$portal/api/v1/editions")" = 401
probe=$(mktemp)
trap 'rm -f "$probe"' EXIT
az containerapp job show -g "$group" -n "$job" --query properties.template -o json |
  jq -e --rawfile code scripts/probe_worker.py '
    if (.containers | length) != 1 or .containers[0].name != "supervisor"
    then error("unexpected supervisor job template")
    else .containers[0].command = ["python"] | .containers[0].args = ["-c", $code] end' > "$probe"
execution=$(az containerapp job start -g "$group" -n "$job" --yaml "$probe" --query name -o tsv)
test -n "$execution"
for ((i=0;i<60;i++)); do
  status=$(az containerapp job execution show -g "$group" -n "$job" --job-execution-name "$execution" --query properties.status -o tsv)
  case "$status" in
    Succeeded) echo "DEV probe passed ($execution)"; exit 0 ;;
    Failed|Stopped) echo "DEV probe $execution ended with $status" >&2; exit 1 ;;
  esac
  sleep 5
done
echo "Timed out waiting for $execution" >&2
exit 1
