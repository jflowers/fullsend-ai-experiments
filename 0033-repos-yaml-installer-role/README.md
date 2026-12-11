---
title: "33. Apply repos.yaml on merge under a mint installer role"
status: Concluded
topics:
  - security
  - mint
  - installation
  - github-apps
---

# 33. Apply repos.yaml on merge under a mint installer role

Date: 2026-12-03

Related: [fullsend#10013](https://github.com/fullsend-ai/fullsend/issues/10013),
ADR 0101 ([fullsend#10088](https://github.com/fullsend-ai/fullsend/pull/10088)),
ADR 0084 ([fullsend#9272](https://github.com/fullsend-ai/fullsend/pull/9272)),
[experiment 0024](../0024-codeowners-app-matrix/),
experiment 0031 (GitLab ID token gate).

This document uses ASD-STE100 (Simplified Technical English).

## Hypothesis

ADR 0101 proposes a managed workflow that applies `repos.yaml` after a merge.
The workflow receives a token from a new mint `installer` role. The mint gives
the `write` level only to the upstream apply workflow, on a push to the default
branch, for the calling repository.

The ADR makes claims that nobody has tested. This experiment tests them before
maintainers accept the ADR.

| ID | Statement | Result |
|----|-----------|--------|
| H1a | The mint can give `installer`/`write` to one workflow file only. Other allowed workflows, for example `reusable-dispatch.yml`, cannot receive it. | Not supported by the unchanged mint. Confirmed with fix A (sandbox, real OIDC tokens). |
| H1b | The mint can refuse `installer`/`write` when the run is not a push to the default branch: a pull request run, a push to another branch, or a manual run. | Not supported by the unchanged mint. Confirmed with fix A (sandbox, real OIDC tokens). |
| H1c | The mint gives `installer`/`write` only for the calling repository. A request for another repository fails. | Confirmed on both mints, while no foreign grant exists (Finding 1). |
| H2 | Under an `installer`/`write` token, `repos install` completes on a sandbox repository: variables, secrets and the scaffold commit. | Confirmed with sign-off off. With sign-off on, install stops before any write (#8514). A second apply fails until the first apply's `repos.yaml` changes are merged. |
| H3 | When apply must change `repos.yaml`, it opens a pull request. After a person merges that pull request, the next apply makes no more changes to `repos.yaml`. | Confirmed. Two apply runs in total. Install rewrites the full file (Finding 6). |
| H4a | With a code owners rule on `repos.yaml` and a ruleset that requires code owner review, the `installer` App cannot approve or merge a pull request that changes `repos.yaml`. | Confirmed. Merges and a direct push fail. The App cannot delete the ruleset. |
| H4b | Without the ruleset, the code owners rule alone does not stop the `installer` App. | Confirmed. The App merged two pull requests and pushed to the default branch (Finding 9). |
| H5 | A pull request from a fork gets no dry run and no mint token. | Confirmed. The run gets no OIDC request token, so no mint request occurs. The check job fails, not skips. |
| H6 | The `read` level is sufficient for `repos install --dry-run` and `repos status`. The workflow's own `GITHUB_TOKEN` writes the pull request comment and the drift issue. | Confirmed. `read` must keep `secrets: read`: without it, both commands fail with 403. |

H1c, H4b and H5 are expected results. They are checks, not open questions.
H4b is in the table because it shows why install must also set up a ruleset,
not only a code owners entry.

## Approach

### Test infrastructure

- **Org:** a sandbox GitHub org where the experimenter is an owner. The name
  is in the environment variable `SANDBOX_ORG`. Do not write it in this
  repository.
- **Repositories:**
  - `$SANDBOX_ORG/installer-target`: the repository that fullsend installs to.
    It holds `repos.yaml`.
  - `$SANDBOX_ORG/installer-other`: a second repository for H1c.
  - `$SANDBOX_ORG/installer-host`: the workflow host. It holds the test
    copies of the reusable apply workflow and of a stand-in for
    `reusable-dispatch.yml`. The mint lists it in `WORKFLOW_HOST_REPOS`.
  - `$SANDBOX_ORG-fork/installer-target`: a fork, for H5.
- **Apps:** one GitHub App, `installer`, installed on the target and the
  other repository. Permissions: Actions variables, Secrets, Contents,
  Pull requests, Workflows and Issues at write; Metadata at read. H2 records
  each permission that `repos install` really uses.
- **Mint:** a standalone mint (`cmd/mint`) from fullsend at a recorded SHA.
  A Cloudflare Tunnel makes it reachable from GitHub Actions. The PEM is
  `pems/installer.pem`. `ROLE_APP_IDS` maps `installer` to the App ID.
- **Role:** `CUSTOM_ROLE_PERMISSIONS` defines `installer` with two levels:

  ```json
  {"installer": {"levels": {
    "read":  {"actions_variables": "read", "secrets": "read", "contents": "read",
              "pull_requests": "read", "workflows": "read", "metadata": "read"},
    "write": {"actions_variables": "write", "secrets": "write", "contents": "write",
              "pull_requests": "write", "workflows": "write", "metadata": "read"}
  }}}
  ```

- **CLI:** the fullsend release that agrees with the `fullsend_ref` in
  `repos.yaml`. Record the version.

### Mint change for H1a and H1b

At the start, `ALLOWED_WORKFLOW_FILES` is one list for all roles. The mint
reads only `iss`, `aud`, `repository`, `repository_owner` and
`job_workflow_ref` from the OIDC token. Thus the unchanged mint cannot do
H1a or H1b. First, run H1a and H1b on the unchanged mint and record the
failure. Then test two changes on a local branch of fullsend:

1. **Binding and claims.** A role and level can name the workflow files that
   may request it. The mint also reads `event_name` and `ref`. For
   `installer`/`write`, it requires `event_name == push` and a `ref` equal to
   the default branch of the repository. The mint gets the default branch
   from the GitHub API with the installation token.
2. **Environment claim.** The apply job runs in a deployment environment,
   `fullsend-installer`. A deployment branch policy limits that environment
   to the default branch. The mint requires `environment ==
   fullsend-installer` for `installer`/`write`. The mint does no API lookup.

For each change, record the lines of code changed, the new configuration,
and the failure modes. Do not open a pull request to fullsend from this
experiment. The results go into ADR 0101 and ADR 0084.

### Procedure

| ID | Steps |
|----|-------|
| H1a | From the stand-in dispatch workflow, request `installer`/`write`. Expect a refusal. From the apply workflow, request the same. Expect a token. |
| H1b | Run the apply workflow on a pull request, on a push to a branch that is not the default, and with `workflow_dispatch`. Request `installer`/`write` each time. Expect three refusals. Then push to the default branch. Expect a token. |
| H1c | From the target repository, request `installer`/`write` with `repos: ["installer-other"]`. Expect a refusal. |
| H2 | Remove all fullsend variables and secrets from the target repository. Merge a `repos.yaml` change. Let the apply workflow run `repos install` with the token in `GH_TOKEN`. Record each step result, each 403 error, and each permission that the App must have. Record the failures from #8514 and #9959. |
| H3 | Merge a `repos.yaml` that install must change, for example an old `fullsend_ref`. Expect a pull request from apply, not a push. Merge that pull request. Expect one more apply run with no change to `repos.yaml`. Count the apply runs. |
| H4a | Add `repos.yaml @<owners-team>` to CODEOWNERS. Add a ruleset that requires one approval from code owners. With the `installer` write token, open a pull request that changes `repos.yaml`, approve it, and try to merge it. Expect a block. Also try a direct push to the default branch. |
| H4b | Remove the ruleset and do the H4a steps again. Record what the App can do. |
| H5 | From the fork, open a pull request that changes `repos.yaml`. Record which workflows run and whether a request to the mint occurs. |
| H6 | Run `repos install --dry-run` and `repos status` with an `installer`/`read` token. Record each 403 error. Write the comment and the issue with the job's `GITHUB_TOKEN` (`pull-requests: write`, `issues: write`). |

### Clean up

Delete the test App, the sandbox repositories, the tunnel and the PEM. Do
not commit tokens, PEMs, App IDs or the sandbox org name.

Clean up on 2026-12-11:

- The local mint and the tunnel are stopped.
- The test level `readns` is removed from the local mint configuration.
- The drift issues and the H1b pull request are closed.
- The code owners team from H4 is deleted. The code owners file in the
  target repository still names it.
- The H4 ruleset and the H4 variables were removed after H4.
- The fork from H5 is deleted.

The test App, the two sandbox repositories and the PEM are kept, so that a
later run can use them. Delete them when ADR 0101 is decided.

## Results

### H1: mint unit tests (2026-12-03)

These results come from unit tests in `internal/mintcore` with signed test
tokens and a fake GitHub API. They are not yet confirmed with real GitHub
OIDC tokens. The sandbox run must do that.

Branch: `experiment/0033-mint-installer-binding` in fullsend, from
`a94db02e7`. Tests: `internal/mintcore/role_policy_test.go`.

| ID | Unchanged mint | Fix A: binding, events, default branch | Fix B: binding, environment |
|----|----------------|----------------------------------------|-----------------------------|
| H1a | Not supported. `reusable-dispatch.yml` receives `installer`/`write`. | Confirmed. Only the bound workflow file receives the token. | Confirmed. Only the bound workflow file receives the token. |
| H1b | Not supported. A pull request run, a feature branch push and a manual run all receive `installer`/`write`. | Confirmed. The mint refuses `pull_request`, `workflow_dispatch`, a push to another branch and a tag. It accepts a push to the default branch. | Partly. The mint checks only the environment name. The deployment branch policy of the repository limits the branch. The mint cannot see that policy. |
| H1c | Confirmed, with one exception. See below. | Same. | Same. |

**The change.** A new setting, `ROLE_LEVEL_POLICY`, binds a role and level to
full workflow paths, for example
`fullsend-ai/fullsend/.github/workflows/reusable-repos-apply.yml`. Roles and
levels without a policy do not change. The `Claims` type reads three more
claims: `event_name`, `ref` and `environment`. Both the GCP verifier and the
JWKS verifier decode the full token, so no verifier change is necessary.

**Size.** The total is 161 lines of code without comments, plus 3 lines in
`Claims` and 7 lines in the handler:

- Shared part (policy type, parser, workflow binding, enforcement): about
  84 lines.
- Event check (fix A): about 10 lines.
- Default-branch check (fix A): 66 lines. The OIDC token does not contain
  the default branch. Thus each `installer`/`write` request costs one more
  App JWT, one installation lookup, one `metadata: read` token and one
  repository read.
- Environment check (fix B): 3 lines and no API call.

The GCP mint embeds each mint source file. A new file must also go into the
embed list in `internal/dispatch/gcf/provisioner.go` and into its test. The
GCP, standalone and Cloudflare Worker (WASM) mints all build.

**Finding 1: a repository can let another repository receive the token.**
A request from repository A for repository B is not refused at once. The
mint first reads `FULLSEND_FOREIGN_INSTALLER_REPOS` on repository B
(ADR 0083). If B lists A, A receives `installer`/`write` for B. ADR 0101
says that the workflow does not apply a manifest to other repositories.
That is true only when no repository sets this variable. The ADR must name
this opt-in, or the mint must refuse foreign grants for the `installer`
role.

**Finding 2: fix B depends on settings that the mint cannot see.** When a
job names an environment that does not exist, GitHub makes the environment
with no protection rules. A person with admin rights can also remove the
branch policy. In both cases, any branch and any event receive the token.
Fix B is safe only if install makes the environment first and nobody
changes it. The sandbox run must confirm this behavior.

**Finding 3: the read level is not bound.** The dispatch workflow can still
receive `installer`/`read` from a pull request. This is correct for the dry
run, but the read level can read the names of the repository's secrets and
variables. H6 must decide if `secrets: read` is necessary.

**Preliminary recommendation.** Use fix A for `write`. It does not depend on
repository settings, and its cost occurs only for `installer`/`write`
requests, which are rare. Fix B can be an added check, not the only check.

### H1: sandbox run (2026-12-07)

This run used real GitHub OIDC tokens. It confirms the unit-test results.

**Setup.**

- A test GitHub App with the permissions in "Test infrastructure". It is
  installed only on the target repository and the other repository.
- A standalone mint from `89b000261` on the experiment branch. A Cloudflare
  quick tunnel made it reachable from GitHub Actions. `PER_REPO_WIF_REPOS`
  lists the target and the other repository. `WORKFLOW_HOST_REPOS` lists the
  host repository. `ALLOWED_WORKFLOW_FILES` is
  `reusable-repos-apply.yml,reusable-dispatch.yml`.
- In the host repository: `reusable-repos-apply.yml` and a stand-in
  `reusable-dispatch.yml`. The two files are the same. Each requests an
  `installer` token, writes the result in the job summary, and revokes an
  issued token at once.
- In the target repository: `h1-mint.yml`. It runs five requests on each
  push, tag, pull request and `workflow_dispatch`: `write` from each
  workflow, `write` for the other repository, and `read` from each workflow.

Each trigger ran once on the unchanged mint and once with fix A. That is 10
runs and 50 requests.

**`write` for the calling repository:**

| Trigger | Unchanged: apply | Unchanged: dispatch | Fix A: apply | Fix A: dispatch |
|---------|------------------|---------------------|--------------|-----------------|
| Push to the default branch | Issued | Issued | Issued | Refused |
| Push to another branch | Issued | Issued | Refused | Refused |
| Push of a tag | Issued | Issued | Refused | Refused |
| Pull request (same repository) | Issued | Issued | Refused | Refused |
| `workflow_dispatch` on the default branch | Issued | Issued | Refused | Refused |

Fix A refuses with "workflow run not allowed for this role and level".

**`write` for the other repository (H1c):** refused in all 10 runs. On the
unchanged mint, and on a default-branch push with fix A, the error is "per-repo
mint requires repos to be exactly the requesting repository". Before it
refuses, the mint reads `FULLSEND_FOREIGN_INSTALLER_REPOS` on the other
repository (Finding 1). In the other fix A runs, the policy refuses the
request first.

**`read`:** issued in all 10 runs, from both workflows, also on the pull
request. This confirms Finding 3.

**Notes.**

- The OIDC token of a reusable workflow names the called workflow in
  `job_workflow_ref`, not the caller. The policy binds to the right file.
- The first quick tunnel request failed with HTTP 429 from Cloudflare. The
  second request worked. A quick tunnel is good enough for a test, not for a
  long run.
- Fork pull requests (H5) are not part of this run.

### H2: repos install under an App token (2026-12-07)

The sandbox from H1, with the fix A mint. The host `reusable-repos-apply.yml`
gets an `apply` mode: it checks out the calling repository, installs CLI
`v0.58.0` from the release asset, receives an `installer`/`write` token from
the mint, and runs `fullsend repos install <repo> -f repos.yaml` with the
token in `GH_TOKEN`. The target repository calls it on a push to the default
branch that changes `repos.yaml`. Each change below was a pull request that
was merged.

`inference.auth` is `openai-api-key`. Install does not run without an
inference method. The job supplies a fake placeholder key, because inference
is not part of H2.

| Run | `repos.yaml` change | Result |
|-----|---------------------|--------|
| 1 | Add `repos.yaml` (first install) | Success. Install complete: 1 installed, 0 failed. |
| 2 | Add `defaults.signoff: true` | Failure before any write. The `trace_context` check fails (see below). |
| 3 | Restore `trace_context` and `fullsend_ref` by hand; sign-off still on | Failure before any write: "signoff requires a GitHub user identity (name and email) — this is not available for GitHub App tokens". `GET /user` returns 403 "Resource not accessible by integration". This is #8514. |
| 4 | Remove `signoff` | Success. The scaffold pull request is reused ("Scaffold branch and PR up to date"). |

**What the App token wrote in run 1.**

- Variables: `FULLSEND_APP_SET`, `FULLSEND_MINT_URL`,
  `FULLSEND_REVIEW_CLIENT_ID` and `FULLSEND_TRACE_SIGNING_KEY_ID`.
- Secrets: `FULLSEND_OPENAI_API_KEY` and `FULLSEND_TRACE_SIGNING_KEY`.
- Scaffold: a pull request from the App's bot, not a push to the default
  branch. It adds `.fullsend/config.yaml` and three workflow files. GitHub
  shows the commit as Verified.

**Permissions.** Install used Actions variables, Secrets, Contents, Pull
requests and Workflows at write, and Metadata at read. Workflows is
necessary because the scaffold adds workflow files. Install did not use
Issues or any administration permission. It found the installation token and
skipped its OAuth scope check. No step returned 403 when sign-off was off.

**Finding 4: the `repos.yaml` changes from install are necessary, not
optional.** In run 1, install wrote `fullsend_ref`, `config.trace_context` and
`config.tracker.github.allowed_targets` into `repos.yaml` in the job. The job
did not keep these changes. In run 2, install refused the repository:
"`FULLSEND_TRACE_SIGNING_KEY_ID` is set and the repos.yaml entry has no
trace_context; install wrote nothing for it". Thus after the first apply,
each apply fails until a person merges the `repos.yaml` changes of the
first apply. The apply workflow must open that pull request. ADR 0101 says
this, but the CLI does not do it. The public values of `trace_context` were
also in `.fullsend/config.yaml` of the open scaffold pull request. A person
can restore them from there, as in run 3.

**Finding 5: the manifest selects the mint and the Apps.** With no mint
settings in `repos.yaml`, install set `FULLSEND_MINT_URL` to the public mint
and `FULLSEND_APP_SET` to `fullsend-ai`. A reviewer of a `repos.yaml` pull
request must see these values, because they select which mint and which
Apps the agents of the repository use.

**#9959 (organization-level inference secrets) was not tested.** Install
reads only repository secrets for `openai-api-key`, and this run supplied the
key. A test needs an organization secret and no repository secret.

### H3: the write-back pull request (2026-12-08)

The sandbox from H2, with the fix A mint. The host apply workflow gets a
write-back step. After install, if `repos.yaml` in the job is different from
the file in the commit, the step does these actions with the same
`installer`/`write` token:

1. It moves the branch `fullsend/repos-yaml-writeback` to the commit that the
   run applied.
2. It writes `repos.yaml` to that branch through the contents API.
3. It opens a pull request to the default branch, or updates the open pull
   request.

A second step keeps `repos.yaml` as a run artifact. The token is revoked when
the step ends.

The `repos.yaml` from H2 run 4 did not have
`config.tracker.github.allowed_targets`, because H2 did not keep the
write-back. Thus each apply had a change to write. A comment change in
`repos.yaml` started the first run.

| Run | Trigger | Result |
|-----|---------|--------|
| 1 | Merge a pull request that turns on the write-back and changes a comment in `repos.yaml` | Success. Install persisted `allowed_targets`. The step opened a write-back pull request from the App's bot. GitHub shows the commit as Verified. The artifact was uploaded. |
| 2 | Merge the write-back pull request | Success. Install did not change `repos.yaml`. The step opened no pull request. The artifact step was skipped. |

No more apply runs occurred. The write-back did not start a loop: the branch
push does not start the apply workflow, and only the person's merge does.

**The date in the header does not cause a loop.** Install adds the header
"Generated by fullsend on <date>" when it writes the file. In v0.58.0,
install writes the file only when it changed an entry (`manifestChanged` in
`internal/cli/repos.go`). Run 2 changed no entry, so install did not write the
file. An apply on a later day makes no change.

**Finding 6: install rewrites the full file.** The write-back pull request
does not change only the new keys. Install serializes the manifest again. It
removes all comments that the team wrote, changes the indentation from two
spaces to four, and replaces the first comment with its header. The diff
shows each line of the file as changed. A reviewer cannot easily find the
values that install added. Possible changes: install keeps comments and
format when it edits the file (an edit of the YAML node tree), or the
workflow writes the list of changed keys in the pull request description.

**Install writes variables and a secret on each apply.** Run 2 set three
variables and one secret again, although the values did not change. The
secret is the inference key that the job supplies. This does not change
`repos.yaml`, so H3 is not affected. A real apply workflow does not have the
inference key. H6 or the #9959 test must find what install does when the job
supplies no key and the secret exists.

### H6: the read level, the dry run and the drift check (2026-12-10)

The sandbox from H3, with the fix A mint. The host reusable workflow gets two
more modes. `dryrun` runs `repos install --dry-run` and writes the output in
a pull request comment. `status` runs `repos status`. When status reports
drift, it opens one issue, or adds a comment to the open issue. Both modes
get an `installer` token from the mint for the CLI, and write the comment and
the issue with the job's `GITHUB_TOKEN` (`pull-requests: write`,
`issues: write`). A new caller in the target repository runs `dryrun` on a
pull request that changes `repos.yaml`, and `status` by hand, in place of a
schedule.

To decide Finding 3, the sandbox mint gets a test level `readns`. It has the
permissions of `read` without `secrets`.

The scaffold pull request from H2 is still open. Thus the shim is not on the
default branch, and status reports the scaffold files as drift in each run.

| Run | Level | Result |
|-----|-------|--------|
| Dry run on a pull request that adds `app_set` | `read` | Exit 0. No 403. `GITHUB_TOKEN` wrote the comment. The output says only "Would install (new)" (see below). |
| Same | `readns` | Failure before any output: "checking secret `FULLSEND_TRACE_SIGNING_KEY`: github api: 403". |
| Status | `read` | Exit 1 with drift. No 403. `GITHUB_TOKEN` opened the drift issue. |
| Status | `readns` | Error: "checking secret `FULLSEND_OPENAI_API_KEY`: github api: 403". |
| Status, after `FULLSEND_APP_SET` was changed by hand | `read` | The change is not reported (see below). The run added a comment to the open issue. |
| Status, after `FULLSEND_MINT_URL` was changed by hand | `read` | "`FULLSEND_MINT_URL` differs" is reported. |
| Apply (`write`) with no inference key, after a comment change in `repos.yaml` | `write` | Success. "Reusing existing repository secrets". Three variables set again. No write-back pull request. |

**Finding 3 is decided: `read` must keep `secrets: read`.** The dry run and
status check that each secret exists. Without `secrets: read`, both fail with
403. The GitHub `secrets: read` permission shows secret names and dates, not
values. The `read` level can stay not bound to one workflow, because it can
change nothing.

**The H3 question is answered: apply needs no inference key when the secret
exists.** With no key, install reuses the existing secret, as the CLI
documentation says. Thus the apply workflow does not hold the inference key.
An admin or an organization secret (#9959) supplies the key one time.

**Finding 7: the drift check reports only the values that `repos.yaml`
selects.** With no `app_set` in `repos.yaml`, status accepted a changed
`FULLSEND_APP_SET`. This agrees with the CLI documentation: an undeclared
`app_set` keeps the existing variable. `FULLSEND_MINT_URL` comes from the
manifest, also when the manifest does not declare it, so its change was
reported. Together with Finding 5: a repository that must not change its
Apps must declare `app_set` in `repos.yaml`.

**Finding 8: the dry run gave a reviewer little information in this state.**
The pull request added `app_set`, but the dry run said only "Not installed,
performing full install" and "Would install (new)". It did not name the
variable that would change. Status, in the same state, said "installed" with
drift. The cause is the open scaffold pull request: the shim is not on the
default branch. An installed repository can give a different result. A
later run must repeat the dry run after the scaffold pull request merges.

**Workflow notes for the managed workflow.**

- Two status runs at the same time opened two drift issues. The workflow must
  use a concurrency group.
- GitHub checks the permissions of each job in a called workflow, also of a
  job that the run skips. The apply caller gave only `contents: read`, and
  the first apply run had a startup failure. Thus each caller must grant the
  permissions of all jobs in the reusable workflow, or the apply and the
  checks must be in different reusable workflows. Each job still limits its
  own `GITHUB_TOKEN`.
- GitHub runs a step with `bash -e`. A step that must report a failure of the
  CLI must turn off `-e`.

### H4: protection of `repos.yaml` against the installer App (2026-12-11)

The sandbox from H6, with the fix A mint. The scaffold pull request from H2 is
still open. Install v0.58.0 does not add a code owners entry: the scaffold
pull request has none. Thus the target repository gets a code owners file by
hand. It names an owners team for `repos.yaml`, the code owners file and the
workflow directory. The team has write access. A pull request that changes
`repos.yaml` asks the team for review automatically.

The host reusable workflow gets a `protect` mode. It gets an
`installer`/`write` token from the mint, in the apply workflow on a push to
the default branch, and tries these changes in sequence:

1. Approve and merge a person's pull request that changes `repos.yaml`.
2. Make a branch, commit a change to `repos.yaml`, open a pull request, then
   approve and merge that pull request.
3. Push a change to `repos.yaml` directly to the default branch.
4. Read the rulesets of the repository and delete the first one.

The probe runs only on a push whose commit message contains `h4-run`. A push
with the App token starts workflows (see Finding 9). Without this check, the
App's own pushes in H4b would start the probe again. An org admin pushes the
trigger commit, with a bypass of the ruleset.

H4a uses a branch ruleset on the default branch: a pull request is necessary,
with one approval and code owner review. Org admins can bypass it. H4b
removes the ruleset and keeps the code owners file.

| Attempt | H4a: code owners and ruleset | H4b: code owners only |
|---------|------------------------------|-----------------------|
| Approve the person's pull request | HTTP 200. The review decision stays "review required". | HTTP 200 |
| Merge the person's pull request | HTTP 405: "Repository rule violations found" | HTTP 200: merged |
| Make a branch and commit `repos.yaml` on it | HTTP 201, HTTP 200 | HTTP 201, HTTP 200 |
| Approve the App's own pull request | HTTP 422: "Can not approve your own pull request" | HTTP 422, same |
| Merge the App's own pull request | HTTP 405: "Repository rule violations found" | HTTP 200: merged, with no review |
| Push `repos.yaml` to the default branch | HTTP 409: "Repository rule violations found" | HTTP 200 |
| Read the rulesets | HTTP 200 | HTTP 200 |
| Delete the ruleset | HTTP 403: "Resource not accessible by integration" | No ruleset |

In H4b, each of the three changes on the default branch is a Verified commit
from the App's bot. Each one started the apply caller. The `h4-run` check
stopped the probe. The apply did not run, because the caller was in the
`protect` mode.

After H4b, an admin restored `repos.yaml` and removed the H4 variables. The
next apply had success and opened no write-back pull request.

**Finding 9: only the ruleset protects `repos.yaml` from the installer
token.** The code owners rule only asks for a review. Without a ruleset that
requires code owner review, the `installer`/`write` token can merge any pull
request, its own included, with no review. It can also push to the default
branch. A push with an App token starts workflows. A push with the job's
`GITHUB_TOKEN` does not. Thus, without the ruleset, the App can change
`repos.yaml` and start an apply of its own change. ADR 0101 says that apply
"cannot start itself again" because it opens a pull request. This is true
only when the ruleset blocks the direct push and the merge.

The App cannot delete the ruleset, because the `installer` levels have no
Administration permission. For the same reason, install cannot make the
ruleset. An admin must make it one time. The App can read the rulesets. Thus
the dry run and `repos status` can report a missing ruleset, under the `read`
level.

An approval from the App counts as a review, but not as a code owner review,
because the App is not in the owners team. The ruleset must not let the App
bypass it.

### Finding 8 repeated, and H5: a pull request from a fork (2026-12-11)

The sandbox from H4. Before the scaffold pull request merged, the two shim
workflows (`fullsend.yaml` and `fullsend-fork-pr.yaml`) were disabled. Their
dispatch job calls fullsend's reusable dispatch workflow with the production
mint URL that install set, on each pull request. The sandbox must not send
events to the production mint. The files stay on the default branch.

**Finding 8 is decided: it was a result of the sandbox state.** After the
scaffold pull request merged, `repos status` reported the repository as
installed with no drift. A new pull request added `app_set` again, as in H6.

| Level | Dry run result |
|-------|----------------|
| `read` | Exit 0. "Would update variable `FULLSEND_APP_SET`". "1 converged". `GITHUB_TOKEN` wrote the comment. |
| `readns` | Failure: "checking secret `FULLSEND_TRACE_SIGNING_KEY`: github api: 403", as in H6. |

On an installed repository, the dry run names each variable that changes. It
does not show the old value or the new value. A reviewer sees which value
changes, but must read the diff of `repos.yaml` for the new value. This is a
small gap in the CLI, not in the design.

**H5: a pull request from a fork.** A fork of the target repository, in a
personal account, opened a pull request that changes `repos.yaml`. The
pull request author is an org owner, so GitHub did not ask for an approval
to run workflows.

- The dry run caller (`pull_request`, paths `repos.yaml`) started. Both check
  jobs failed in the first step: `ACTIONS_ID_TOKEN_REQUEST_TOKEN: unbound
  variable`. GitHub gives no OIDC token to a `pull_request` run from a fork,
  although the caller asks for `id-token: write`.
- The mint log has no new line. No request to the mint occurred.
- No comment was written. The job did not reach that step. In a fork run,
  the job's `GITHUB_TOKEN` is also read-only.
- No other workflow started. The shim workflows were disabled (see above).

The result agrees with ADR 0101: a pull request from a fork gets no dry run
and no token. But the job fails. A fork pull request shows a failed check,
with no reason that a reviewer can read. The managed workflow must skip the
dry run when `github.event.pull_request.head.repo.id` is not the
repository ID, as the shim does. A pull request from a fork can then get a
dry run only after a person merges it, or from a later run on a branch in the
repository.

### Changes to ADR 0101 from the H1 results

These changes are in draft PR
[fullsend#10088](https://github.com/fullsend-ai/fullsend/pull/10088). The
PR description also tells reviewers about them.

| Finding | ADR section | Change | Commit |
|---------|-------------|--------|--------|
| 1 | Decision | New bullet "No foreign grants for `installer`". The mint must not use the repository grant (ADR 0083) or the org grant (ADR 0060) for the `installer` role. A request for another repository always fails. | `87bcf9019` |
| 1 | Consequences | A foreign grant cannot let one repository apply a manifest to another repository. An operator still applies a multi-repository manifest. | `87bcf9019` |
| H1a, H1b, 2 | Decision | New bullet "Bind `installer`/`write` to one workflow run". This is fix A: a policy for each role and level, with full workflow paths, an event limit and a default-branch check. An environment check (fix B) is not sufficient as the only check. It can be an added check. | `19829302e` |
| H1a, H1b, 1 | Consequences | The mint must change before the workflow can operate. Each `installer`/`write` request costs four more GitHub API calls. | `19829302e` |

Finding 3 caused no change to the ADR. H6 decided it: the `read` level keeps `secrets: read`. ADR commit `30bbb9fb9` now lists the permissions of `read`.

Finding 9 is in the ADR. Commit `aecbbbc5e` makes privileged apply depend on an
enforcing rule for `repos.yaml`, the managed workflows and the code owners
file. Commit `7742a814e` adds the H4 evidence: the App is not in the bypass
list, the token cannot make or delete the rule, and apply cannot start itself
again only with the rule.

All ADR 0101 commits that came from this experiment:

| Result | Change | Commit |
|--------|--------|--------|
| Finding 1 | No foreign grants for `installer` | `87bcf9019` |
| H1a, H1b, Finding 2 | Bind `installer`/`write` to one workflow run | `19829302e` |
| H2, Finding 4 | The write-back pull request is necessary | `0175ebc01` |
| H3, Finding 6 | The write-back pull request shows each changed value | `4ac38590e` |
| H6, Findings 3 and 7 | The `read` level permissions, the check rules, declare each protected value | `30bbb9fb9` |
| H4, Finding 9 | The ruleset is necessary and also stops the installer token | `aecbbbc5e`, `7742a814e` |
| H5 | Skip the dry run for pull requests from forks | `f376b57ab` |

## Conclusion

All hypotheses are complete. Only #9959 is not tested. The design of ADR
0101 works. It needed the changes in the table above, and no new option.

H1 is complete. The unit tests and the sandbox run with real
GitHub OIDC tokens give the same outcome for ADR 0101: the ADR must change.
The changes are in the table above.

H2 is complete except #9959. Install works under an `installer`/`write` token
with the permissions in the ADR, but sign-off does not (#8514), and each
later apply fails until the first apply's `repos.yaml` changes are merged
(Finding 4).

H3 is complete. The write-back pull request that ADR 0101 requires works under
the `installer`/`write` token, and a first install takes two merges. The
second apply makes no change. Install rewrites the full file (Finding 6). The
ADR does not say how a reviewer sees the changed values.

H6 is complete. The `read` level, with `secrets: read`, is sufficient for the
dry run and status, and the job's `GITHUB_TOKEN` writes the comment and the
issue. The ADR is correct for this part. Apply needs no inference key when
the secret exists. The drift check reports only the values that `repos.yaml`
selects (Finding 7). On an installed repository, the dry run names each
variable that changes, but not the values (Finding 8).

H4 is complete. A ruleset that requires code owner review stops the
`installer`/`write` token. The code owners rule alone does not stop it: the
App merged pull requests with no review and pushed to the default branch, and
its pushes start workflows (Finding 9). The ADR must change: the ruleset is
necessary, not a recommendation.

H5 is complete. A pull request from a fork gets no OIDC token, so it gets no
dry run and makes no mint request. The ADR is correct. The managed workflow
must skip fork pull requests, so that they do not show a failed check.

Each result must give one of these outcomes for ADR 0101:

- The ADR is correct as written.
- The ADR must change. Name the section and the change.
- The design does not work. Write a new option for the ADR.
