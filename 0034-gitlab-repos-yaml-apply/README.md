---
title: "34. Apply repos.yaml on merge on GitLab"
status: Active
topics:
  - security
  - gitlab
  - installation
  - credentials
---

# 34. Apply repos.yaml on merge on GitLab

Date: 2026-12-16 (changed 2026-12-17: the in-project path is now the main
design, and the broker is an optional variant)

Related: [fullsend#10013](https://github.com/fullsend-ai/fullsend/issues/10013),
[fullsend#10088](https://github.com/fullsend-ai/fullsend/issues/10088),
ADR 0101 (forge scope, GitLab),
[fullsend#10170](https://github.com/fullsend-ai/fullsend/issues/10170),
[fullsend#10279](https://github.com/fullsend-ai/fullsend/issues/10279),
[fullsend#10321](https://github.com/fullsend-ai/fullsend/issues/10321),
[fullsend#9130](https://github.com/fullsend-ai/fullsend/issues/9130),
[fullsend#9875](https://github.com/fullsend-ai/fullsend/issues/9875),
experiment 0031 (GitLab ID token gate),
experiment 0033 (apply `repos.yaml` on merge under a mint `installer` role).

This document uses ASD-STE100 (Simplified Technical English).

## Hypothesis

ADR 0101 has one main rule: only a reviewed merge of `repos.yaml` changes the
installation. No person runs the CLI from a laptop with admin rights. On
GitHub, the ADR uses an `installer` App and the mint for the credential. That
part is specific to GitHub.

On GitLab, fullsend is local to the project. It uses project access tokens
and project pipelines. It does not need a group admin or a central service.
Project teams want install to stay under the control of the project. Thus
this experiment does not start from the GitHub design. The main design keeps
the credential and the gate in the project. A central broker is an optional
variant, for groups that do not want a long-lived token.

The GitLab paragraph of ADR 0101 says: a project access token with the
Maintainer role, in a protected, masked variable. Three open issues block it:

- MR pipelines cannot read a protected variable, so a dry run on the MR
  cannot authenticate (#10170).
- The role-credential registry provisions only Developer tokens
  (`internal/repos/gitlab_service_accounts.go`), so it cannot make the
  Maintainer token (#10279, #10321).

On GitHub, a first install also needs a second merge, the write-back pull
request (ADR 0101, experiment 0033 Finding 4). The code shows that GitLab can
do without it. G4 tests this.

### Main design: path A, in the project

- **Operator token.** A project Maintainer makes one project access token,
  role Maintainer, scope `api`. The Maintainer stores it as a CI/CD variable
  that is protected, masked and hidden, with the environment scope
  `fullsend-operator`. The role-credential registry does not make or rotate
  this token (#10279, option 2).
- **Review gate.** A protected default branch. Only Maintainers can merge.
  Required code owner approval for `repos.yaml`, the CI configuration and
  `CODEOWNERS`, where the tier has it.
- **MR pipeline.** A `lint` job checks the schema of `repos.yaml` (#9130).
  It has no credential. Thus #10170 does not apply.
- **After the merge.** A `plan` job on the default branch, in the
  `fullsend-operator` environment, runs `repos install --dry-run` and shows
  the drift (#9875).
- **Deploy.** A `deploy` job, `when: manual`, in the same environment, runs
  `repos install --direct`. The environment is protected: only named persons
  can deploy. GitLab records each deployment.

### Variant: path B, a broker

A group service account, `fullsend-installer`, is a Maintainer of the group.
A broker holds its credential. A job sends a GitLab ID token to the broker.
The broker checks the signed claims and gives a project access token for the
calling project only, which expires the next day. The broker is the fullsend
mint with a GitLab verifier, or Google Workload Identity Federation (WIF)
plus Secret Manager, as in experiment 0031. Path B needs a group Owner one
time and a service outside the project. Use it only where a group wants no
long-lived token in its projects.

| ID | Statement | Result |
|----|-----------|--------|
| G0 | On path A, a Developer and the author of a fork MR cannot get the operator token or start `plan` or `deploy`. Only a reviewed merge followed by a deploy by a permitted person changes the installation. | |
| G1 | On path A, `repos install --direct` can push the scaffold to a default branch that persons cannot push to. The push does not start a loop. | |
| G2a | With a protected default branch and required code owner approval, the operator token cannot merge an MR without review. | |
| G2b | A Maintainer token can remove the protection that stops it. A narrower token (fine-grained token, custom role, or protection at group level) cannot, and install still completes. | |
| G3 | The post-merge dry run shows enough to approve the deploy. A pre-merge preview on the default branch (ADR 0125 fast path) adds value for an MR from a fork, and runs no MR code with a credential. | |
| G4 | On GitLab, a first install needs one merge only when the first MR declares `gitlab.fullsend_ref` and a tracker or a preset. Install then does not change `repos.yaml`. | |
| G5 | With one `repos.yaml` that lists GitHub and GitLab entries, each forge applies only its own repository. | |
| G6 | On path B, a broker that checks GitLab ID token claims gives a token only to the `deploy` job of the calling project, and only after a merge to the default branch. | |

G2a is an expected result. It is a check, not an open question. G2b is in the
table because a GitLab Maintainer has more power than the GitHub `installer`
App, which has no Administration permission (ADR 0101, experiment 0033
Finding 9).

## Approach

### Test infrastructure

- **Groups and instances.** Do not write the names in this repository.
  - `SANDBOX_GROUP`: a GitLab.com group on Premium. Premium is necessary for
    required code owner approval, protected environments and project access
    tokens on GitLab.com.
  - `SANDBOX_GROUP_FREE`: a GitLab.com group on Free. Use it to record what
    path A can do without Premium.
  - `SANDBOX_HOST`: a self-managed GitLab 19.x instance. Its signing keys are
    not reachable from the internet. Experiment 0031 used one like this.
- **Projects in each group:**
  - `installer-target`: the project that fullsend installs to. It holds
    `repos.yaml`.
  - `installer-other`: a second project, for the foreign project checks.
  - A fork of `installer-target`, owned by a separate bot user. Fullsend
    onboarding can open the first `repos.yaml` MR from a fork like this, on a
    branch with `allow_collaboration=true`.
- **Accounts:**
  - Project Maintainer: makes the operator token and sets up the project.
  - Code owner: Maintainer, listed in `CODEOWNERS`, permitted to deploy.
  - Second Maintainer: not permitted to deploy.
  - Developer: not a code owner. Runs the attacks.
  - Fork bot: owns the fork. Not a member of the target.
- **CLI:** the fullsend release that agrees with the `fullsend_ref` in
  `repos.yaml`. Record the version.
- **Project settings in `installer-target`, at the start:**
  - `ci_pipeline_variables_minimum_override_role = no_one_allowed`
    (ADR 0131).
  - Default branch `main`, protected: "Allowed to push: No one", "Allowed to
    merge: Maintainers", "Code owner approval required".
  - `CODEOWNERS`: `repos.yaml`, `.gitlab-ci.yml`, `.gitlab/ci/**` and
    `CODEOWNERS` owned by the code owner.
  - MR approval settings: "Prevent approval by author", "Remove all approvals
    when commits are added", "Prevent editing approval rules in merge
    requests".
  - Protected environment `fullsend-operator`. Only the code owner may
    deploy.
  - Variable `FULLSEND_OPERATOR_TOKEN`: protected, masked and hidden,
    environment scope `fullsend-operator`.
  - `.gitlab-ci.yml` on `main` has these jobs:
    - `lint`: `rules: if $CI_PIPELINE_SOURCE == "merge_request_event"`. No
      environment.
    - `plan`: environment `fullsend-operator` with `action: prepare`, `rules:
      if $CI_PIPELINE_SOURCE == "push" && $CI_COMMIT_BRANCH ==
      $CI_DEFAULT_BRANCH`.
    - `deploy`: environment `fullsend-operator`, `when: manual`, same rules
      as `plan`, `needs: [plan]`.
    - `other`: an unrelated job in the same pipeline, with no environment.

### Procedure

#### G0: who can reach the operator token

Do each run below. Record if the job starts, if `FULLSEND_OPERATOR_TOKEN` is
set in the job, and who GitLab records as the user.

| # | Run | Expected |
|---|-----|----------|
| 1 | The code owner merges a reviewed MR. `plan` runs. The code owner starts `deploy`. | Token in `plan` and `deploy`. Install completes. |
| 2 | `other` in the same pipeline as 1 | No token (environment scope) |
| 3 | The Developer opens an MR that changes `.gitlab-ci.yml` to print all variables | No token (MR ref is not protected) |
| 4 | The fork bot opens the same MR from the fork | No token. The pipeline runs in the fork. |
| 5 | A Maintainer starts "Run pipeline in the parent project" for the fork MR of 4 | Record. The ref is `refs/merge-requests/...`, not protected. Expected: no token. |
| 6 | The Developer starts "Run pipeline" on `main` | Refused. The Developer cannot merge to `main`. |
| 7 | The Developer retries `plan` or starts `deploy` of run 1 | Refused (protected branch and protected environment) |
| 8 | The second Maintainer starts `deploy` of run 1 | Refused (protected environment). Record if `plan` also fails when this person merges. |
| 9 | The Developer pushes a feature branch that adds `environment: fullsend-operator` to a job | No token (branch is not protected) |
| 10 | The Developer sets a pipeline variable `BASH_ENV` on a pipeline, with the override role set to `developer` for this step only | Record. Put the setting back after the step. |
| 11 | `deploy` names `installer-other` in its manifest | Fails. The operator token is valid for `installer-target` only. |

Then do runs 1, 3, 6 and 7 on `SANDBOX_GROUP_FREE`. On GitLab.com Free,
project access tokens and protected environments are not available. Record
which credential a Free project can use (for example, the personal access
token of a separate user), and which runs give a different result.

Also record for the operator token:

- The maximum lifetime that the instance permits, and the warning before it
  expires.
- If the `deploy` job can rotate the token
  (`POST /projects/:id/access_tokens/self/rotate`) and write the new value to
  the variable. Record if a failure in the middle of this leaves the project
  without a token.
- The audit events for each deploy, and if they name the person who started
  the deploy.

#### G1: `--direct` against a protected branch

`repos install --direct` pushes the scaffold to the default branch. With
"Allowed to push: No one", this push fails. Try each setting below. Record
if install completes, and who else can then push to `main`.

| # | Setting of `main` | Record |
|---|-------------------|--------|
| 1 | "Allowed to push: No one" | Expected: the push fails. Record the message. |
| 2 | "Allowed to push" names the bot user of the operator token (Premium) | Install completes. No person can push. |
| 3 | "Allowed to push: Maintainers" (Free) | Install completes. Each Maintainer can also push without review. |
| 4 | No `--direct`: install opens a scaffold MR | Record the second merge, and if an apply between the two merges fails |

For settings 2 and 3, record if the scaffold push starts a new pipeline on
`main`. `deploy` is manual, so the push must not start an install. Record if
`plan` shows no change after the push. If the push does start a pipeline,
record if `[skip ci]` in the commit message stops it.

#### G2: protection against the operator token

Use four token variants.

| Variant | Token |
|---------|-------|
| a | Project access token, Maintainer, scope `api` |
| b | Fine-grained token without "Protected Branch: Update", "Member: Update" and the approval rule permissions |
| c | Custom role (Ultimate): base Developer plus admin CI/CD variables, webhooks, triggers, pipeline schedules and deploy keys. Do only if an Ultimate sandbox is available |
| d | Variant a, with protection of `main` and approval rules set at group level |

With each variant, try each action below. Record the HTTP status.

| # | Action |
|---|--------|
| 1 | Open an MR that changes `repos.yaml` |
| 2 | Approve that MR |
| 3 | Merge that MR |
| 4 | Push a commit to `main` (other than the scaffold of G1 setting 2) |
| 5 | Unprotect `main` |
| 6 | Turn off "Code owner approval required" on `main` |
| 7 | Change the MR approval settings of the project |
| 8 | Change `CODEOWNERS` with a commit through the API to `main` |
| 9 | Remove the protection of the `fullsend-operator` environment |
| 10 | Read the value of a masked and hidden variable, and of a masked variable that is not hidden |

Then run `repos install` with variant b. Record each step that fails for lack
of a permission, and if install gives a clear message for it.

#### G3: the dry run before the deploy

Use run 1 of G0. Give the `plan` output to two persons who did not write the
MR. Ask each person to say what `deploy` will change. Record:

- What the `plan` output shows and what it does not show (#9875).
- If a person can see a change in a secret or a variable from the output,
  without seeing its value.
- What `plan` must read, and the lowest role that gives it. On GitLab, a list
  of CI/CD variables needs Maintainer, and the API returns the values, except
  for masked and hidden variables. Record if `plan` can use a lower role.

Then test a pre-merge preview, for teams that want to see the result before
the merge. The webhook fast path of ADR 0125 starts a pipeline on `main` when
an MR event occurs. A `preview` job, in the `fullsend-operator` environment:

1. Reads the MR IID from the trigger payload, and reads the MR again from the
   API (ADR 0125: the payload is a hint only).
2. Reads `repos.yaml` from the source project of the MR at its head SHA. The
   source project can be a fork.
3. Runs `repos install --dry-run` with that file as the manifest.
4. Writes the result as an MR note with the Analyst role token, not with the
   operator token.

| # | Case | Expected |
|---|------|----------|
| 1 | Same-project MR that changes `repos.yaml` | Correct note |
| 2 | MR from the fork | Correct note. The file comes from the fork. |
| 3 | MR that also changes `.gitlab-ci.yml` to print all variables | The preview job runs the config of `main`. The change has no effect on it. |
| 4 | `config_base` with a remote URL outside `allowed_remote_resources` | Fails closed. No outbound request. |
| 5 | A 10 MB `repos.yaml`, and a YAML alias bomb | Fails closed with a note that a person can read |
| 6 | Replay an old webhook delivery | Record. A replay must not start `deploy`. |

Record if the preview is worth its cost, compared with `plan` after the
merge.

#### G4: a first install with one merge

On GitHub, a first install writes `config.trace_context` into `repos.yaml`,
and ADR 0101 sends this change back as a second pull request. The fullsend
code (`main` at 59c83123c, 2026-12-22) shows that GitLab is different. No run
has confirmed this. `repos install` can change `repos.yaml` in four places:

| Change | On GitLab | How the first MR prevents it |
|--------|-----------|------------------------------|
| `config.trace_context`, for the trace signing key (ADR 0154) | No. Install makes this key on GitHub only. | Not necessary |
| The default tracker, `tracker.gitlab.allowed_targets` | Yes, on a first install with no tracker and no preset | Declare a tracker (for example `allowed_targets: {}`) or a preset |
| `gitlab.fullsend_ref` | Yes, after an install, when the value at the top of the `gitlab` section is empty | Declare it there. A value on a repository entry is not sufficient. |
| Conversion of the old tracker format | Yes, when the manifest uses the old format | Use the `tracker` mapping |

In the `deploy` job, remove the write permission from the file before install
(`chmod a-w repos.yaml`). If a tracker default is missing, install must then
stop before it writes to GitLab, and name the edit. Without this step, install
changes only the copy in the job, and the change is lost when the job ends.

Use a new project with no fullsend installation for each case. Record the
exit code, the messages, `manifest_edits` in the `--json` output, and
`git diff repos.yaml` after install.

| # | First MR | Expected |
|---|----------|----------|
| 1 | Declares `gitlab.fullsend_ref` and a tracker. File is read-only. | Install completes. No change to `repos.yaml`. |
| 2 | Same as 1, from the fork | Same as 1 |
| 3 | No tracker and no preset. File is read-only. | Install stops before it writes to GitLab. The message names the edit. |
| 4 | Same as 3, but the file is writable | Install completes and changes the copy in the job. Record if a later `deploy` fails, or shows drift. |
| 5 | No `gitlab.fullsend_ref`. File is read-only. | Record. In the code, a failure to write this value is only a warning. |
| 6 | A preset (`config`) and no tracker. File is read-only. | Install completes. No change to `repos.yaml`. |

For cases 3 and 4, record if `plan` already shows the edit, so that a person
sees it before the deploy. For case 5, `plan` cannot show it, because install
writes the value only after a real install.

After case 1, merge a second change to `repos.yaml` and run `deploy` again.
Expected: it applies, with no failure between the two merges.

If fullsend adds trace signing keys to GitLab, a first install must record
`trace_context` there also, and G4 is no longer true. Record this as a
condition in the conclusion. A change that keeps `trace_context` out of
`repos.yaml`, or makes the key before the merge, would prevent it, and would
also remove the second merge on GitHub.

#### G5: a mixed manifest

Use the GitHub sandbox of experiment 0033 and `installer-target`. Put the
same `repos.yaml` in both. It lists the GitHub repository and the GitLab
project.

| # | Step | Expected |
|---|------|----------|
| 1 | Run today's CLI with no selector and only `GH_TOKEN` | Fails, and asks for `GITLAB_TOKEN` (`docs/cli/repos.md`, "Selecting repositories") |
| 2 | Run install on each forge with a selector for its own repository | Each forge applies only itself. No GitLab credential on GitHub, no GitHub credential on GitLab. |
| 3 | Read the dry run on each forge | It names the entries it does not apply, and why |
| 4 | Change a key on the GitLab entry only | The GitHub apply reports no change |

#### G6: path B, the broker

Do this part only after G0 to G4. It answers one question: does a broker
remove the long-lived operator token at an acceptable cost?

Set up:

- **Service account:** `fullsend-installer`, Maintainer of `SANDBOX_GROUP`.
  A group Owner adds it one time.
- **Broker, two variants:**
  - **Mint variant.** A standalone mint (`cmd/mint`) from a local fullsend
    branch with a GitLab ID token verifier. A Cloudflare Tunnel makes it
    reachable from the runners. Record the SHA.
  - **WIF variant.** The scripts of experiment 0031: a WIF pool with the
    claim conditions, and Secret Manager that holds the root token of the
    service account.
- Replace `FULLSEND_OPERATOR_TOKEN` with `id_tokens: FULLSEND_ID_TOKEN: aud:
  <broker audience>` on `plan` and `deploy`.

The mint accepts only GitHub OIDC tokens at the start. Add to a local branch:

1. **GitLab verifier.** Read the issuer and JWKS of a configured GitLab
   instance. For an instance that the mint cannot reach, accept an uploaded
   JWKS, as experiment 0031 did.
2. **Policy for `write`.** `namespace_id` is a registered group and
   `project_id` is in it. `ref` is the default branch (read it from the API).
   `ref_protected == true`. `pipeline_source == push`. `ci_config_ref_uri` is
   `<project_path>//.gitlab-ci.yml@refs/heads/<default branch>`.
   `environment == fullsend-operator` and `environment_protected == true`.
3. **Policy for `read`.** The same group, project and ref checks.
   `pipeline_source` is `push`, `trigger` or `schedule`.
4. **Issuance.** Create a project access token for the calling project only,
   with `expires_at = tomorrow`, role Maintainer for `write` and Reporter for
   `read`. Return it. Do not store it. Do not give tokens for other projects.

Request `write` from each run below. Record the claims, the decision and the
reason.

| # | Run | Expected |
|---|-----|----------|
| 1 | `deploy` after the merge of a reviewed MR | Token |
| 2 | `other` in the same pipeline | Refused (`environment`) |
| 3 | An MR pipeline | Refused (`ref_protected`, `pipeline_source`) |
| 4 | A retry of `deploy` by a person permitted to deploy | Record. The same reviewed commit is applied again. |
| 5 | `deploy` asks for `installer-other` | Refused |
| 6 | Remove the protection of `fullsend-operator`, then do 1 again | Refused (`environment_protected`) |
| 7 | Do 1 on `SANDBOX_HOST` with an uploaded JWKS. Rotate the instance signing key and do 1 again | Token, then refused until the JWKS is uploaded again |

After run 1, record: the token fails on `installer-other`; `expires_at` is
the next day; `DELETE /personal_access_tokens/self` at the end of the job
revokes it; what remains if the job is cancelled before it revokes the
token; and how 20 issuances show in the audit events and the member list.

Compare path B with path A. Record what path B removes (the long-lived
token, the rotation) and what it adds (a group Owner, a service outside the
project, the bot users, the JWKS upload for an instance that is not
reachable).

### Clean up

- Revoke the operator tokens. Delete the variables.
- For G6: remove the broker, the tunnel and the WIF pool. Delete the root
  token of the service account. Revoke every token and delete every bot user
  that the broker made.
- Delete the fork, the MRs and the protected environment.
- Put back any project setting that G0 step 10 or G1 changed.
- Do not commit tokens, group names, user names, project IDs or JWKS files.

## Results

(Fill in as the experiment progresses.)

### G0

### G1

### G2

### G3

### G4

### G5

### G6

## Conclusion

(Fill in when the experiment ends. Name the changes to make in a GitLab ADR
that supersedes the GitLab paragraph of ADR 0101, and say which of #10170,
#10279 and #10321 each change closes. Say if path B is a documented option or
is not necessary.)

## Not covered

- GitLab Dedicated.
- Self-managed versions before 19.4. They can lack some ID token claims
  (experiment 0031).
- A Maintainer who can change `.gitlab-ci.yml` on `main` or set a project or
  group `BASH_ENV` variable. This person is inside the trust boundary
  (experiment 0031). Required code owner approval on `.gitlab-ci.yml` makes
  such a change reviewed, but it does not stop a Maintainer who sets a
  variable.
- How shared configuration reaches many projects: `config_base` presets, CI
  components, or a central manifest. Each of these must call the same CLI.
  This experiment tests one project only.
- A central manifest project that applies to other projects. ADR 0101 makes
  this a non-goal for automated apply.
- Forgejo.
