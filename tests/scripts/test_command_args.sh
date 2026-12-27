#!/usr/bin/env bash
# Regression: slash-command template expansion consumes numbered parameters
# before the shell runs (including field references inside awk programs).
set -euo pipefail
ROOT="${CLAUDE_PLUGIN_ROOT:-$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.superhuman/global"
printf '%s\n' '{"repos":[{"repo":"example/shortlisted"}]}' > "$TMP/home/.superhuman/global/repo-shortlist.json"

run_contribute() {
  local args="$1"
  {
    printf 'ARGUMENTS=%s\n' "$(printf '%q' "$args")"
    awk '/^```bash$/{n++; if(n==1){inb=1; next}} /^```$/{inb=0} inb' "$ROOT/commands/contribute.md" \
      | grep -v 'usage_event.sh'
    printf 'echo "PARSED:$REPO|$ISSUE"\n'
  } > "$TMP/block.sh"
  # Simulate the harness consuming numbered substitutions before bash.
  sed -E -i.bak 's/\$\{?[1-9]\}?//g' "$TMP/block.sh"
  HOME="$TMP/home" bash "$TMP/block.sh" 2>&1 || true
}

expect() {
  local out
  out=$(run_contribute "$1")
  case "$out" in
    *"$2"*) ;;
    *) echo "FAIL args='$1': expected '$2', got '$out'"; exit 1 ;;
  esac
}
expect 'example/repo 12345' 'PARSED:example/repo|12345'
expect 'example/repo' 'PARSED:example/repo|auto'
expect '' 'PARSED:example/shortlisted|auto'
expect 'not-a-repo' 'Usage: /contribute'

# Scope the guard to executable lines in bash fences, excluding comments.
for cmd in "$ROOT"/commands/*.md; do
  live=$(awk '/^```bash$/{inb=1; next} /^```$/{inb=0} inb && !/^[[:space:]]*#/' "$cmd")
  if printf '%s\n' "$live" | grep -nE '\$\{?[1-9]\}?'; then
    echo "FAIL: numbered slash-command template parameter in $cmd"
    exit 1
  fi
done
# Render actual fenced blocks from the plugin against local fixtures, not a
# copied version of the formatter. A blank PR uses the intended em dash.
GLOBAL_DIR="$TMP/home/.superhuman/global"
LOG="$GLOBAL_DIR/loop_runs.jsonl"
printf '%s\n' '{"loop_id":"one","iter":2,"repo":"example/repo","outcome":"merged","pr_url":"https://github.com/example/repo/pull/9"}' > "$LOG"
printf '%s\n' '{"fleet_id":"one","repo":"example/repo","outcome":"merged","iterations":3}' > "$GLOBAL_DIR/fleet_runs.jsonl"
printf '%s\n' '{"kind":"shipped_violation","repo":"example/repo","rule_id":"sample"}' > "$GLOBAL_DIR/lesson_regressions.jsonl"

render_section() {
  local file="$1" heading="$2"
  awk -v heading="$heading" '$0 ~ heading {found=1} found && /^```bash$/{inb=1;next} inb && /^```$/{exit} inb' "$ROOT/commands/$file" > "$TMP/render.sh"
  sed -E -i.bak 's/\$\{?[1-9]\}?//g' "$TMP/render.sh"
  if [[ "$heading" == *"Most recent loop"* ]]; then
    printf '\n%s\n' 'printf "%s\n" "$LOOP_TABLE"' >> "$TMP/render.sh"
  elif [[ "$heading" == *"Learning substrate"* ]]; then
    printf '\n%s\n' 'printf "%s\n" "$R_RECENT"' >> "$TMP/render.sh"
  fi
  test -s "$TMP/render.sh"
  HOME="$TMP/home" GLOBAL_DIR="$GLOBAL_DIR" LOG="$LOG" LOOP_ID=one FLEET_ID=one bash -e "$TMP/render.sh"
}
loop=$(render_section contribute-loop.md 'Step 3: Render the loop summary')
fleet=$(render_section contribution-fleet.md 'Step 5: Aggregate')
[[ "$loop" == *"example/repo"* && "$loop" == *"merged"* && "$loop" == *"/pull/9"* ]]
[[ "$fleet" == *"example/repo"* && "$fleet" == *"merged"* && "$fleet" == *"3"* && "$fleet" == *"—"* ]]
dashboard=$(render_section contribution-dashboard.md 'Step 5.5: Most recent loop')
learning=$(render_section contribution-dashboard.md 'Step 5.7: Learning substrate')
[[ "$dashboard" == *"example/repo"* && "$dashboard" == *"merged"* && "$dashboard" == *"/pull/9"* ]]
[[ "$learning" == *"shipped_violation"* && "$learning" == *"example/repo sample"* ]]
echo "OK test_command_args.sh"
