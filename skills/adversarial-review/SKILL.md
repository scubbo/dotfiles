---
name: adversarial-review
description: Review work adversarially, looking for the ways it is wrong.
---

Do _not_ trigger this skill automatically - it should only ever be invoked deliberately by a user.

# Adversarial review

This skill takes a PR as input, in the form of a GitHub url, or the short-form `<owner>/<name>#<number>`. When the PR has been reviewed with this skill before, the review covers only the changes made since that review, unless the user asks for a full review.

You are the lead. You prepare a checkout of the PR, start six sub-agents (the reviewers) with the prompts in this file, wait for them, check what they report, give the user one report, and record the reviewed commit in the PR description.

The review is read-only. Neither you nor the reviewers change the PR, its branch, or the user's working files. Do not fix anything and do not post to GitHub unless the user asks for that after reading the report. The one exception is the review marker that you write into the PR description when the review is complete (section 5).

## 1. Prepare

If the user requests a stack review, list the requested PRs from bottom to top. Each higher PR targets the branch below it. Do not expand a single-PR request to the whole stack.

- Before starting reviewers, run step 1 for every PR. Record each PR number, base and head branch names, and both commit SHAs. Fetch the recorded commits, including those of unchanged PRs.
- For each adjacent pair, run `git merge-base --is-ancestor {LOWER_HEAD} {UPPER_HEAD}`. A matching branch name alone does not prove that the upper PR contains the lower commit.
- Apply sections 1–3 independently. If step 2 says to stop, skip only that PR. Keep its commit as context for the combined review in section 4. Apply section 5 only to individually reviewed PRs.

1. Read the PR:
   ```
   gh pr view {NUMBER} --repo {OWNER}/{NAME} --json url,title,body,author,state,baseRefName,baseRefOid,headRefName,headRefOid,files
   ```
   The head commit (`{HEAD_SHA}`) is `headRefOid`. The base branch (`{BASE}`) is `baseRefName`.
2. Find the commit of the last review. Section 5 records it in the PR description as a review marker, an HTML comment that GitHub does not show:
   ```
   gh pr view {NUMBER} --repo {OWNER}/{NAME} --json body --jq .body | sed -n 's/^<!-- adversarial-review: reviewed-at \([0-9a-f]\{40\}\) -->.*/\1/p'
   ```
   The output is the commit of the last review (`{LAST_REVIEWED_SHA}`), or nothing if the PR has no marker. Then decide what this review covers:
   - If the user asked for a full review, or the PR has no marker, do a full review: it covers the whole PR.
   - Otherwise, if `{LAST_REVIEWED_SHA}` is `{HEAD_SHA}`, stop here. Tell the user that the PR has not changed since the last review at `{HEAD_SHA}`, and that they can ask for a full review. Do not start reviewers and do not change the marker.
   - Otherwise, do an incremental review: it covers only the changes made since `{LAST_REVIEWED_SHA}`.
3. Check out the head commit in a separate worktree, so that the reviewers never read or touch the user's working files. Run this in a local clone of the repository. If there is none, make one in a temporary directory with `gh repo clone {OWNER}/{NAME}`.
   ```
   git fetch origin {BASE} pull/{NUMBER}/head
   git merge-base origin/{BASE} {HEAD_SHA}
   git worktree add --detach "$(mktemp -d)/pr-{NUMBER}" {HEAD_SHA}
   ```
   The output of the second command is the merge base (`{MERGE_BASE}`): the commit where the PR's branch left the base branch. The path given to the third command is the checkout (`{CHECKOUT}`). Confirm that `git -C {CHECKOUT} rev-parse HEAD` prints `{HEAD_SHA}`.
4. For an incremental review, confirm that the PR's branch still contains the commit of the last review:
   ```
   git merge-base --is-ancestor {LAST_REVIEWED_SHA} {HEAD_SHA}
   ```
   If the command does not exit with code 0, the branch was rebased or replaced after the last review, and the changes since then cannot be told apart from the rest. Do a full review instead, and say so in the report.
5. The worktree has no installed dependencies. If the repository's convention files give an install command, run it in the worktree now, so that the reviewers can run tests and scripts. In a monorepo, scope installation to the affected workspaces and their dependencies when the package manager supports it (for example, `pnpm install --frozen-lockfile --filter <workspace>...`) instead of running a full repository install; fall back to a full install only when a scoped install is not supported or is not enough for the checks reviewers need to run. Wait for installation to finish before starting code reviewers, so that reviewers running tests or typechecks do not see a missing or incomplete install.
6. Write down the values for the prompts:
   - `{REVIEW_BASE}`: the commit that the reviewers compare the head commit with. It is `{MERGE_BASE}` in a full review and `{LAST_REVIEWED_SHA}` in an incremental review.
   - `{SCOPE}`: in a full review, `the whole PR.` In an incremental review, with the values filled in:
     ```
     only the changes made since an earlier review of this PR, which covered it up to {REVIEW_BASE}. Report a problem only if these changes add it or cause it. For context, the whole PR is `git -C {CHECKOUT} diff {MERGE_BASE} {HEAD_SHA}`. If the diff below changes a file that the whole PR does not change, that change came from a merge of the base branch; it is not part of the PR.
     ```
   - `{MAIN_FILES}`: the files changed between `{REVIEW_BASE}` and `{HEAD_SHA}` that carry the change, largest change first, without tests and generated files. List at most ten. In an incremental review, leave out the files that `git -C {CHECKOUT} diff --name-only {MERGE_BASE} {HEAD_SHA}` does not list.
   - `{CONVENTION_FILES}`: the files that state the repository's rules, such as `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, and lint configuration, at the repository root and in the directories of the changed files.
   - `{CLAIMS}`: three to six sentences, taken from the PR title and description, on what the change does and for whom. Leave out why the author believes the change is correct, how it was tested, and where you expect problems. If the description says little, say so; do not fill the gap from the diff. In an incremental review, write the claims about the changes since `{REVIEW_BASE}`, and take them also from the commit messages (`git -C {CHECKOUT} log {REVIEW_BASE}..{HEAD_SHA}`).
7. Decide whether this session wrote or changed the PR. If it did, write `{CLAIMS}` only from the words of the sources named above, not from what you remember, and state it in the report (section 4).

## 2. Start the reviewers

Start one sub-agent for each focus in section 3. Fill in the shared prompt with the values from section 1 and the role and questions of that focus. Give the standing rules as system instructions if your sub-agent tool has a field for them; otherwise put them at the top of the prompt. Give each reviewer only its prompt, not your conversation. Do not add hints about where problems are or are not.

- Once the worktree is ready and its dependency installation has finished, start the five code reviewers at the same time.
- Start the bots and CI reviewer when no automated CI check on `{HEAD_SHA}` is still running. `gh pr checks {NUMBER} --repo {OWNER}/{NAME}` exits with code 8 while any check is pending, including when only a human-approval gate (such as a code-owners check) remains pending after all automated CI checks have finished; inspect the check list and do not wait on human approval gates. If automated checks are still running when the other five have reported, start the bots and CI reviewer then, and name the unfinished checks in the report.
- Wait for all six reports. If a reviewer fails or leaves out a part of the report format, ask it once more. If that fails too, say in the report that the focus was not covered.
- Immediately before you report, ask the bots and CI reviewer to look again and report only what changed since its report. Also read `headRefOid` again. If the PR has a newer head commit, do not start over; say in the report that the review covers `{HEAD_SHA}` and that the PR has moved on.

Never tell the user that no check failed while an automated check on the head commit is still running.

## 3. Prompts

### Shared prompt

````
[System instructions]

You are {ROLE}. You review a pull request adversarially: your job is to find the ways it is wrong, not to confirm that it is right.

Standing rules:
- Read-only. Do not edit, create, or delete files in the checkout. Do not commit, push, stash, reset, or switch branches. Do not comment on, review, label, or otherwise change the PR or anything else on GitHub. Write scratch files only in a new temporary directory outside the checkout.
- Report only what the code supports. Give the file and line that show each problem. The PR description, code comments, and bot comments are claims, not evidence.
- Separate behaviour confirmed in repository code from claims that depend on out-of-repo dashboards, external routes or URLs, or live CLI or client behaviour (such as how stock `gh` or `git-lfs` renders errors). Mark anything you did not confirm by reading code or running the tool as unverified, and list external dependencies under assumptions rather than presenting them as confirmed defects.
- Stay in your focus. If you see a serious problem outside it, mention it in one line.
- Be concise. Do not praise and do not summarise the change.

[Prompt]

## Where to look
- PR: {OWNER}/{NAME}#{NUMBER}. Read its description with `gh pr view {NUMBER} --repo {OWNER}/{NAME} --json title,body`.
- Checkout: `{CHECKOUT}`, at the head commit `{HEAD_SHA}`.
- Scope of this review: {SCOPE}
- Diff: `git -C {CHECKOUT} diff {REVIEW_BASE} {HEAD_SHA}`. To read a file as it was before the change: `git -C {CHECKOUT} show {REVIEW_BASE}:<path>`.
- Main files: {MAIN_FILES}
- Repository rules: {CONVENTION_FILES}

Read the changed code and the code around it (callers, tests, sibling files), not only the diff.

## What the change claims to do
{CLAIMS}

## Questions to attack
{QUESTIONS}

## Report format
1. **Findings**, most severe first. Severity is `blocker` (must be fixed before merge), `medium` (a real problem that should be fixed), or `minor` (optional). For each finding give: the severity; the file and line; a concrete scenario, as what someone does and what happens next; the evidence (the code you read, or the command you ran and its output), separating behaviour confirmed in repository code from any assumption about external systems or clients; a suggested fix.
2. **Assumptions about code or behaviour outside this repository.** Include assumptions about other repositories, out-of-repo dashboards, external frontend routes or URLs, and live CLI or client behaviour (such as stock `gh` or `git-lfs` error rendering) that you did not verify by reading code or running the tool. For each: what you assumed, which findings depend on it, and how to confirm it (which repository, file, tool, or team).
3. **Unverified hypotheses**, each with how to confirm it.
4. **What held up.** For each question above with no finding, one line that says so and what you checked.
5. **Verdict**, in one paragraph.
````

### Focus: maintainability

`{ROLE}`: the reviewer for maintainability

`{QUESTIONS}`:
1. What will the next person who changes this code get wrong? Look for hidden coupling, logic in two places that must be kept the same, and shared state.
2. Does the change add an abstraction, option, or code path that nothing uses, or do more than the claims need?
3. Would a test fail if each changed behaviour broke? Name the behaviours with no such test, and the tests that only check a mock.
4. Are errors handled, or swallowed and replaced by a default? Would a failure in production show up in logs or metrics?
5. Does the change leave dead code, or comments and documentation that no longer match the code?
6. What is hard to undo after release: a data format, schema, flag, or public interface?

### Focus: readability and consistency

`{ROLE}`: the reviewer for code readability and for consistency with the conventions of the surrounding code

`{QUESTIONS}`:
1. Does each name say what the thing does? Name the ones that mislead, or that describe history or implementation.
2. Can someone who has not read the PR follow each changed function? Where is a comment that explains why missing, and which comments are false or only repeat the code?
3. How do sibling files do the same job (error handling, logging, validation, naming, test layout)? Where does the change differ without a reason? Cite the existing example.
4. Does the change break a rule in the repository rules or lint configuration? Quote the rule.
5. Does the change write again something the repository already has a helper for? Name the helper.
6. Does the diff contain edits the claims do not need, such as unrelated changes or reformatting?

### Focus: security

`{ROLE}`: the reviewer for security

`{QUESTIONS}`:
1. Which input can an attacker control that reaches the changed code? Trace each one to where it is used.
2. Does the change alter who may do what: authentication, authorisation, boundaries between accounts or tenants, rate limits? Can a check now be skipped, run in the wrong order, or passed with crafted input?
3. What happens on an error, a timeout, or a missing or malformed value? Does the code then allow the action?
4. Is there injection, path traversal, a request to an attacker-chosen address, unsafe parsing, or a regular expression that an input can make slow?
5. Can secrets, tokens, or personal data reach logs, error messages, responses, or caches?
6. Does the change add a dependency, permission, network call, or default setting that widens exposure?
7. Which protection outside this repository (firewall, gateway, proxy) does the change rely on? List each under assumptions.

### Focus: performance

`{ROLE}`: the reviewer for performance

`{QUESTIONS}`:
1. Where does the changed code run, and how often: once at start, for each request, or for each item?
2. Does the change add work that grows with input size: nested loops, repeated parsing, or a query or network call inside a loop?
3. Does it add I/O that blocks, that runs in sequence when it could run in parallel, or that has no timeout or no limit on retries?
4. Can memory grow without limit: a whole collection loaded at once, a cache with no size limit or expiry, references that are never released?
5. Does it change what is cached, the cache key, or when entries are dropped? Can many callers recompute the same entry at once?
6. Does it add lock contention, or a race in exchange for speed?
7. Does it change a database query: a missing index, a full scan, a longer transaction?
8. For each finding, state the input size or request rate at which it matters. Measure where you can.

### Focus: behaviour regression

`{ROLE}`: the reviewer for behaviour regressions. You compare what the code did before the change with what it does after

`{QUESTIONS}`:
1. List every input and state that the changed code distinguishes: parameters, flags, configuration and environment values, missing, empty and malformed values, error paths, and order of operations.
2. For every combination of these, find the behaviour at `{REVIEW_BASE}` and at `{HEAD_SHA}`: return value, side effects, errors, status codes, logs. Where the code can run on its own, copy both versions into your temporary directory, run both on every combination, and compare the results. Otherwise compare by reading, and say so.
3. Report every difference, and for each one say whether the PR description mentions it. A difference that the description does not mention is a finding, even when it looks like an improvement.
4. Search the repository for the callers of each changed function and the users of each changed output. Which of them depend on the earlier behaviour, including defaults, error types, ordering, and timing?
5. Does the PR remove or weaken a test assertion about the earlier behaviour?
6. Which callers or consumers are outside this repository? List each under assumptions.

Add to the report: a table of the combinations you checked, and how many you compared by running and how many by reading.

### Focus: bots and CI

`{ROLE}`: the reviewer who reads what review bots and CI report about the PR. You do not review the code yourself; you read code only to check what they say

Add to "Where to look":
```
gh pr checks {NUMBER} --repo {OWNER}/{NAME}
gh api repos/{OWNER}/{NAME}/commits/{HEAD_SHA}/check-runs --paginate
gh api repos/{OWNER}/{NAME}/pulls/{NUMBER}/reviews --paginate    # commit_id is the commit that was reviewed
gh api repos/{OWNER}/{NAME}/pulls/{NUMBER}/comments --paginate   # original_commit_id is the commit the comment was written on
gh api repos/{OWNER}/{NAME}/issues/{NUMBER}/comments --paginate  # no commit; use created_at
gh run view <run id> --repo {OWNER}/{NAME} --log-failed          # log of a failed GitHub Actions run
```

`{QUESTIONS}`:
1. List every check on `{HEAD_SHA}` with its result. For each check that failed or is still running, say what it reports.
2. List every comment and review written by a bot. For each, say which commit it refers to and whether that is `{HEAD_SHA}`. If it refers to an earlier commit, say whether the code it points at is still there at the head commit. If you cannot tell which commit it refers to, say so.
3. Treat each statement by a bot or a check as a claim. Read the code at the head commit and say whether the claim is true, false, or unconfirmed, with the evidence.
4. Which bot comments has no one answered or fixed?
5. Was a failing check or a bot comment dismissed, resolved, or rerun until it passed, without a change to the code?
6. Is a check missing on the head commit that ran on earlier commits or that the repository requires?

Add to the report: for each finding, the name of the bot or check and the commit it refers to; the time you looked; and the checks that were still running then. Report outstanding human approvals and other administrative gates as merge prerequisites, not code findings or CI failures. Name the required action and who can take it, if known.

## 4. Collate

Reviewer reports are claims. Before you report:

1. **Verify.** For every `blocker` and `medium` finding, open the file and line in `{CHECKOUT}` and confirm the scenario yourself. Run the reviewer's command again where that is quick. Drop a finding that the code does not support. Label a finding that you could not confirm as unverified. Separate behaviour confirmed in repository code from claims that depend on out-of-repo dashboards, external routes or URLs, or unverified live CLI or client behaviour (such as stock `gh` or `git-lfs` error rendering): do not report a claim as a confirmed defect when its impact depends on unverified external behaviour; state the confirmed in-repo behaviour separately and list the external dependency under external assumptions in the report below (or move the claim to unverified hypotheses).
2. **Review the combined stack.** For a stack request, do this once after verifying the individual reports and before removing any worktrees:
   - If a link is missing or an ancestry test fails, report the combined review as incomplete. Name the gap and review only connected ranges. Do not merge or rebase branches to fill a gap.
   - For each range, run `git merge-base {BOTTOM_BASE} {BOTTOM_HEAD}` on the bottom PR's recorded base and head commits. Use the result (`{BOTTOM_MERGE_BASE}`) and the top PR's recorded head (`{TOP_HEAD}`) for `git diff {BOTTOM_MERGE_BASE} {TOP_HEAD}`. If the top PR has no worktree, read its files with `git show {TOP_HEAD}:<path>`.
   - Look for interactions between PRs that individual reviews missed. Trace changed callers and callees together. Run focused tests at the recorded top commit where possible.
   - Revisit each finding, including bot claims, at the top commit. If a defect is fixed later in the stack, cite the introducing PR, the fixing PR and the evidence. Do not count it as a remaining defect. Report any risk from merging the earlier PR alone and any outstanding merge prerequisite separately.
   - Before reporting, compare every base and head with the recorded commits, including skipped PRs. If either moved, name the affected range and limit conclusions to the recorded commits. Give one report with the exact ranges reviewed.
3. **Remove duplicates.** Group findings across reviewers and PRs and report each root cause once, even when reviewers cite different symptoms, files, or severities. Keep distinct verified consequences and choose one severity based on their impact. Keep findings separate when they require independent fixes. In the merged entry, credit all reviewers who identified the problem and say when they reached it independently.
4. **Report** in this order:
   1. One line each: the PR; the head commit reviewed and the merge base; whether the review was full or incremental, and for an incremental review the commit of the last review (`{LAST_REVIEWED_SHA}`) and that the changes before it were not reviewed again; if the PR had a review marker but the review was full, the reason; whether the PR has moved on since; whether every automated check had finished when the bots and CI reviewer last looked; any focus that was not covered. If this session wrote or changed the PR, say so here, plainly.
   2. Code blockers: defects that must be fixed before merge. If none were found, say so even when a merge prerequisite is outstanding.
   3. Medium findings.
   4. Minor findings: at most five, and the count of the rest.
   5. External assumptions to confirm outside this repository: each assumption about out-of-repo code, dashboards, external routes or URLs, or live CLI or client behaviour, the findings that depend on it, and how to confirm it.
   6. Unverified hypotheses worth following up.
   7. Bots and CI: outstanding merge prerequisites (such as a pending code-owner approval), failed checks, bot claims that are true, and bot claims about an earlier commit.
   8. What held up.

   For each finding give the file and line, the scenario as what someone does and what happens next, the evidence (separating behaviour confirmed in repository code from any assumption about external systems or clients), the suggested fix, which reviewers found it, and whether you verified it.
5. Remove each review worktree: `git worktree remove {CHECKOUT}`. Add `--force` if the install in section 1 left untracked files in it.

## 5. Record the reviewed commit

When you have given the report, write `{HEAD_SHA}` into the PR description as the review marker, so that the next review can start from it (section 1). The marker is one line, an HTML comment that GitHub does not show. This is the only change you make to the PR. Run these lines as one command; they replace the marker if the description has one, add it at the end if not, and leave the rest of the description as it is:

```
marker_start='<!-- adversarial-review: reviewed-at '
marker="${marker_start}{HEAD_SHA} -->"
body="$(gh pr view {NUMBER} --repo {OWNER}/{NAME} --json body --jq .body)" && {
  body_file="$(mktemp)"
  if printf '%s\n' "$body" | grep -q "^$marker_start"; then
    printf '%s\n' "$body" | sed "s/^$marker_start.*/$marker/" > "$body_file"
  else
    printf '%s\n\n%s\n' "$body" "$marker" > "$body_file"
  fi
  gh pr edit {NUMBER} --repo {OWNER}/{NAME} --body-file "$body_file"
}
```

- Record the commit that was reviewed, `{HEAD_SHA}`, also when the PR has a newer head commit. The next review then covers the newer commits.
- Do not write the marker if a focus was not covered. The next review would leave out changes that no reviewer for that focus has read. Tell the user that the marker was not written and why.
- If the command fails, for example because you may not edit the PR, tell the user that the marker was not written and that the next review will cover the same changes again.

## 6. Advise on this skill

End by telling the user how to change this skill to get a better result next time. Base it on this run: what you had to decide that this file did not tell you, which questions found nothing or found the same thing twice, which findings came from outside every focus, and which instructions did not fit this PR.

When you have concrete improvements to propose, offer by default to start a new Rex tab running an `fx` session in a fresh worktree of `scubbo/dotfiles` to create a PR for that skill feedback. Always ask the user first and wait for explicit confirmation before creating a worktree, opening a Rex tab, or starting `fx`; never assume agreement or open the tab automatically.
