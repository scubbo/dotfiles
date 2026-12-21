#!/usr/bin/env zsh

set -euo pipefail

repo_root=${0:A:h}
skill_file="$repo_root/skills/adversarial-review/SKILL.md"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

fake_bin="$test_dir/bin"
mkdir -p "$fake_bin"
export TEST_PR_BODY="$test_dir/pr-body"
expected_body="$test_dir/expected-body"

# Stands in for GitHub with one PR, whose description is the content of $TEST_PR_BODY.
cat >"$fake_bin/gh" <<'EOF'
#!/usr/bin/env zsh
set -euo pipefail
case "$1 $2" in
  'pr view')
    [[ -z ${TEST_GH_VIEW_FAILS:-} ]] || exit 1
    # gh prints the description and then a newline.
    cat "$TEST_PR_BODY"
    print
    ;;
  'pr edit')
    while (( $# > 1 )); do
      if [[ $1 == --body-file ]]; then
        cp "$2" "$TEST_PR_BODY"
      fi
      shift
    done
    ;;
  *)
    print -u2 -- "Unexpected gh command: $*"
    exit 2
    ;;
esac
EOF
chmod +x "$fake_bin/gh"

fail() {
  print -u2 -- "$1"
  exit 1
}

# Prints the fenced code block of the skill that contains the text $1, with the
# skill's placeholders filled in and $2 as the reviewed commit.
skill_command() {
  awk -v needle="$1" '
    /^ *```/ {
      if (in_block && index(block, needle)) {
        printf "%s", block
        found = 1
        exit
      }
      in_block = !in_block
      block = ""
      next
    }
    in_block { block = block $0 "\n" }
    END { exit !found }
  ' "$skill_file" |
    sed -e 's/{NUMBER}/7/g' -e 's/{OWNER}/octo/g' -e 's/{NAME}/demo/g' -e "s/{HEAD_SHA}/$2/g"
}

skill_section() {
  awk -v heading="## $1" '
    $0 == heading { in_section = 1; found = 1; next }
    in_section && /^## [0-9]+\. / { exit }
    in_section { print }
    END { exit !found }
  ' "$skill_file"
}

assert_section_contains() {
  local section_text=$1
  local needle=$2
  local message=$3
  grep -Fq -- "$needle" <<<"$section_text" || fail "$message"
}

assert_section_not_contains() {
  local section_text=$1
  local needle=$2
  local message=$3
  if grep -Fq -- "$needle" <<<"$section_text"; then
    fail "$message"
  fi
}

marker_line() {
  print -r -- "<!-- adversarial-review: reviewed-at $1 -->"
}

marker_count() {
  grep -c '^<!-- adversarial-review: reviewed-at ' "$TEST_PR_BODY" || true
}

first_sha=1111111111111111111111111111111111111111
second_sha=2222222222222222222222222222222222222222

find_marker=$(skill_command 'sed -n' "$first_sha") ||
  fail 'Expected the skill to give a command that reads the reviewed commit from the PR description'
record_first=$(skill_command 'gh pr edit' "$first_sha") ||
  fail 'Expected the skill to give a command that writes the reviewed commit into the PR description'
record_second=$(skill_command 'gh pr edit' "$second_sha")

for command_shell in zsh bash; do
  run() {
    PATH="$fake_bin:$PATH" "$command_shell" -c "$1"
  }

  printf '## Why\n\nA change.' >"$TEST_PR_BODY"
  [[ -z "$(run "$find_marker")" ]] ||
    fail "$command_shell: expected no reviewed commit in a description without a marker"

  run "$record_first"
  { printf '## Why\n\nA change.\n\n'; marker_line "$first_sha" } >"$expected_body"
  cmp -s "$TEST_PR_BODY" "$expected_body" ||
    fail "$command_shell: expected the marker to be added after the unchanged description"
  [[ "$(run "$find_marker")" == "$first_sha" ]] ||
    fail "$command_shell: expected to read back the recorded commit"

  run "$record_first"
  cmp -s "$TEST_PR_BODY" "$expected_body" ||
    fail "$command_shell: expected recording the same commit again to leave the description unchanged"

  run "$record_second"
  { printf '## Why\n\nA change.\n\n'; marker_line "$second_sha" } >"$expected_body"
  cmp -s "$TEST_PR_BODY" "$expected_body" ||
    fail "$command_shell: expected a later review to replace the marker, not add a second one"

  # GitHub's web editor stores descriptions with CRLF line endings.
  { printf '## Why\r\n\r\n'; printf '%s\r\n' "$(marker_line "$first_sha")"; printf 'More.\r\n' } >"$TEST_PR_BODY"
  [[ "$(run "$find_marker")" == "$first_sha" ]] ||
    fail "$command_shell: expected to read the commit from a description with CRLF line endings"
  run "$record_second"
  [[ "$(run "$find_marker")" == "$second_sha" && "$(marker_count)" == 1 ]] ||
    fail "$command_shell: expected the marker to be replaced in a description with CRLF line endings"
  grep -q '^More\.' "$TEST_PR_BODY" ||
    fail "$command_shell: expected the text after the marker to be kept"

  : >"$TEST_PR_BODY"
  run "$record_first"
  [[ "$(run "$find_marker")" == "$first_sha" && "$(marker_count)" == 1 ]] ||
    fail "$command_shell: expected the marker to be added to an empty description"

  printf '## Why\n\nA change.' >"$TEST_PR_BODY"
  cp "$TEST_PR_BODY" "$expected_body"
  if TEST_GH_VIEW_FAILS=1 PATH="$fake_bin:$PATH" "$command_shell" -c "$record_first" 2>/dev/null; then
    fail "$command_shell: expected recording to fail when the description cannot be read"
  fi
  cmp -s "$TEST_PR_BODY" "$expected_body" ||
    fail "$command_shell: expected the description to be left alone when it cannot be read"
done

prepare_section=$(skill_section '1. Prepare') ||
  fail 'Expected section 1. Prepare in the skill'
assert_section_contains "$prepare_section" '--filter <workspace>...' \
  'Expected section 1 to tell the lead to scope monorepo dependency installation'
assert_section_contains "$prepare_section" 'fall back to a full install' \
  'Expected section 1 to allow falling back to a full install only when scoped install is not supported or enough'
assert_section_contains "$prepare_section" 'Wait for installation to finish before starting code reviewers' \
  'Expected section 1 to require dependency installation to finish before code reviewers start'

assert_section_contains "$prepare_section" 'baseRefOid' \
  'Expected a stack review to record the base commit before branches can move'
assert_section_contains "$prepare_section" 'skip only that PR' \
  'Expected an unchanged PR not to stop the rest of a stack review'
assert_section_contains "$prepare_section" 'git merge-base --is-ancestor {LOWER_HEAD} {UPPER_HEAD}' \
  'Expected the lead to establish that adjacent PR heads belong to one history'

start_section=$(skill_section '2. Start the reviewers') ||
  fail 'Expected section 2. Start the reviewers in the skill'
assert_section_not_contains "$start_section" 'Start the five code reviewers at the same time, immediately.' \
  'Expected section 2 not to tell the lead to start code reviewers before dependency installation finishes'
assert_section_contains "$start_section" 'dependency installation has finished' \
  'Expected section 2 to wait for dependency installation before starting code reviewers'
assert_section_contains "$start_section" 'code-owners' \
  'Expected section 2 to note that gh pr checks exit code 8 can come from a pending human-approval check'
assert_section_contains "$start_section" 'do not wait on human approval gates' \
  'Expected section 2 to let the bots and CI reviewer start without waiting on human approval gates'

prompts_section=$(skill_section '3. Prompts') ||
  fail 'Expected section 3. Prompts in the skill'
assert_section_contains "$prompts_section" 'behaviour confirmed in repository code' \
  'Expected section 3 to separate behaviour confirmed in repository code from external claims'
assert_section_contains "$prompts_section" 'out-of-repo dashboards' \
  'Expected section 3 to call out out-of-repo dashboards and routes as external assumptions'
assert_section_contains "$prompts_section" 'git-lfs' \
  'Expected section 3 to call out live CLI and client behaviour as external assumptions'

collate_section=$(skill_section '4. Collate') ||
  fail 'Expected section 4. Collate in the skill'
assert_section_contains "$collate_section" 'behaviour confirmed in repository code' \
  'Expected section 4 to separate behaviour confirmed in repository code from external claims'
assert_section_contains "$collate_section" 'out-of-repo dashboards' \
  'Expected section 4 to separate out-of-repo dashboard and route claims during collation'
assert_section_contains "$collate_section" 'live CLI or client behaviour' \
  'Expected section 4 to separate live CLI or client behaviour claims during collation'
assert_section_contains "$collate_section" 'do not report a claim as a confirmed defect' \
  'Expected section 4 not to report unverified external claims as confirmed code defects'

assert_section_contains "$collate_section" 'git diff {BOTTOM_MERGE_BASE} {TOP_HEAD}' \
  'Expected the combined review to include the bottom PR, not just the top PR diff'
assert_section_contains "$collate_section" 'interactions between PRs' \
  'Expected the lead to look for problems that no individual PR reveals'
assert_section_contains "$collate_section" 'fixed later in the stack' \
  'Expected the report to distinguish later fixes from defects that remain at the top'
assert_section_contains "$collate_section" 'incomplete' \
  'Expected the report to disclose gaps when the heads do not form a stack'

advise_section=$(skill_section '6. Advise on this skill') ||
  fail 'Expected section 6. Advise on this skill in the skill'
assert_section_contains "$advise_section" 'Rex tab' \
  'Expected section 6 to offer to open a new Rex tab for skill feedback'
assert_section_contains "$advise_section" '`fx`' \
  'Expected section 6 to offer an fx session for skill feedback'
assert_section_contains "$advise_section" 'fresh worktree of `scubbo/dotfiles`' \
  'Expected section 6 to specify a fresh worktree of scubbo/dotfiles'
assert_section_contains "$advise_section" 'wait for explicit confirmation' \
  'Expected section 6 to require explicit user confirmation first'
assert_section_contains "$advise_section" 'open the tab automatically' \
  'Expected section 6 to forbid opening the Rex tab automatically'

print -- 'Adversarial review tests passed.'
