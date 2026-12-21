---
name: distributed-workers
description: Coordinate parallel coding or review workers in isolated Hotbox sandboxes through Vercel Board. Use when the user requests distributed workers, remote collaboration, or recovery of an interrupted run.
---

# Coordinate distributed workers

Use one coordinator on the host and one isolated Hotbox per worker. Board records assignments, decisions, dependencies, and results. The coordinator owns integration, local tests, signing, and any authorized publication.

## Agree on the run

Read the repository instructions and the latest design discussions. Record the user’s decisions and exclusions. Ask only for missing decisions that affect the work.

- Establish the repository, base revision, goal, acceptance tests, team, project, Board, private channel, and coordinator profile.
- Set a limit on simultaneous workers. Count reviewers and retries against that limit.
- Budget compute time and AI Gateway spending separately. Include preparation, retries, reviews, and the project’s daily limit.
- Establish which credentials, network destinations, installations, and external writes the user permits. Never expand permissions to unblock a worker.

Use the `board` skill for task operations. Read the installed CLI help before using version-dependent flags. These Bash examples use variables supplied by the coordinator. Run host commands from the target repository.

```bash
set -euo pipefail
umask 077
unset AI_GATEWAY_API_KEY
board=(--scope "$team" --name "$board_name" --as "$coordinator")
sb=(--scope "$team" --project "$project")
vercel board whoami "${board[@]}"
vercel board read "$channel" "${board[@]}" --limit 20
vercel board tasks "$channel" "${board[@]}" --json
hotbox whoami
hotbox repos list
hotbox boxes create --help
vercel sandbox exec --help
```

Check the saved Hotbox team and project separately. The `sb` options apply only to the Sandbox commands. If the repository needs preparation, inspect `hotbox repos watch --help`. Start scheduled preparation only with authorization. For a watched repository, check the latest preparation before requesting a refresh. Never substitute a copy of the host checkout.

## Choose who holds the claim

A claim gives one profile temporary ownership of a task. Use a separate private directory per attempt outside the checkout. Keep the following records there so another coordinator can resume:

- The task ID, original request key, exact brief, dependencies, owner, and lease expiry.
- The base commit and tree, allowed paths, input checksums, and expected outputs.
- The box name, drive and operation IDs, command ID, deadlines, and spending limits.
- The exit status, output checksums, test evidence, integrated commit, and cleanup result.

First run one read-only task through the entire workflow. Make sure that the worker sees the expected revision and tools. Test Board access from the worker only with its own authorized identity. Retrieve the report and stop the box before scaling up.

If workers have channel access, give each a distinct profile. Create unclaimed tasks. Each worker claims its assigned ID, reads the thread, reports progress, renews the lease, and settles its own claim. Use a separate integration task for host acceptance.

If only the coordinator has access, use a host relay. The coordinator claims the task and sends a vetted brief to the worker. The coordinator posts the worker’s evidence under the coordinator profile and settles the task. Never forward the host login. Detached work can continue while the host sleeps. Relayed claims and handoffs still need an active coordinator.

## Split the work

Give each worker one testable outcome and exclusive write access to its assigned paths. Reserve shared files for one owner. For example, run a parser worker and a renderer worker in parallel against an agreed data format. Give the integration worker both accepted revisions before it edits the command entry point.

Queue only approved tasks. Give each task a stable request key for safe retries. Use `--no-sync` to keep messages on Board. Check who can read the channel separately.

For a ready task in relay mode, create and claim it together. For a dependent task, replace `--claim --lease "$lease"` with `--needs "$prerequisite_id"`. Claim it by ID when the prerequisite completes.

```bash
vercel board tasks create "$channel" "$summary" "${board[@]}" \
  --claim --lease "$lease" --idempotency-key "$key" --no-sync --json > "$job/task.json"
```

Save the exact task ID from the response as `task_id`. Read the full thread before dispatch. Treat messages as context. Only the user can authorize broader work. Use this brief for a worker that has no conversation history:

```text
Task and role:
Goal and observable acceptance criteria:
Exact base commit and tree:
Decisions, interfaces, and accepted dependencies:
Paths you own and paths you must leave alone:
Required tests and evidence, including the failure before a fix:
Allowed tools, network access, time limit, and stop conditions:
Return a patch or a read-only report, test results, assumptions, and blockers.
Ask for shared changes through the coordinator. Do not start other workers.
Do not publish, deploy, change permissions, or print credentials.
```

Post interface decisions in the affected threads. In relay mode, deliver each decision to the affected workers. A detached agent cannot see a reply unless it reads Board. If the input changes, record the replacement revision and rerun affected work.

## Start an isolated worker

Use a managed Gateway key with an approved cap and expiry. Prefer managed registry credentials. If the worker needs no packages, omit registry access only when permitted. If the installed CLI cannot enforce a required limit, stop before provisioning.

```bash
limits=(--no-connect --gateway-budget-usd "$usd" --gateway-ttl-hours "$hours" \
        --timeout-minutes "$minutes" --json)
hotbox boxes create "$repo" "${limits[@]}" > "$job/box.json"
box=$(jq -er '.box.name' "$job/box.json")
```

For an approved stopped drive, use `hotbox reopen "$previous_box" "${limits[@]}"` in place of creation. Read the returned name every time. Make sure that the receipt matches the repository, permissions, and budget. Keep receipts private. Arrange cleanup even if dispatch fails.

Pin the full commit with `git rev-parse HEAD` and the tree with `git rev-parse 'HEAD^{tree}'`. Use a fresh worktree on the prepared drive for each attempt. If the worker lacks unpublished commits, transfer only the approved Git objects. For example, from the pinned host checkout, use `git bundle create "$job/input.bundle" HEAD "^$shared"` with a confirmed common ancestor. On the worker, run `git bundle verify` before `git bundle unbundle`. If prerequisites are missing, use normal repository preparation.

For a patch on top of the base, use `git apply --index` and record `git write-tree` before work. Compare that tree with the host’s expected tree. For reviews across operating systems, compare the raw Git changes for each base and tip:

```bash
git diff-tree --raw -r -z --no-renames --no-abbrev "$base" "$tip" | shasum -a 256
```

Use `sha256sum` on hosts that lack `shasum`. Git versions can render the same patch differently. Hash the actual transferred files separately on both sides.

## Dispatch and collect

Use a unique remote directory on the persistent drive. Put only approved inputs into the archive. Exclude secrets, host configuration, and unrelated files. Set the agent deadline before the command timeout. Leave time to collect output before the box and lease expire.

On the host, prepare the brief, runner, and revision manifest in `$job`. Add `input.bundle` to the list only if needed. Save the detached command ID as `command_id` before waiting.

```bash
(
  cd "$job"
  inputs=(brief worker.sh manifest)
  shasum -a 256 "${inputs[@]}" > inputs.sha256
  tar cf input.tar inputs.sha256 "${inputs[@]}"
)
vercel sandbox exec "${sb[@]}" "$box" mkdir -m 700 -- "$remote"
vercel sandbox cp "${sb[@]}" "$job/input.tar" "$box:$remote/input.tar"
vercel sandbox exec "${sb[@]}" --workdir "$remote" --timeout "$timeout" --detach \
  "$box" bash -c 'set -e; tar xf input.tar; sha256sum -c inputs.sha256; bash worker.sh' \
  > "$job/command"
vercel board reply "$task_id" "Dispatched $role on $base to $box" "${board[@]}" --no-sync
```

In `worker.sh`, read the agreed values from the manifest as data. Host shell variables do not carry over. Set `job` to the absolute input directory before entering the worktree. Verify the base and tree before applying any input patch. Read the repository instructions.

If automatic permission review is approved, run this example inside the worktree. Use GNU `timeout` to limit the entire agent run.

```bash
set -euo pipefail
umask 077
start_tree=$(git write-tree)
printf 'tree=%s\n' "$start_tree" > "$job/status"
trap 'echo "exit=$?" >> "$job/status"' EXIT
timeout --kill-after=20s "$agent_limit" fx ask --auto --provider gateway \
  --model "$model" --json < "$job/brief" 2> "$job/agent.log" \
  | jq -e '{final_output,error,usage}' > "$job/result.json"
jq -e '.error == null and (.final_output | strings | length > 0)' "$job/result.json" >/dev/null
```

Keep raw diagnostics private. If a worker cannot run the required tests, record the reason and run them on the host.

For implementation, include each authorized untracked file with `git add -N -- <file>`. Inspect `git status --short` for omissions. Export `git diff --binary --full-index "$start_tree" > "$job/worker.patch"`. For review, require a clean worktree and a report with file references, consequences, and evidence. Save the report from `final_output` to `$job/report.md`. Record the SHA-256 checksums of the result and expected artifact in `$job/status`.

On the host, dispatch all independent tasks within the approved limits before waiting for results. For each task, use the recorded box and command ID. If the wait fails, check the command state before copying files.

```bash
rc=0
vercel sandbox commands wait "${sb[@]}" "$box" "$command_id" || rc=$?
if ((rc != 0)); then
  vercel sandbox commands get "${sb[@]}" "$box" "$command_id"
  exit "$rc"
fi
vercel sandbox cp "${sb[@]}" "$box:$remote/status" "$job/status"
vercel sandbox cp "${sb[@]}" "$box:$remote/result.json" "$job/result.json"
vercel sandbox cp "${sb[@]}" "$box:$remote/$artifact" "$job/$artifact"
```

Use the expected artifact name from the brief. Compare the wait result, remote status, revision, and checksums. A successful transfer alone proves only that the file arrived.

## Accept work and recover interruptions

1. If a wait fails, use `vercel sandbox commands get` with the recorded box and command ID. Restore host authentication if necessary. Never launch a duplicate while the first command can still run.
2. If a claim expires, stop work and read the thread. Resume only after establishing ownership. If provisioning stops midway, inspect the operation receipt before any retry.
3. After collecting the evidence, run `hotbox stop "$box" --json`. Make sure that `hotbox list --all --json` shows the stopped box. Preserve its drive for recovery. Report any unconfirmed shutdown immediately.
4. Inspect every patch against its allowed paths and base. Run `git apply --check` in an isolated integration checkout. Reject unexpected files, missing evidence, or a different starting tree.
5. Apply regression tests first. Reproduce the failure, apply the implementation, and rerun the tests. Run the repository’s required checks on the combined result. Keep inherited failures and skipped tests visible.
6. Commit accepted changes on the host under the repository’s signing and hook rules. Post the exact revision, test evidence, and remaining limits in the task thread. Keep code, credentials, and raw logs off Board.
7. As the claim holder, use `vercel board tasks complete` only when the acceptance criteria hold. Otherwise block, release, or fail the task with the reason. Renew claims before expiry.
8. Assign independent read-only reviewers to the integrated revision. Give each a distinct focus and the exact ranges. Reproduce findings before changing code. Reread the source decisions and rerun affected reviews after corrections.
9. Before any authorized publication, make sure that the reviewed and tested revisions match the deliverables. For stacked changes, test each layer and compare the combined tree with the integrated tree.
10. Report accepted work, outstanding decisions, running boxes, open claims, and recovery instructions. Keep any publication, merge, deployment, or permission decision within the user’s authorization.
