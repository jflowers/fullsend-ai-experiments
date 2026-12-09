---
title: "33. Apply repos.yaml on merge under a mint installer role"
status: Active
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
| H4a | With a code owners rule on `repos.yaml` and a ruleset that requires code owner review, the `installer` App cannot approve or merge a pull request that changes `repos.yaml`. | |
| H4b | Without the ruleset, the code owners rule alone does not stop the `installer` App. | |
| H5 | A pull request from a fork gets no dry run and no mint token. | |
| H6 | The `read` level is sufficient for `repos install --dry-run` and `repos status`. The workflow's own `GITHUB_TOKEN` writes the pull request comment and the drift issue. | |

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

Finding 3 caused no change to the ADR. H6 must decide it.

## Conclusion

In progress. H1 is complete. The unit tests and the sandbox run with real
GitHub OIDC tokens give the same outcome for ADR 0101: the ADR must change.
The changes are in the table above.

H2 is complete except #9959. Install works under an `installer`/`write` token
with the permissions in the ADR, but sign-off does not (#8514), and each
later apply fails until the first apply's `repos.yaml` changes are merged
(Finding 4).

H3 is complete. The write-back pull request that ADR 0101 requires works under
the `installer`/`write` token, and a first install takes two merges. The
second apply makes no change. Install rewrites the full file (Finding 6). The
ADR does not say how a reviewer sees the changed values. H4 to H6 are not
started.

Each result must give one of these outcomes for ADR 0101:

- The ADR is correct as written.
- The ADR must change. Name the section and the change.
- The design does not work. Write a new option for the ADR.
