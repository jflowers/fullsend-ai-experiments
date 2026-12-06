#!/usr/bin/env bash
# Create the WIF pool, the GitLab OIDC provider with the gate condition,
# and a fake forge credential that only the pool can read.
set -euo pipefail
. "$(dirname "$0")/common.sh"

# Login and path can be renamed and then taken by someone else, so the
# condition also pins the immutable IDs. GitLab signs both as strings.
# glab reads GITLAB_HOST, so this works for self-managed too.
SA_USER_ID=$(glab api "users?username=${SA_LOGIN}" | jq -r '.[0].id // empty')
[ -n "$SA_USER_ID" ] || { echo "No GitLab user named ${SA_LOGIN} on ${GITLAB_HOST}" >&2; exit 1; }
PROJECT_ID=$(glab api "projects/${GITLAB_PROJECT_ENC}" | jq -r '.id // empty')
[ -n "$PROJECT_ID" ] || { echo "No GitLab project ${GITLAB_PROJECT} on ${GITLAB_HOST}" >&2; exit 1; }

COND="assertion.project_id == '${PROJECT_ID}' \
&& assertion.project_path == '${GITLAB_PROJECT}' \
&& assertion.ref == 'main' \
&& assertion.ref_protected == 'true' \
&& assertion.ci_config_ref_uri == '${GITLAB_HOST}/${GITLAB_PROJECT}//.gitlab-ci.yml@refs/heads/main' \
&& assertion.pipeline_source in ['schedule', 'pipeline', 'api'] \
&& assertion.user_id == '${SA_USER_ID}' \
&& assertion.user_login == '${SA_LOGIN}'"

JWK=()
[ -z "$JWKS_FILE" ] || JWK=(--jwk-json-path "$JWKS_FILE")

gcloud services enable secretmanager.googleapis.com sts.googleapis.com iam.googleapis.com --project "$GCP_PROJECT"
gcloud iam workload-identity-pools create "$POOL" --project "$GCP_PROJECT" --location global \
  --display-name "ID token gate experiment" --description "Experiment 0031. Delete with teardown.sh."
gcloud iam workload-identity-pools providers create-oidc "$PROVIDER" --project "$GCP_PROJECT" \
  --location global --workload-identity-pool "$POOL" --issuer-uri "https://${GITLAB_HOST}" ${JWK[@]+"${JWK[@]}"} \
  --allowed-audiences "$WIF_AUDIENCE" \
  --attribute-mapping "google.subject=assertion.sub,attribute.user_id=assertion.user_id,attribute.user_login=assertion.user_login,attribute.project_id=assertion.project_id,attribute.pipeline_source=assertion.pipeline_source,attribute.project_path=assertion.project_path" \
  --attribute-condition "$COND"
printf '%s' "FAKE-$(openssl rand -hex 12)" | gcloud secrets create "$SECRET" --project "$GCP_PROJECT" \
  --replication-policy automatic --data-file=- --labels purpose=experiment-0031
# Bind the secret to the service account's mapped user_id, not the whole
# pool, so a provider added to the pool later gets in only if it maps the
# same user_id. Adding a provider still widens the trust boundary. The
# provider condition above stays the main control.
gcloud secrets add-iam-policy-binding "$SECRET" --project "$GCP_PROJECT" \
  --role roles/secretmanager.secretAccessor \
  --member "principalSet://iam.googleapis.com/projects/${GCP_PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL}/attribute.user_id/${SA_USER_ID}" >/dev/null
echo "Gate condition: $COND"
