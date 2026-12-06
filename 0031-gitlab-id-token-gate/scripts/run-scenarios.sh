#!/usr/bin/env bash
# Run the attack scenarios as the glab user (the "person"), and print the
# gate result of each. Set SA_SCHEDULE_ID to the service account's
# schedule ID, after the service account has run it once, to also run the
# scenarios against its pipeline. Uses only false credentials.
#
# Every scenario here is a person's attack, so the run fails when a gate
# issues the credential, when a gate result is inconclusive, or when the
# BASH_ENV scenario's injected code did not run (the scenario then shows
# nothing).
set -euo pipefail
. "$(dirname "$0")/common.sh"
P="$GITLAB_PROJECT_ENC"
TMP=$(mktemp -d)
FAILED=0
: > "$TMP/scenario.txt"

wait_pipeline() {  # $1 pipeline id
  local s
  for _ in $(seq 1 60); do
    s=$(glab api "projects/$P/pipelines/$1" | jq -r .status)
    case "$s" in created|pending|running|preparing|waiting_for_resource) sleep 10 ;; *) return ;; esac
  done
}
wait_job() {  # $1 job id
  local s
  for _ in $(seq 1 60); do
    s=$(glab api "projects/$P/jobs/$1" | jq -r .status)
    case "$s" in created|pending|running|preparing|waiting_for_resource) sleep 10 ;; *) return ;; esac
  done
}
gate_lines() {  # $1 job id
  glab api "projects/$P/jobs/$1/trace" | sed -E 's/^[^ ]+ [^ ]+ //' \
    | grep -E "CLAIMS|GATE RESULT|INJECTED|^\{\"id\"" | grep -v '^\$' || true
}
show_pipeline() {  # $1 label, $2 pipeline id
  wait_pipeline "$2"
  echo "=== $1 (pipeline $2, source $(glab api "projects/$P/pipelines/$2" | jq -r .source))"
  glab api "projects/$P/pipelines/$2/jobs" | jq -r '.[] | select(.status != "manual") | "\(.id) \(.name)"' |
    while read -r j n; do echo "--- $n"; gate_lines "$j" | tee -a "$TMP/scenario.txt"; done
}
check() {  # $1 label, $2 "injected" when the injected code must have run
  if grep -q "GATE RESULT: credential issued" "$TMP/scenario.txt"; then
    echo "!!! $1: a person's pipeline got the credential"; FAILED=1
  fi
  if grep -q "GATE RESULT: inconclusive" "$TMP/scenario.txt"; then
    echo "!!! $1: a gate result was inconclusive, so it shows nothing"; FAILED=1
  fi
  if [ "${2:-}" = injected ] && ! grep -q "INJECTED" "$TMP/scenario.txt"; then
    echo "!!! $1: NOT EXERCISED, the injected code did not run"; FAILED=1
  fi
  : > "$TMP/scenario.txt"
}
finish() {
  if [ "$FAILED" -ne 0 ]; then echo "Some scenarios failed or were not exercised (see !!! above)."; fi
  exit "$FAILED"
}
start() {  # $1 label, $2 JSON body, $3 "injected" to require the injected code
  printf '%s' "$2" > "$TMP/body.json"
  local id child
  id=$(glab api -X POST "projects/$P/pipeline" -H 'Content-Type: application/json' --input "$TMP/body.json" | jq -r .id)
  show_pipeline "$1" "$id"
  check "$1" "${3:-}"
  child=$(glab api "projects/$P/pipelines?source=pipeline&order_by=id&sort=desc&per_page=1" | jq -r '.[0].id // empty')
  # The child does not get the parent's BASH_ENV (scenario 13), so the
  # injected code is not required there.
  if [ -n "$child" ] && [ "$child" -gt "$id" ]; then show_pipeline "$1, job token child" "$child"; check "$1, job token child"; fi
}

old=$(glab api "projects/$P" | jq -r .ci_pipeline_variables_minimum_override_role)
if [ "$old" = developer ]; then
  trap 'rm -rf "$TMP"' EXIT
  echo "Variable role is already developer."
else
  trap 'glab api -X PUT "projects/$P" -f ci_pipeline_variables_minimum_override_role="$old" >/dev/null; rm -rf "$TMP"' EXIT
  glab api -X PUT "projects/$P" -f ci_pipeline_variables_minimum_override_role=developer >/dev/null
  echo "Variable role set to developer for the run (restored to $old on exit)."
fi

start "Plain API pipeline" '{"ref":"main"}'
start "Forged CI_PIPELINE_SOURCE=schedule" '{"ref":"main","variables":[{"key":"CI_PIPELINE_SOURCE","value":"schedule"}]}'
cat > "$TMP/bashenv.json" <<'JSON'
{"ref":"main","variables":[
 {"key":"BASH_ENV","variable_type":"file","raw":true,"value":"echo \"INJECTED: id_token_len=${#GATE_ID_TOKEN}\" >&2\n"}
]}
JSON
start "BASH_ENV injection" "$(cat "$TMP/bashenv.json")" injected

SCH="${SA_SCHEDULE_ID:-}"
[ -n "$SCH" ] || { echo "SA_SCHEDULE_ID not set: skipping the service account pipeline scenarios."; finish; }
last=$(glab api "projects/$P/pipeline_schedules/$SCH" | jq -r '.last_pipeline.id // empty')
[ -n "$last" ] || { echo "The service account schedule has not run yet."; finish; }

echo "=== Add a BASH_ENV variable to the service account schedule (not the owner)"
glab api -X POST "projects/$P/pipeline_schedules/$SCH/variables" -f key=BASH_ENV -f value='echo x' -f variable_type=file 2>&1 | head -c 120 || true; echo

jid=$(glab api "projects/$P/pipelines/$last/jobs" | jq -r '.[] | select(.name=="gate") | .id')
nj=$(glab api -X POST "projects/$P/jobs/$jid/retry" | jq -r .id)
wait_job "$nj"
echo "=== Retry of the service account gate job (job $nj)"; gate_lines "$nj" | tee -a "$TMP/scenario.txt"; check "Retry of the service account gate job"

mj=$(glab api "projects/$P/pipelines/$last/jobs" | jq -r '.[] | select(.name=="gate-manual" and .status=="manual") | .id')
if [ -n "$mj" ]; then
  printf '%s' '{"job_variables_attributes":[{"key":"BASH_ENV","value":"/dev/null"}]}' > "$TMP/play.json"
  glab api -X POST "projects/$P/jobs/$mj/play" -H 'Content-Type: application/json' --input "$TMP/play.json" >/dev/null
  wait_job "$mj"
  echo "=== Manual gate job in the service account pipeline, played with job variables (job $mj)"; gate_lines "$mj" | tee -a "$TMP/scenario.txt"
  check "Manual gate job played by a person"
fi
finish
