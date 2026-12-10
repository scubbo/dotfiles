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

print -- 'Adversarial review tests passed.'
