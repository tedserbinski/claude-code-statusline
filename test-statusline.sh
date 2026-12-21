#!/usr/bin/env bash
# Test suite for statusline-command.sh

SCRIPT="statusline-command.sh"
TMPFILE="${TMPDIR:-/tmp}/sl_stderr_$$"
PASS=0
FAIL=0
TOTAL=0

# Isolate the cross-session rate-limit snapshot from the developer's real one, and give each
# scenario a clean slate — the sync tests below manage the file explicitly.
# The snapshot is keyed by logged-in account; CLAUDE_SL_ACCOUNT pins it so the suite never reads
# the developer's ~/.claude.json (and the account-switch tests can move between accounts at will).
CLAUDE_SL_CACHE_DIR=$(mktemp -d)
export CLAUDE_SL_CACHE_DIR
CLAUDE_SL_ACCOUNT="acct-a"
export CLAUDE_SL_ACCOUNT
# The OAuth usage endpoint is never called from the suite: fetching is off by default here, and
# the fetch scenarios point CLAUDE_SL_USAGE_URL at a local fixture with a dummy token.
CLAUDE_SL_USAGE_TTL=0
export CLAUDE_SL_USAGE_TTL
# Pin the "installed" Claude Code version so the update marker never depends on the developer's
# real ~/.local/bin/claude symlink. Scenarios that send "version":"2.1.0" are up to date.
CLAUDE_SL_INSTALLED_VERSION="2.1.0"
export CLAUDE_SL_INSTALLED_VERSION
# Update markers are only shown to CLI sessions; pin that so running the suite from Claude Desktop
# or an IDE extension doesn't change the expectations.
CLAUDE_CODE_ENTRYPOINT="cli"
export CLAUDE_CODE_ENTRYPOINT
# Row 3 shows the computer name; pin it so expectations don't depend on the machine running the suite.
CLAUDE_SL_HOST="test-host"
export CLAUDE_SL_HOST
# Scenarios that unset CLAUDE_SL_HOST test the $HOSTNAME fallback; no macOS LocalHostName there.
CLAUDE_SL_LOCAL_HOSTNAME=""
export CLAUDE_SL_LOCAL_HOSTNAME
# Claude Code exports COLUMNS and the script fits its rows to it; unset it (and any width pin) so
# layout expectations don't depend on the terminal the suite runs in. The width scenarios set
# CLAUDE_SL_WIDTH themselves.
unset COLUMNS CLAUDE_SL_WIDTH
RATE_CACHE="$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-a"
USAGE_CACHE="$CLAUDE_SL_CACHE_DIR/claude-sl-usage-acct-a"
RATE_CACHE_B="$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-b"
# Session messaging names are read from <config>/sessions/<pid>.json; point that at an empty dir
# so the suite never picks up the developer's live sessions.
CLAUDE_SL_SESSIONS_DIR=$(mktemp -d)
export CLAUDE_SL_SESSIONS_DIR
trap 'rm -rf "$CLAUDE_SL_CACHE_DIR" "$CLAUDE_SL_SESSIONS_DIR"' EXIT

run_test() {
  local name="$1" json="$2"
  TOTAL=$((TOTAL + 1))
  local errors=""
  rm -f "$RATE_CACHE" "$RATE_CACHE_B" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*

  # Capture stdout and stderr separately
  local stdout exit_code
  stdout=$(echo "$json" | "$BASH" "$SCRIPT" 2>"$TMPFILE")
  exit_code=$?
  local stderr
  stderr=$(cat "$TMPFILE" 2>/dev/null)

  # Test 1: exit code 0
  if [ "$exit_code" -ne 0 ]; then
    errors="${errors}\n    EXIT CODE: $exit_code (expected 0)"
  fi

  # Test 2: at most 4 rows of output (rows 1–3 + the spacer row), no trailing newline
  local line_count
  line_count=$(printf '%s' "$stdout" | wc -l | tr -d ' ')
  # wc -l counts newlines; $( ) strips a trailing one, so check the raw tail separately.
  # Four rows with no trailing newline = 3.
  if [ "$line_count" -gt 3 ]; then
    errors="${errors}\n    LINE COUNT: $((line_count + 1)) rows (expected ≤ 4)"
  fi
  if [ "$(echo "$json" | "$BASH" "$SCRIPT" 2>/dev/null | tail -c 1 | od -An -c | tr -d ' ')" = '\n' ]; then
    errors="${errors}\n    TRAILING NEWLINE: present"
  fi

  # Test 3: no stderr output (jq errors, etc.)
  if [ -n "$stderr" ]; then
    errors="${errors}\n    STDERR: $(echo "$stderr" | head -1)"
  fi

  # Test 4: output is non-empty
  if [ -z "$stdout" ]; then
    errors="${errors}\n    OUTPUT: empty"
  fi

  # Test 5: ends with reset sequence
  local raw
  raw=$(printf '%s' "$stdout" | cat -v)
  if ! echo "$raw" | grep -qF '[0m'; then
    errors="${errors}\n    TRAILING RESET: missing"
  fi

  if [ -z "$errors" ]; then
    PASS=$((PASS + 1))
    printf "  \033[32m✓\033[0m %s\n" "$name"
  else
    FAIL=$((FAIL + 1))
    printf "  \033[31m✗\033[0m %s%b\n" "$name" "$errors"
  fi
}

echo ""
echo "━━━ Statusline Test Suite ━━━"
echo ""

# --- Scenario 1: Full payload, output_style as string ---
run_test "Full payload (style=string)" '{
  "workspace":{"current_dir":"/Users/tedserbinski/Documents/projects"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":4.2},
  "cost":{"total_lines_added":35,"total_lines_removed":31},
  "rate_limits":{"five_hour":{"used_percentage":2.1}},
  "output_style":"Explanatory",
  "session_name":"statusline",
  "session_id":"abc12345-def6-7890-abcd-ef1234567890",
  "effortLevel":"high"
}'

# --- Scenario 2: Full payload, output_style as object ---
run_test "Full payload (style=object)" '{
  "workspace":{"current_dir":"/Users/tedserbinski/Documents/projects"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":55},
  "cost":{"total_lines_added":100,"total_lines_removed":50},
  "rate_limits":{"five_hour":{"used_percentage":45}},
  "output_style":{"name":"Learning"},
  "session_name":"test-session",
  "session_id":"abc12345"
}'

# --- Scenario 3: Unnamed session ---
run_test "Unnamed session (shows [id])" '{
  "workspace":{"current_dir":"/Users/tedserbinski/Documents/projects"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":10},
  "session_name":"",
  "session_id":"abc12345-def6-7890"
}'

# --- Scenario 4: No session at all ---
run_test "No session info (shows [none])" '{
  "workspace":{"current_dir":"/Users/tedserbinski/Documents/projects"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":10}
}'

# --- Scenario 5: Empty JSON ---
run_test "Empty JSON object" '{}'

# --- Scenario 6: Red thresholds ---
run_test "High usage (red bars, >=80%)" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Sonnet 4.6"},
  "context_window":{"used_percentage":92},
  "rate_limits":{"five_hour":{"used_percentage":85}}
}'

# --- Scenario 7: Yellow thresholds ---
run_test "Medium usage (yellow bars, 50-79%)" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Haiku 4.5"},
  "context_window":{"used_percentage":65},
  "rate_limits":{"five_hour":{"used_percentage":55}}
}'

# --- Scenario 8: Green/zero ---
run_test "Zero usage (green bars)" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":0},
  "rate_limits":{"five_hour":{"used_percentage":0}}
}'

# --- Scenario 9: 100% ---
run_test "100% usage (full bars)" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":100},
  "rate_limits":{"five_hour":{"used_percentage":100}}
}'

# --- Scenario 10: Boundary values ---
run_test "Boundary: exactly 50%" '{
  "context_window":{"used_percentage":50},
  "rate_limits":{"five_hour":{"used_percentage":50}}
}'

run_test "Boundary: exactly 80%" '{
  "context_window":{"used_percentage":80},
  "rate_limits":{"five_hour":{"used_percentage":80}}
}'

# --- Scenario 11: Vim mode ---
run_test "Vim mode active" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Opus 4.6"},
  "vim":{"mode":"NORMAL"},
  "context_window":{"used_percentage":10}
}'

# --- Scenario 12: Default style (hidden) ---
run_test "Default style (hidden)" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Opus 4.6"},
  "output_style":"default",
  "context_window":{"used_percentage":10}
}'

# --- Scenario 13: Null style ---
run_test "Null output_style" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Opus 4.6"},
  "output_style":null,
  "context_window":{"used_percentage":10}
}'

# --- Scenario 14: Effort levels ---
run_test "Effort: low (effortLevel key)" '{
  "model":{"display_name":"Claude Opus 4.6"},
  "effortLevel":"low"
}'

run_test "Effort: medium (effort_level key)" '{
  "model":{"display_name":"Claude Opus 4.6"},
  "effort_level":"medium"
}'

# --- Scenario 15: Path with spaces ---
run_test "Path with spaces" '{
  "workspace":{"current_dir":"/Users/tedserbinski/My Projects/cool app"},
  "model":{"display_name":"Claude Opus 4.6"},
  "context_window":{"used_percentage":10}
}'

# --- Scenario 16: No context/rate data (pending indicators) ---
run_test "No context/rate data (-- indicators)" '{
  "workspace":{"current_dir":"/tmp"},
  "model":{"display_name":"Claude Opus 4.6"}
}'

# --- Scenario 17a: 5-hour reset renders as a CLOCK TIME (never a date) ---
# A 5h-window reset is always <24h away, so it must show the time — even when it crosses midnight.
# Regression: a 1am-tomorrow reset must read "1:10am", not the calendar date "May 27".
RESET_SOON=$(($(date +%s) + 14400))   # 4h out — frequently lands after midnight
run_test "Reset: 5h shows clock time" "{
  \"workspace\":{\"current_dir\":\"/tmp\"},
  \"model\":{\"display_name\":\"Claude Opus 4.7\"},
  \"rate_limits\":{\"five_hour\":{\"used_percentage\":40,\"resets_at\":${RESET_SOON}}}
}"
rm -f "$RATE_CACHE"
out=$(echo "{\"model\":{\"display_name\":\"Claude Opus 4.7\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":40,\"resets_at\":${RESET_SOON}}}}" | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qE '↻[0-9]{1,2}:[0-9]{2}(am|pm)' && ! echo "$out" | grep -qE '↻[A-Z][a-z][a-z] +[0-9]'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m 5h reset renders a clock time (not a date)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m 5h reset should be a clock time — output: %s\n" "$out"
fi

# --- Scenario 17b: No pacing glyphs, even at high usage ---
rm -f "$RATE_CACHE"
out=$(echo "{\"model\":{\"display_name\":\"Claude Opus 4.7\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":95,\"resets_at\":${RESET_SOON}}}}" | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if ! echo "$out" | grep -qE '⚠|⇡|⇣'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m No pacing glyphs (⚠/⇡/⇣) shown\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Unexpected pacing glyph — output: %s\n" "$out"
fi

# --- Scenario 17d: Past reset = window rolled over → usage resets to 0%, no ↻ ---
# Regression: a stale payload used to keep showing the old used% (e.g. a pegged 100%+) after the
# window had already reset; it must render as a fresh window instead.
RESET_PAST=$(($(date +%s) - 100))
rm -f "$RATE_CACHE"
out=$(echo "{\"model\":{\"display_name\":\"Claude Opus 4.7\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":101,\"resets_at\":${RESET_PAST}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 0%' && ! echo "$out" | grep -qF '↻' && ! echo "$out" | grep -qF '101'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Expired window rolls over to 0%% (no stale %%, no ↻)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Expired window should show 0%% with no ↻ — output: %s\n" "$out"
fi

# --- Scenario 17e: Far-future reset (beyond the window) is hidden ---
RESET_FAR=$(($(date +%s) + 100000))   # ~27h, well beyond the 5h window
rm -f "$RATE_CACHE"
out=$(echo "{\"model\":{\"display_name\":\"Claude Opus 4.7\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":40,\"resets_at\":${RESET_FAR}}}}" | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if ! echo "$out" | grep -qF '↻'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Far-future reset (beyond window) hidden\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Far-future reset should hide ↻ — output: %s\n" "$out"
fi

# --- Scenario 17e2: Percentages clamp at 100 (context and rate windows) ---
# The payload can report fractionally over 100 when everything is spent; "101%"/"105%" must
# never render.
rm -f "$RATE_CACHE"
RESET_LIVE=$(($(date +%s) + 7200))
out=$(echo "{\"model\":{\"display_name\":\"Claude Opus 4.7\"},\"context_window\":{\"used_percentage\":100.6},\"rate_limits\":{\"five_hour\":{\"used_percentage\":105,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⛁ 100%' && echo "$out" | grep -qF '⏱ 100%' && ! echo "$out" | grep -qE '10[15]%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Over-100 payload clamps to 100%% (no 101%%)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Percentages should clamp at 100 — output: %s\n" "$out"
fi

# --- Scenario 17e3: New session inherits the shared rate snapshot ---
# A fresh session (or fresh login) has no rate_limits until its first API response; it must show
# the last-known live window from the shared snapshot instead of "⏱ --".
rm -f "$RATE_CACHE"
echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":63,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # session A publishes
out=$(echo '{"model":{"display_name":"x"}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')  # session B, no rate data yet
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 63%' && ! echo "$out" | grep -qF '⏱ --'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m New session inherits shared rate snapshot (63%%, not --)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m New session should inherit cached 63%% — output: %s\n" "$out"
fi

# --- Scenario 17e4: Stale session defers to a fresher shared snapshot ---
# An idle session still reporting an expired window (pegged over 100%) must pick up the live
# window another session published — usage AND reset time re-sync.
rm -f "$RATE_CACHE"
echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":55,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # fresh session publishes
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":101,\"resets_at\":${RESET_PAST}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 55%' && echo "$out" | grep -qF '↻' && ! echo "$out" | grep -qF '101'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Stale session re-syncs to fresher snapshot (55%% + ↻)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Stale session should show fresher 55%% with ↻ — output: %s\n" "$out"
fi

# --- Scenario 17e5: A boosted or reset limit lowers used% in the SAME window — live data wins ---
# Regression: the merge used to assume usage only grows within a window and kept the higher
# percentage. Anthropic can raise a limit mid-window ("your limits are temporarily boosted") or
# reset one, which lowers utilization without moving resets_at — the old rule then pinned a spent
# window at 100% until it expired, while /usage showed 1%. A session whose numbers changed since
# its last tick has a fresh API response, and that response is the truth.
rm -f "$RATE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-1\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":70,\"resets_at\":${RESET_LIVE}},\"seven_day\":{\"used_percentage\":100,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-1\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":30,\"resets_at\":${RESET_LIVE}},\"seven_day\":{\"used_percentage\":1,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 30%' && echo "$out" | grep -qF '⧖ 1%' && ! echo "$out" | grep -qF '100%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Boosted limit: live 30%%/1%% beats the cached 70%%/100%% in the same window\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Live data after a boost should win — output: %s\n" "$out"
fi

# --- Scenario 17e5b: An idle session replaying old numbers does NOT overwrite fresher data ---
# The flip side of 17e5: a session whose numbers are UNCHANGED since its last tick has no new
# response, so its observation keeps its original fetch time and loses to anything newer. The
# record is written directly with a fetch time in the past, because a real replay is separated
# from the fresh publish by more than the one-second clock this suite runs inside.
rm -f "$RATE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
printf 'acct-a\03730\037%s\037\0370\037%s' "$RESET_LIVE" "$(($(date +%s) - 600))" > "$CLAUDE_SL_CACHE_DIR/claude-sl-seen-sess-idle"
echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-2\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":70,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # fresh session publishes
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-idle\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":30,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 70%' && grep -qF '70' "$RATE_CACHE"; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Idle session's replayed 30%% defers to the fresher 70%% (and doesn't publish it)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Idle replay should lose to fresher data — output: %s\n" "$out"
fi

# --- Scenario 17e5c: A snapshot from an older script version (no fetch times) never pins ---
rm -f "$RATE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
printf '100\037%s\037100\037%s' "$RESET_LIVE" "$RESET_LIVE" > "$RATE_CACHE"   # four-field legacy file
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-3\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":5,\"resets_at\":${RESET_LIVE}},\"seven_day\":{\"used_percentage\":2,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 5%' && echo "$out" | grep -qF '⧖ 2%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Legacy four-field snapshot reads as oldest; live 5%%/2%% wins\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Legacy snapshot should never beat live data — output: %s\n" "$out"
fi

# --- Scenario 17e6: Live payload beats a cached snapshot with a mismatched (later) anchor ---
# Two unexpired snapshots with different resets_at can't be the same window; the cached one is
# from another account/plan or a shifted reset schedule. The live API data must win — under the
# old "later resets_at wins" rule, the bad cache entry pinned the display until it expired.
rm -f "$RATE_CACHE"
RESET_WK_LIVE=$(($(date +%s) + 1 * 86400))
RESET_WK_STALE=$(($(date +%s) + 4 * 86400))
printf '34\037%s\03753\037%s' "$RESET_LIVE" "$RESET_WK_STALE" > "$RATE_CACHE"   # poisoned weekly snapshot
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":36,\"resets_at\":${RESET_LIVE}},\"seven_day\":{\"used_percentage\":94,\"resets_at\":${RESET_WK_LIVE}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⧖ 94%' && ! echo "$out" | grep -qF '53'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Live 94%% beats cached 53%% with mismatched later anchor\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Live 94%% should beat mismatched cache — output: %s\n" "$out"
fi

# --- Scenario 17e7: A different account does NOT inherit the previous account's snapshot ---
# Rate limits are per account. After /login to another account, its first (data-less) ticks must
# show "⏱ --", not the account you just left.
rm -f "$RATE_CACHE" "$RATE_CACHE_B"
echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":63,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # account A publishes
out=$(echo '{"model":{"display_name":"x"}}' | CLAUDE_SL_ACCOUNT=acct-b "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ --' && ! echo "$out" | grep -qF '63'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Switched account shows -- instead of the previous account's 63%%\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Switched account leaked previous usage — output: %s\n" "$out"
fi

# --- Scenario 17e8: Switching back restores that account's own last-known window ---
# The whole point of keying by account: account A's snapshot survived the trip through B.
out=$(echo '{"model":{"display_name":"x"}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 63%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Switching back restores account A's own 63%% immediately\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Switching back should restore 63%% — output: %s\n" "$out"
fi

# --- Scenario 17e9: Carried-over rate data from the previous account is ignored ---
# Claude Code keeps rate limits in memory per process, so a session that was already running when
# you switched accounts keeps reporting the OLD account's numbers — same used%, same resets_at —
# until its next API call. That payload must neither render nor be published as the new account's.
rm -f "$RATE_CACHE_B"
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":63,\"resets_at\":${RESET_LIVE}}}}" | CLAUDE_SL_ACCOUNT=acct-b "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ --' && [ ! -f "$RATE_CACHE_B" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Carried-over payload from previous account ignored (and not published)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Carried-over payload should be ignored — output: %s\n" "$out"
fi

# --- Scenario 17e10: Same used%% on a DIFFERENT anchor is real data, not carry-over ---
# The carry-over guard keys on the exact reset second; an equal percentage alone must not suppress
# the new account's genuinely fresh window.
rm -f "$RATE_CACHE_B"
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":63,\"resets_at\":$((RESET_LIVE + 37))}}}" | CLAUDE_SL_ACCOUNT=acct-b "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 63%' && echo "$out" | grep -qF '↻' && [ -f "$RATE_CACHE_B" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Same %% on a different anchor is trusted as the new account's data\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Fresh data for the new account was wrongly suppressed — output: %s\n" "$out"
fi

# --- Scenario 17e11: Carry-over is caught by the session record even after the old account moves on ---
# The exact-match guard (17e9) fails once the old account makes another call: its snapshot moves
# to 65% while the idle session still replays 63%, so nothing matches any more. The per-session
# record still knows those 63% were fetched under account A, so they must still be dropped.
rm -f "$RATE_CACHE" "$RATE_CACHE_B" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-old\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":63,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # sess-old fetches under A
echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-new\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":65,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # A moves on to 65%
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-old\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":63,\"resets_at\":${RESET_LIVE}}}}" | CLAUDE_SL_ACCOUNT=acct-b "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')   # sess-old replays under B
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ --' && [ ! -f "$RATE_CACHE_B" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Replay under a new account is attributed to the old one via the session record\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Session record should attribute the replay to account A — output: %s\n" "$out"
fi

# --- Scenario 17e12: The same session's FIRST new response under the new account is trusted ---
# Once sess-old actually makes a call as account B its numbers change, and from then on they are
# B's: rendered, published to B's snapshot, and the record re-homed so later replays stay B's.
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-old\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":12,\"resets_at\":$((RESET_LIVE + 900))}}}" | CLAUDE_SL_ACCOUNT=acct-b "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
out2=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-old\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":12,\"resets_at\":$((RESET_LIVE + 900))}}}" | CLAUDE_SL_ACCOUNT=acct-b "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')   # replay, now as B
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 12%' && echo "$out2" | grep -qF '⏱ 12%' && grep -qF '12' "$RATE_CACHE_B" \
   && grep -qF 'acct-b' "$CLAUDE_SL_CACHE_DIR/claude-sl-seen-sess-old"; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Session's first new response under account B is trusted and re-homes the record\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m New response under B should be trusted — output: %s / %s\n" "$out" "$out2"
fi

# --- Scenario 17e13: Account A's snapshot was not poisoned by any of the above ---
out=$(echo '{"model":{"display_name":"x"}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 65%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Account A still shows its own 65%% after the switch dance\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Account A's snapshot was disturbed — output: %s\n" "$out"
fi

# --- Scenario 17e14: A boost while every session is idle arrives via the usage endpoint ---
# Header-fed data can't move without an API call. The cached endpoint result is one more
# timestamped observation: fetched more recently than the idle sessions' 100%, it wins.
rm -f "$RATE_CACHE" "$USAGE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
NOW=$(date +%s)
printf '90\037%s\037100\037%s\037%s\037%s' "$RESET_LIVE" "$RESET_LIVE" "$((NOW - 900))" "$((NOW - 900))" > "$RATE_CACHE"   # idle sessions, 15 min old
printf '9\037%s\0371\037%s\037%s' "$RESET_LIVE" "$RESET_LIVE" "$((NOW - 60))" > "$USAGE_CACHE"                            # endpoint, 1 min old
out=$(echo '{"model":{"display_name":"x"}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 9%' && echo "$out" | grep -qF '⧖ 1%' && ! echo "$out" | grep -qF '100%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Newer usage-endpoint result (9%%/1%%) beats idle sessions' 90%%/100%%\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Endpoint result should win while idle — output: %s\n" "$out"
fi

# --- Scenario 17e15: A fresher header response beats an older endpoint result ---
rm -f "$RATE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
printf '50\037%s\03740\037%s\037%s' "$RESET_LIVE" "$RESET_LIVE" "$((NOW - 300))" > "$USAGE_CACHE"   # endpoint, 5 min old
out=$(echo "{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-hdr\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":20,\"resets_at\":${RESET_LIVE}},\"seven_day\":{\"used_percentage\":2,\"resets_at\":${RESET_LIVE}}}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ 20%' && echo "$out" | grep -qF '⧖ 2%'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Fresh header response (20%%/2%%) beats an older endpoint result\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Fresh headers should beat an older endpoint result — output: %s\n" "$out"
fi

# --- Scenario 17e16: The background fetch populates the endpoint cache without blocking ---
# The URL points at a local fixture shaped like the real response (0–100 utilization, ISO
# resets_at with fractional seconds and a +00:00 offset). The tick must return immediately;
# the file appears shortly after, and the next tick renders from it. A fractional reset instant
# is rounded UP to match the header anchor for the same window.
rm -f "$RATE_CACHE" "$USAGE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
FIXTURE="$CLAUDE_SL_CACHE_DIR/usage-fixture.json"
ISO_RESET=$(date -u -r "$RESET_LIVE" '+%Y-%m-%dT%H:%M:%S.774567+00:00')
printf '{"five_hour":{"utilization":14.0,"resets_at":"%s"},"seven_day":{"utilization":3.0,"resets_at":"%s"},"extra_usage":{"utilization":null}}' "$ISO_RESET" "$ISO_RESET" > "$FIXTURE"
start_ms=$(python3 -c 'import time;print(int(time.time()*1000))' 2>/dev/null || echo 0)
out=$(echo '{"model":{"display_name":"x"},"version":"9.9.9","session_id":"sess-fetch"}' | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$FIXTURE" "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
end_ms=$(python3 -c 'import time;print(int(time.time()*1000))' 2>/dev/null || echo 0)
for _ in $(seq 1 40); do [ -f "$USAGE_CACHE" ] && break; sleep 0.1; done
out2=$(echo '{"model":{"display_name":"x"},"version":"9.9.9","session_id":"sess-fetch"}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
IFS=$'\037' read -r _ fx_5rst _ _ _ < "$USAGE_CACHE" 2>/dev/null
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⏱ --' && [ -f "$USAGE_CACHE" ] && echo "$out2" | grep -qF '⏱ 14%' && echo "$out2" | grep -qF '⧖ 3%' \
   && [ "$fx_5rst" = "$((RESET_LIVE + 1))" ] && [ $((end_ms - start_ms)) -lt 1000 ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Background fetch fills the endpoint cache (14%%/3%%, reset rounded up) without blocking\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Background fetch failed — tick: %s / next: %s / reset: %s (want %s) / %sms\n" "$out" "$out2" "$fx_5rst" "$((RESET_LIVE + 1))" "$((end_ms - start_ms))"
fi

# --- Scenario 17e17: A failed fetch backs off instead of hammering the endpoint ---
rm -f "$RATE_CACHE" "$USAGE_CACHE" "$USAGE_CACHE.err" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
echo '{"model":{"display_name":"x"},"version":"9.9.9","session_id":"sess-fail"}' | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$CLAUDE_SL_CACHE_DIR/missing.json" "$BASH" "$SCRIPT" >/dev/null 2>&1
for _ in $(seq 1 40); do [ -f "$USAGE_CACHE.err" ] && break; sleep 0.1; done
err_before=$(cat "$USAGE_CACHE.err" 2>/dev/null)
echo '{"model":{"display_name":"x"},"version":"9.9.9","session_id":"sess-fail"}' | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$FIXTURE" "$BASH" "$SCRIPT" >/dev/null 2>&1   # would succeed, but must not run
sleep 0.5
TOTAL=$((TOTAL + 1))
if [ -n "$err_before" ] && [ "$(cat "$USAGE_CACHE.err" 2>/dev/null)" = "$err_before" ] && [ ! -f "$USAGE_CACHE" ] && [ ! -d "$USAGE_CACHE.lock" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Failed fetch records a backoff marker and is not retried on the next tick\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Backoff after a failed fetch is broken — err: '%s'\n" "$(cat "$USAGE_CACHE.err" 2>/dev/null | tr '\037' '|')"
fi

# --- Scenario 17f: Git cache isolation between repos ---
# Verify that two concurrent sessions in different repos don't share branch cache.
REPO_A=$(mktemp -d)
REPO_B=$(mktemp -d)
(cd "$REPO_A" && git init -q -b branch-alpha 2>/dev/null && git commit --allow-empty -q -m "init" 2>/dev/null)
(cd "$REPO_B" && git init -q -b branch-beta  2>/dev/null && git commit --allow-empty -q -m "init" 2>/dev/null)
out_a=$(echo "{\"workspace\":{\"current_dir\":\"$REPO_A\"},\"model\":{\"display_name\":\"Claude Opus 4.6\"}}" | "$BASH" "$SCRIPT" 2>/dev/null)
out_b=$(echo "{\"workspace\":{\"current_dir\":\"$REPO_B\"},\"model\":{\"display_name\":\"Claude Opus 4.6\"}}" | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if echo "$out_a" | grep -qF 'branch-alpha' && echo "$out_b" | grep -qF 'branch-beta' && ! echo "$out_b" | grep -qF 'branch-alpha'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Git cache isolated per cwd (no cross-repo pollution)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Git cache leak — A:%s  B:%s\n" "$out_a" "$out_b"
fi
rm -rf "$REPO_A" "$REPO_B"

# --- Scenario 17i: Linked worktree label — shown when the folder doesn't already name it ---
WT_BASE=$(mktemp -d)
WT_MAIN="$WT_BASE/repo"
mkdir -p "$WT_MAIN"
(git -C "$WT_MAIN" init -q -b main && git -C "$WT_MAIN" commit --allow-empty -q -m init) 2>/dev/null
git -C "$WT_MAIN" worktree add -q "$WT_BASE/repo-wt" -b wt-branch >/dev/null 2>&1
git -C "$WT_MAIN" worktree add -q "$WT_MAIN/.claude/worktrees/feat-wt" -b feat-branch >/dev/null 2>&1
out_main=$(echo "{\"workspace\":{\"current_dir\":\"$WT_MAIN\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
out_wt=$(echo "{\"workspace\":{\"current_dir\":\"$WT_BASE/repo-wt\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
out_cwt=$(echo "{\"workspace\":{\"current_dir\":\"$WT_MAIN/.claude/worktrees/feat-wt\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
# Icon-agnostic. A sibling worktree's folder already ends in its name, so "repo-wt" appears once
# (no repeated "↳ repo-wt" label) next to its branch. A .claude/worktrees/ checkout collapses to
# the repo root, so it keeps the "↳ feat-wt" label. The main checkout never mentions "repo-wt".
wt_label_count=$(echo "$out_wt" | grep -oF 'repo-wt' | wc -l | tr -d ' ')
if [ "$wt_label_count" -eq 1 ] && echo "$out_wt" | grep -qF 'wt-branch' \
   && echo "$out_cwt" | grep -qF '↳ feat-wt' && echo "$out_cwt" | grep -qF 'feat-branch' \
   && ! echo "$out_main" | grep -qF 'repo-wt'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Worktree label shown only when the folder doesn't already name it\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Worktree label wrong — wt:%s cwt:%s main:%s\n" "$out_wt" "$out_cwt" "$out_main"
fi
git -C "$WT_MAIN" worktree remove --force "$WT_BASE/repo-wt" 2>/dev/null
git -C "$WT_MAIN" worktree remove --force "$WT_MAIN/.claude/worktrees/feat-wt" 2>/dev/null
rm -rf "$WT_BASE"

# --- Scenario 17i2: Worktree label uses the checkout dir name, not git's internal id ---
# git's internal worktree id (.git/worktrees/<id>) is a sanitized/deduped basename and can degrade
# to a bare "0", "-", etc. The label must come from the real checkout directory, never that id.
WT2_BASE=$(mktemp -d)
WT2_MAIN="$WT2_BASE/repo"
mkdir -p "$WT2_MAIN"
(git -C "$WT2_MAIN" init -q -b main && git -C "$WT2_MAIN" commit --allow-empty -q -m init) 2>/dev/null
# Force a degenerate internal id: a checkout whose basename sanitizes to a non-name, so git stores
# it under .git/worktrees/ as something like "-" rather than the directory's real name.
git -C "$WT2_MAIN" worktree add -q "$WT2_BASE/.#" -b odd-branch >/dev/null 2>&1
wt2_id=$(git -C "$WT2_BASE/.#" rev-parse --absolute-git-dir 2>/dev/null | sed 's#.*/##')
out_wt2=$(echo "{\"workspace\":{\"current_dir\":\"$WT2_BASE/.#\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
# The bare internal id (e.g. "-") must NOT appear as the standalone "↳ <id>" label; the branch must.
if echo "$out_wt2" | grep -qF 'odd-branch' && ! echo "$out_wt2" | grep -qF "↳ ${wt2_id} "; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Worktree label uses checkout dir name, not git's internal id\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Worktree label leaked internal id '%s' — wt:%s\n" "$wt2_id" "$out_wt2"
fi
git -C "$WT2_MAIN" worktree remove --force "$WT2_BASE/.#" 2>/dev/null
rm -rf "$WT2_BASE"

# --- Scenario 17i3: Cached render with empty worktree field doesn't leak the line count ---
# The git cache stores "<branch><sep><worktree><sep><added><sep><removed>". On a main checkout the
# worktree field is EMPTY; if the separator were IFS-whitespace, `read` would collapse the empty
# field on the cache-HIT path and slide <added> into the worktree slot (a bogus "↳ 35"). Exercise
# the cache by rendering the SAME cwd twice in quick succession (2nd read comes from cache) with a
# tree that has line changes, and assert no spurious "↳ <number>" label appears.
CACHE_REPO=$(mktemp -d)
(
  cd "$CACHE_REPO" || exit
  git init -q -b main && git config user.email t@t.com && git config user.name t
  printf 'a\nb\nc\n' > f.txt && git add . && git commit -qm init
  printf 'a\nb\nc\nd\ne\n' > f.txt           # +2 uncommitted changes → non-empty +N/-N
) 2>/dev/null
in_json="{\"workspace\":{\"current_dir\":\"$CACHE_REPO\"},\"model\":{\"display_name\":\"x\"}}"
echo "$in_json" | "$BASH" "$SCRIPT" >/dev/null 2>&1   # 1st: populates cache
out_cached=$(echo "$in_json" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')  # 2nd: cache hit
TOTAL=$((TOTAL + 1))
if echo "$out_cached" | grep -qF '+2' && ! echo "$out_cached" | grep -qE '↳ [0-9]'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Cached render with empty worktree field keeps the line count out of the ↳ slot\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Cache roundtrip leaked line count into worktree label — %s\n" "$out_cached"
fi
rm -rf "$CACHE_REPO"

# --- Scenario 17j: +N/-N counts real git lines since the fork (committed + staged + unstaged) ---
# The segment must reflect actual .git state vs the branch's merge-base, NOT session telemetry.
# Build a branch off main with a committed change, a staged + an unstaged edit, plus an untracked
# file and a .gitignored file — both of which must be EXCLUDED. Hand-computed truth = +5/-1.
LR_BASE=$(mktemp -d)
(
  cd "$LR_BASE" || exit
  git init -q -b main && git config user.email t@t.com && git config user.name t
  printf 'a\nb\nc\n' > base.txt && git add . && git commit -qm init
  git checkout -qb feature
  printf 'a\nB-CHANGED\nc\nd\ne\n' > base.txt && git commit -qam c1          # committed +2/-1
  printf 'a\nB-CHANGED\nc\nd\ne\nf\n' > base.txt && git add base.txt          # staged +1
  printf 'a\nB-CHANGED\nc\nd\ne\nf\ng\n' > base.txt                           # unstaged +1
  printf 'n1\nn2\nn3\n' > untracked.txt                                       # untracked — excluded
  printf 'ignored.txt\n' > .gitignore && printf 'x\ny\n' > ignored.txt        # untracked/ignored — excluded
) >/dev/null 2>&1
# base.txt vs fork: added B-CHANGED,d,e,f,g = +5, removed b = -1. untracked.txt, .gitignore and
# ignored.txt are all untracked and therefore NOT counted. Total = +5 / -1.
rm -f "${TMPDIR:-/tmp}/claude-sl-git${LR_BASE//\//_}" 2>/dev/null
out_lr=$(echo "{\"workspace\":{\"current_dir\":\"$LR_BASE\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out_lr" | grep -qF '+5/-1'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m +N/-N counts tracked git lines since fork (untracked excluded)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Lines-since-fork wrong — expected +5/-1 in: %s\n" "$out_lr"
fi
rm -rf "$LR_BASE"

# --- Scenario 17l: merging a newer origin/main into the branch does NOT count upstream lines ---
# Regression: the fork point used to be merge-base(HEAD, local main) — first hit wins. When local
# main is STALE (you never pulled it) and you `git merge origin/main` into your feature branch, that
# merge-base is still the original fork point, so every upstream line merged in shows up as this
# branch's work (+86750/-122827 on a clean tree). The fix takes the NEWEST merge-base across all
# mainline refs — origin/main's merge-base is the merged tip. Build: origin with a big upstream
# commit, a clone whose local main predates it, a feature branch with one +1 commit, then merge
# origin/main. Expected: only the branch's own +1 line, none of the 100 upstream ones.
UP_REMOTE=$(mktemp -d)
UP_CLONE=$(mktemp -d)
(
  cd "$UP_REMOTE" || exit
  git init -q -b main && git config user.email t@t.com && git config user.name t
  printf 'a\n' > base.txt && git add . && git commit -qm init
  cd "$UP_CLONE" || exit
  git clone -q "$UP_REMOTE" . && git config user.email t@t.com && git config user.name t
  git checkout -qb feature
  printf 'a\nmine\n' > base.txt && git commit -qam mine                   # branch's own work: +1
  # Upstream moves on with 100 lines while local main stays at init.
  ( cd "$UP_REMOTE" && seq 1 100 > upstream.txt && git add . && git commit -qm upstream ) >/dev/null 2>&1
  git fetch -q origin && git merge -q --no-edit origin/main                 # clean tree afterwards
) >/dev/null 2>&1
rm -f "${TMPDIR:-/tmp}/claude-sl-git${UP_CLONE//\//_}" 2>/dev/null
out_up=$(echo "{\"workspace\":{\"current_dir\":\"$UP_CLONE\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out_up" | grep -qF '+1/-0'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Merging newer origin/main into the branch keeps upstream lines out of +N/-N\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Upstream merge inflated lines-since-fork — expected +1/-0 in: %s\n" "$out_up"
fi
rm -rf "$UP_REMOTE" "$UP_CLONE"

# --- Scenario 17m: switching branches is reflected on the NEXT tick, not after the 5s TTL ---
# The git cache used to be pure wall-clock (5s), so right after `git checkout other` the line kept
# showing the previous branch's name and count. The cache now also stores $gitdir/HEAD's content
# and compares the index mtime, so a checkout invalidates it immediately. Render on `big` (+50,
# populates the cache), switch to `small` (+1), render again straight away: expect small's +1.
SW_BASE=$(mktemp -d)
(
  cd "$SW_BASE" || exit
  git init -q -b main && git config user.email t@t.com && git config user.name t
  printf 'a\n' > f.txt && git add . && git commit -qm init
  git checkout -qb small && printf 'a\nb\n' > f.txt && git commit -qam small
  git checkout -qb big main && seq 1 50 > big.txt && git add . && git commit -qm big
) >/dev/null 2>&1
rm -f "${TMPDIR:-/tmp}/claude-sl-git${SW_BASE//\//_}" 2>/dev/null
sw_json="{\"workspace\":{\"current_dir\":\"$SW_BASE\"},\"model\":{\"display_name\":\"x\"}}"
out_sw_big=$(echo "$sw_json" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
git -C "$SW_BASE" checkout -q small >/dev/null 2>&1
out_sw_small=$(echo "$sw_json" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out_sw_big" | grep -qF '+50/-0' && echo "$out_sw_small" | grep -qF '+1/-0' && echo "$out_sw_small" | grep -qF 'small'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Branch switch refreshes the cache on the next tick (no 5s lag)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Branch switch lagged — before: %s / after: %s\n" "$out_sw_big" "$out_sw_small"
fi
rm -rf "$SW_BASE"

# --- Scenario 17n: stacked branches count only the child's lines, for every parent convention ---
# A child branched off a feature branch (not main) used to count the parent's lines too, because
# only mainline refs were fork-point candidates. The recorded parent is now a candidate as well,
# whichever tool wrote it. Build main -> parent (+10 lines) -> child (+1 line); expect +1/-0 with
# each of: gh (`branch.<b>.gh-merge-base`), git-town (`git-town-branch.<b>.parent`), Graphite
# (`refs/branch-metadata/<b>` -> JSON blob), and plain git local upstream (remote "." + merge ref).
# Also assert the no-metadata control shows +11 so the test can't pass vacuously.
stack_check() {  # $1 = label, $2 = expected, $3... = setup commands run inside the repo
  local label="$1" want="$2"; shift 2
  local base out
  base=$(mktemp -d)
  (
    cd "$base" || exit
    git init -q -b main && git config user.email t@t.com && git config user.name t
    printf 'a\n' > f.txt && git add . && git commit -qm init
    git checkout -qb parent && seq 1 10 > parent.txt && git add . && git commit -qm parent
    git checkout -qb child && printf 'a\nmine\n' > f.txt && git commit -qam child
    for cmd in "$@"; do eval "$cmd"; done
  ) >/dev/null 2>&1
  rm -f "${TMPDIR:-/tmp}/claude-sl-git${base//\//_}" 2>/dev/null
  out=$(echo "{\"workspace\":{\"current_dir\":\"$base\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
  TOTAL=$((TOTAL + 1))
  if echo "$out" | grep -qF "$want"; then
    PASS=$((PASS + 1))
    printf "  \033[32m✓\033[0m Stacked branch (%s) shows %s\n" "$label" "$want"
  else
    FAIL=$((FAIL + 1))
    printf "  \033[31m✗\033[0m Stacked branch (%s) — expected %s in: %s\n" "$label" "$want" "$out"
  fi
  rm -rf "$base"
}
stack_check "no parent recorded — control"  '+11/-0'
stack_check "gh-merge-base"                  '+1/-0' 'git config branch.child.gh-merge-base parent'
stack_check "git-town parent"                '+1/-0' 'git config git-town-branch.child.parent parent'
stack_check "Graphite branch-metadata"       '+1/-0' \
  'blob=$(printf "{\"parentBranchName\":\"parent\",\"parentBranchRevision\":\"x\"}" | git hash-object -w --stdin) && git update-ref refs/branch-metadata/child "$blob"'
stack_check "local upstream (remote .)"      '+1/-0' 'git branch --set-upstream-to=parent child'
# No tool metadata, but the child was created WITH an explicit start point, so git's own reflog says
# "branch: Created from parent". Recreate child that way (the helper's `checkout -b child` logs
# "Created from HEAD", which is why the control above still shows +11).
stack_check "reflog 'Created from parent'"  '+1/-0' \
  'git checkout -q parent && git branch -qD child && git checkout -qb child parent && printf "a\nmine\n" > f.txt && git commit -qam child'
# Stacked AND main merged in: the child now has two best merge-bases (parent tip, main tip). Picking
# either one alone counts the other side's lines; diffing against their merge counts only +1.
stack_check "parent + merged main (two bases)" '+1/-0' \
  'git config branch.child.gh-merge-base parent' \
  'git checkout -q main && seq 1 20 > main.txt && git add . && git commit -qm main-moves && git checkout -q child && git merge -q --no-edit main'

# --- Scenario 17o: a linked worktree whose branch was created from a feature branch ---
# `git worktree add -b child <path> parent` writes the "Created from parent" reflog entry into the
# COMMON git-dir, not the worktree's private one — the lookup must follow $gitdir/commondir.
WT_MAIN=$(mktemp -d); WT_DIR="$(mktemp -d)/wt"
(
  cd "$WT_MAIN" || exit
  git init -q -b main && git config user.email t@t.com && git config user.name t
  printf 'a\n' > f.txt && git add . && git commit -qm init
  git checkout -qb parent && seq 1 10 > parent.txt && git add . && git commit -qm parent
  git checkout -q main
  git worktree add -q -b child "$WT_DIR" parent
  cd "$WT_DIR" && printf 'a\nmine\n' > f.txt && git commit -qam child
) >/dev/null 2>&1
rm -f "${TMPDIR:-/tmp}/claude-sl-git${WT_DIR//\//_}" 2>/dev/null
out_wt=$(echo "{\"workspace\":{\"current_dir\":\"$WT_DIR\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out_wt" | grep -qF '+1/-0'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Worktree branch created from a feature branch counts only its own lines\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Worktree stacked on a feature branch — expected +1/-0 in: %s\n" "$out_wt"
fi
rm -rf "$WT_MAIN" "${WT_DIR%/wt}"

# --- Scenario 17k: clean tree (no changes since fork) hides the +N/-N segment ---
CL_BASE=$(mktemp -d)
(
  cd "$CL_BASE" || exit
  git init -q -b main && git config user.email t@t.com && git config user.name t
  printf 'a\nb\n' > f.txt && git add . && git commit -qm init
) >/dev/null 2>&1
rm -f "${TMPDIR:-/tmp}/claude-sl-git${CL_BASE//\//_}" 2>/dev/null
out_cl=$(echo "{\"workspace\":{\"current_dir\":\"$CL_BASE\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if ! echo "$out_cl" | grep -qE '\+[0-9]+/-[0-9]+'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Clean tree hides +N/-N segment\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Clean tree should hide +N/-N — got: %s\n" "$out_cl"
fi
rm -rf "$CL_BASE"

# --- Scenario 17c: Bar renders fill + empty glyphs (currently braille ⡇/⡀) ---
out=$(echo '{"model":{"display_name":"Claude Opus 4.7"},"context_window":{"used_percentage":40}}' | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⣿' && echo "$out" | grep -qF '⣀'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Bar renders braille blocks (⣿/⣀)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Bar not using braille blocks — output: %s\n" "$out"
fi

# --- Scenario 17g: % renders to the LEFT of the bar ---
# Layout #2: "glyph %used bar". Verify "40% ⣿" ordering (digits then a filled cell).
out=$(echo '{"model":{"display_name":"Claude Opus 4.7"},"context_window":{"used_percentage":40}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qE '40% ⣿'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Percentage renders left of the bar (40%% ⣿)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Percentage not left of bar — output: %s\n" "$out"
fi

# --- Scenario 17h: Model name shortening (strip "Claude", compact "(1M context)") ---
out=$(echo '{"model":{"display_name":"Claude Opus 4.7 (1M context)"}}' | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF 'Opus 4.7 1M' && ! echo "$out" | grep -qF 'context'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Model name shortened (Opus 4.7 1M)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Model name not shortened — output: %s\n" "$out"
fi

# --- Scenario 19: 7-day weekly window renders (⧖ + dated reset) ---
RESET_7D=$(($(date +%s) + 4 * 86400))   # 4 days out → a different calendar date
run_test "Weekly window renders (⧖ + dated reset)" "{
  \"model\":{\"display_name\":\"Claude Opus 4.7\"},
  \"rate_limits\":{\"five_hour\":{\"used_percentage\":40},\"seven_day\":{\"used_percentage\":38,\"resets_at\":${RESET_7D}}}
}"
rm -f "$RATE_CACHE"
out=$(echo "{\"model\":{\"display_name\":\"Claude Opus 4.7\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":40},\"seven_day\":{\"used_percentage\":38,\"resets_at\":${RESET_7D}}}}" | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if echo "$out" | grep -qF '⧖' && echo "$out" | grep -qE '↻[A-Z][a-z][a-z] +[0-9]'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Weekly renders ⧖ + month/day reset\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Weekly missing ⧖ or dated reset — output: %s\n" "$out"
fi

# --- Scenario 20: Weekly window absent → silently skipped (no ⧖, no --) ---
run_test "Weekly absent (⧖ skipped)" '{
  "model":{"display_name":"Claude Opus 4.7"},
  "rate_limits":{"five_hour":{"used_percentage":40}}
}'
rm -f "$RATE_CACHE"
out=$(echo '{"model":{"display_name":"Claude Opus 4.7"},"rate_limits":{"five_hour":{"used_percentage":40}}}' | "$BASH" "$SCRIPT" 2>/dev/null)
TOTAL=$((TOTAL + 1))
if ! echo "$out" | grep -qF '⧖'; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Weekly absent correctly skipped (no ⧖)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Weekly should be skipped when absent — output: %s\n" "$out"
fi

# --- Scenario 16b: Two-row layout — model + location on top, gauges + reference below ---
TOTAL=$((TOTAL + 1))
out=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Claude Opus 5.5"},"session_id":"abc12345-xxxx","effort":"medium","output_style":"Learning","context_window":{"used_percentage":10},"rate_limits":{"five_hour":{"used_percentage":15}},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
row1=$(printf '%s\n' "$out" | sed -n 1p)
row2=$(printf '%s\n' "$out" | sed -n 2p)
row3=$(printf '%s\n' "$out" | sed -n 3p)
if [ "$row1" = "/tmp" ] \
   && [[ "$row2" == "◆ Opus 5.5 medium ☰Learning · ⛁ 10% "*" · ⏱ 15% "* ]] && [[ "$row2" != *"2.1.0"* ]] \
   && [ "$row3" = "⌂ test-host · #abc12345" ] \
   && [[ "$out" != *"effort:"* ]]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Row 1: dir; row 2: model + effort + style · gauges (version hidden when current); row 3: host · session\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Three-row layout wrong — output: %s\n" "$out"
fi

# --- Scenario 16b2: Pending update shows the version a restart brings, not the running one ---
TOTAL=$((TOTAL + 1))
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.0"}' | CLAUDE_SL_INSTALLED_VERSION="2.1.5" "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
if [[ "$out" == *" · v2.1.5 ↑"$'\n'"⌂ "* ]] && [[ "$out" != *"2.1.0"* ]]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Update pending: shows v2.1.5 ↑, hides the running 2.1.0\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Update marker wrong — output: %s\n" "$out"
fi

# --- Scenario 16c: Messaging name from the session registry replaces the UUID prefix ---
# Claude Code writes <config>/sessions/<pid>.json with the sessionId and the name other sessions
# use to message this one. A named session must show it too (it used to hide the id entirely).
TOTAL=$((TOTAL + 1))
printf '{\n  "pid": 4242,\n  "sessionId": "abc12345-def6",\n  "name": "repo-d4",\n  "nameSource": "derived"\n}\n' > "$CLAUDE_SL_SESSIONS_DIR/4242.json"
out=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"x"},"session_id":"abc12345-def6","session_name":"renamed"}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
other=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"x"},"session_id":"ffff0000-1111"}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
rm -f "$CLAUDE_SL_SESSIONS_DIR/4242.json"
if [[ "${out%$'\n' }" == *" · @repo-d4" ]] && [[ "${other%$'\n' }" == *" · #ffff0000" ]]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Messaging name shown (@repo-d4); unregistered session falls back to #id\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Messaging name lookup — output: %s / %s\n" "$out" "$other"
fi

# --- Scenario 16d: Full directory names are kept (only $HOME collapses to ~) ---
TOTAL=$((TOTAL + 1))
out=$(echo "{\"workspace\":{\"current_dir\":\"$HOME/Projects/Github/my-repo\"},\"model\":{\"display_name\":\"x\"}}" | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
if [[ "$out" == "~/Projects/Github/my-repo"$'\n'"◆ x · "* ]]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Path shown in full: ~/Projects/Github/my-repo\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Path should be shown in full — output: %s\n" "$out"
fi

# --- Scenario 16e: Fast mode joins effort beside the model; the PR is left to Claude Code's footer ---
TOTAL=$((TOTAL + 1))
out=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Claude Opus 5.5"},"effort":{"level":"high"},"fast_mode":true,"pr":{"number":42,"url":"https://x/42","review_state":"APPROVED"}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
plain=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Claude Opus 5.5"},"fast_mode":false}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
if [[ "$out" == "/tmp"$'\n'"◆ Opus 5.5 high fast · ⛁"* ]] && [[ "$out" != *"42"* ]] && [[ "$plain" == "/tmp"$'\n'"◆ Opus 5.5 · ⛁"* ]]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Fast mode beside effort; PR not duplicated (Claude Code links it)\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Fast/PR rendering — output: %s / %s\n" "$out" "$plain"
fi

# --- Scenario 16e2: Spacer row after row 2, and CLAUDE_SL_SPACER=0 removes it ---
TOTAL=$((TOTAL + 1))
sp_on=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"x"}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
sp_off=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"x"}}' | CLAUDE_SL_SPACER=0 "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
if [ "$(printf '%s\n' "$sp_on" | sed -n 4p)" = " " ] && [ "$(printf '%s' "$sp_on" | wc -l | tr -d ' ')" = 3 ] \
   && [ "$(printf '%s' "$sp_off" | wc -l | tr -d ' ')" = 2 ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Spacer row present by default, off with CLAUDE_SL_SPACER=0\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Spacer row wrong — on: %q / off: %q\n" "$sp_on" "$sp_off"
fi

# --- Scenario 16f: An idle tick replaying the same numbers doesn't rewrite the shared snapshot ---
TOTAL=$((TOTAL + 1))
rm -f "$RATE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*
idle_json="{\"model\":{\"display_name\":\"x\"},\"session_id\":\"sess-idle-w\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":20,\"resets_at\":$(( $(date +%s) + 3600 ))}}}"
echo "$idle_json" | "$BASH" "$SCRIPT" >/dev/null 2>&1
touch -t 200001010000 "$RATE_CACHE"
echo "$idle_json" | "$BASH" "$SCRIPT" >/dev/null 2>&1
touch -t 200001010001 "$TMPFILE.ref"
if [ -f "$RATE_CACHE" ] && [ "$TMPFILE.ref" -nt "$RATE_CACHE" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Unchanged rate snapshot is not rewritten on an idle tick\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Idle tick rewrote the shared rate snapshot\n"
fi
rm -f "$TMPFILE.ref"

# --- Scenario 16g: Account cache from an older version (bare account, no check time) is refreshed ---
TOTAL=$((TOTAL + 1))
acct_dir=$(mktemp -d)
acct_rec="$CLAUDE_SL_CACHE_DIR/claude-sl-account-${acct_dir//[^A-Za-z0-9._-]/_}"
printf '{"oauthAccount":{"accountUuid":"acct-new","emailAddress":"new@example.com","organizationUuid":"org-1"}}' > "$acct_dir/.claude.json"
printf 'acct-old' > "$acct_rec"
echo "{\"model\":{\"display_name\":\"x\"},\"rate_limits\":{\"five_hour\":{\"used_percentage\":33,\"resets_at\":$(( $(date +%s) + 3600 ))}}}" \
  | env -u CLAUDE_SL_ACCOUNT CLAUDE_CONFIG_DIR="$acct_dir" "$BASH" "$SCRIPT" >/dev/null 2>&1
acct_line=$(tr '\037' ' ' < "$acct_rec")
if [[ "$acct_line" =~ ^[0-9]+\ acct-new\ new@example\.com\ org-1$ ]] && [ -f "$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-new" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Legacy account cache refreshed into <checked_at><sep><account><sep><email><sep><org>\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Account cache not refreshed — got: %s\n" "$acct_line"
fi
rm -rf "$acct_dir" "$acct_rec" "$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-new" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*

# --- Scenario 16h: Daily prune drops our files untouched for 7+ days, keeps fresh ones ---
TOTAL=$((TOTAL + 1))
prune_dir=$(mktemp -d)
touch -t 202001010000 "$prune_dir/claude-sl-seen-dead" "$prune_dir/.claude-sl-rate.999" "$prune_dir/unrelated-file"
touch "$prune_dir/claude-sl-seen-live"
echo '{"model":{"display_name":"x"}}' | CLAUDE_SL_CACHE_DIR="$prune_dir" "$BASH" "$SCRIPT" >/dev/null 2>&1
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e "$prune_dir/claude-sl-seen-dead" ] || break; sleep 0.1; done
if ! [ -e "$prune_dir/claude-sl-seen-dead" ] && ! [ -e "$prune_dir/.claude-sl-rate.999" ] \
   && [ -e "$prune_dir/claude-sl-seen-live" ] && [ -e "$prune_dir/unrelated-file" ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Daily prune removes stale claude-sl files only\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Prune wrong — left: %s\n" "$(ls -1a "$prune_dir" | tr '\n' ' ')"
fi
rm -rf "$prune_dir"

# --- Scenario 16i: Backslashes in content are printed literally, never as escapes ---
# A folder named "bs\cut" used to cut the whole statusline off at the \c (printf %b on content).
TOTAL=$((TOTAL + 1))
out=$(printf '%s' '{"workspace":{"current_dir":"/tmp/bs\\cut/x\\n"},"model":{"display_name":"Claude Opus 5.5"},"output_style":"a\\tb","context_window":{"used_percentage":10}}' | "$BASH" "$SCRIPT" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
if [[ "$out" == '/tmp/bs\cut/x\n'$'\n''◆ Opus 5.5 ☰a\tb · ⛁ 10% '* ]]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Backslashes in paths and names render literally\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Backslash content mangled — output: %q\n" "$out"
fi


# --- Portability scenarios: other locales, other installs, odd payloads, odd temp dirs ---
check() {  # $1 = label, $2 = "ok" when the condition held, $3 = detail shown on failure
  TOTAL=$((TOTAL + 1))
  if [ "$2" = "ok" ]; then
    PASS=$((PASS + 1)); printf "  \033[32m✓\033[0m %s\n" "$1"
  else
    FAIL=$((FAIL + 1)); printf "  \033[31m✗\033[0m %s — %s\n" "$1" "$3"
  fi
}
port_now=$(date +%s)
port_json="{\"model\":{\"display_name\":\"x\"},\"context_window\":{\"used_percentage\":42.6},\"rate_limits\":{\"five_hour\":{\"used_percentage\":7.5,\"resets_at\":$((port_now + 3600))}}}"
fresh_rate() { rm -f "$RATE_CACHE" "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*; }

# P1: a comma-decimal locale must not truncate "42.6" (printf %.0f rejects it there) or leak an error
comma_locale=$(locale -a 2>/dev/null | grep -E -m1 '^(de_DE|fr_FR|es_ES|it_IT)\.(UTF-8|utf8)$')
if [ -n "$comma_locale" ]; then
  fresh_rate
  out=$(echo "$port_json" | LC_ALL="$comma_locale" "$BASH" "$SCRIPT" 2>"$TMPFILE")
  if [[ "$out" == *"⛁ 43%"* ]] && [[ "$out" == *"⏱ 8%"* ]] && [ ! -s "$TMPFILE" ]; then r=ok; else r=no; fi
  check "Comma-decimal locale ($comma_locale) rounds 42.6 → 43%, no stderr" "$r" "$(cat "$TMPFILE") / $out"
  # P2: that locale has no am/pm, so the reset must be a 24-hour time, not a bare 12-hour one
  expect24=$(LC_ALL="$comma_locale" date -r "$((port_now + 3600))" '+%H:%M' 2>/dev/null \
    || LC_ALL="$comma_locale" date -d "@$((port_now + 3600))" '+%H:%M')
  ampm=$(LC_ALL="$comma_locale" date '+%p')
  if [ -n "$ampm" ] || [[ "$out" == *"↻${expect24}"* ]]; then r=ok; else r=no; fi
  check "Locale without am/pm shows a 24-hour reset time" "$r" "wanted ↻$expect24 in: $out"
fi

strip() { sed 's/\x1b\[[0-9;]*m//g'; }
# P3: rounding is exact at the edges, and 100% is only ever shown for a limit that is really spent:
# 99.5–99.99 must not round up to a "100%" (and a full bar) while there is still room left.
fresh_rate
out=$(echo '{"context_window":{"used_percentage":99.5},"rate_limits":{"five_hour":{"used_percentage":0.4},"seven_day":{"used_percentage":99.97}}}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
if [[ "$out" == *"⛁ 99% ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣀"* ]] && [[ "$out" == *"⏱ 0%"* ]] && [[ "$out" == *"⧖ 99% ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣀"* ]]; then r=ok; else r=no; fi
check "Rounding: 99.5/99.97 → 99% with one empty cell, 0.4 → 0%" "$r" "$out"
fresh_rate
out=$(echo '{"context_window":{"used_percentage":96},"rate_limits":{"seven_day":{"used_percentage":100.4}}}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
if [[ "$out" == *"⛁ 96% ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣀"* ]] && [[ "$out" == *"⧖ 100% ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿"* ]]; then r=ok; else r=no; fi
check "Bar is full only at 100%: 96% keeps a cell empty, 100.4 → 100% full" "$r" "$out"

# P4: fields of the wrong type are skipped one by one — the rest still renders, nothing on stderr
fresh_rate
out=$(echo '{"model":"Opus","workspace":"nope","cwd":"/tmp","rate_limits":"n/a","effort":["x"],"output_style":7,"context_window":{"used_percentage":"12"},"session_id":"shape-1"}' | "$BASH" "$SCRIPT" 2>"$TMPFILE")
if [[ "$out" == *"/tmp"* ]] && [[ "$out" == *"⛁ --"* ]] && [[ "$out" == *"#shape-1"* ]] && [ ! -s "$TMPFILE" ]; then r=ok; else r=no; fi
check "Wrong-shaped fields are skipped individually, no stderr" "$r" "$(cat "$TMPFILE") / $out"

# P5: input that isn't JSON at all still yields a quiet two-row statusline
fresh_rate
out=$(echo 'not json' | "$BASH" "$SCRIPT" 2>"$TMPFILE")
if [[ "$out" == *"⛁ --"* ]] && [ ! -s "$TMPFILE" ]; then r=ok; else r=no; fi
check "Non-JSON input renders placeholders, no stderr" "$r" "$(cat "$TMPFILE") / $out"

# P6: no jq → say so instead of rendering empty gauges
out=$(echo "$port_json" | CLAUDE_SL_JQ=/nonexistent/jq "$BASH" "$SCRIPT" 2>"$TMPFILE")
if [[ "$out" == *"jq not found"* ]] && [ ! -s "$TMPFILE" ]; then r=ok; else r=no; fi
check "Missing jq is reported on the statusline" "$r" "$out"

# P7: a version-manager shim earlier in PATH is passed over for the real jq
shim_root=$(mktemp -d); mkdir -p "$shim_root/shims"
printf '#!/bin/sh\ntouch "%s/shim-ran"\nexec "%s" "$@"\n' "$shim_root" "$(command -v jq)" > "$shim_root/shims/jq"
chmod +x "$shim_root/shims/jq"
fresh_rate
out=$(echo "$port_json" | PATH="$shim_root/shims:$PATH" "$BASH" "$SCRIPT" 2>/dev/null)
real_jq=""
for d in /usr/bin /opt/homebrew/bin /usr/local/bin; do [ -x "$d/jq" ] && real_jq="$d/jq"; done
if [[ "$out" == *"⛁ 43%"* ]] && { [ -z "$real_jq" ] || [ ! -e "$shim_root/shim-ran" ]; }; then r=ok; else r=no; fi
check "jq shim in PATH is skipped when a real jq exists" "$r" "$out"
# ...and with a PATH that has no jq at all, the usual install locations are still found
if [ -n "$real_jq" ]; then
  fresh_rate
  out=$(echo "$port_json" | PATH="/nonexistent" "$BASH" "$SCRIPT" 2>/dev/null)
  if [[ "$out" == *"⛁ 43%"* ]]; then r=ok; else r=no; fi
  check "jq is found outside a minimal PATH" "$r" "$out"
fi
rm -rf "$shim_root"

# P8: npm/Homebrew installs — the claude symlink's target isn't a version, so no update marker
fake_bin=$(mktemp -d)
mkdir -p "$fake_bin/bin" "$fake_bin/lib/claude-code" "$fake_bin/versions"
printf '#!/bin/sh\n' > "$fake_bin/lib/claude-code/cli.js"; printf '#!/bin/sh\n' > "$fake_bin/versions/2.1.9"
chmod +x "$fake_bin/lib/claude-code/cli.js" "$fake_bin/versions/2.1.9"
ln -s "../lib/claude-code/cli.js" "$fake_bin/bin/claude"
fresh_rate
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.0"}' | env -u CLAUDE_SL_INSTALLED_VERSION PATH="$fake_bin/bin:$PATH" "$BASH" "$SCRIPT" 2>/dev/null)
if [[ "$out" != *"↑"* ]]; then r=ok; else r=no; fi
check "Non-versioned claude symlink (npm/Homebrew) shows no update marker" "$r" "$out"
rm -f "$fake_bin/bin/claude"; ln -s "$fake_bin/versions/2.1.9" "$fake_bin/bin/claude"
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.0"}' | env -u CLAUDE_SL_INSTALLED_VERSION PATH="$fake_bin/bin:$PATH" "$BASH" "$SCRIPT" 2>/dev/null)
if [[ "$out" == *"v2.1.9 ↑"* ]]; then r=ok; else r=no; fi
check "Versioned claude symlink still shows the pending update" "$r" "$out"
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.10"}' | env -u CLAUDE_SL_INSTALLED_VERSION PATH="$fake_bin/bin:$PATH" "$BASH" "$SCRIPT" 2>/dev/null)
if [[ "$out" != *"↑"* ]]; then r=ok; else r=no; fi
check "Running ahead of the installed version (2.1.10 vs 2.1.9) shows no update marker" "$r" "$out"
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.0"}' | env -u CLAUDE_SL_INSTALLED_VERSION CLAUDE_CODE_ENTRYPOINT=claude-desktop PATH="$fake_bin/bin:$PATH" "$BASH" "$SCRIPT" 2>/dev/null)
if [[ "$out" != *"↑"* ]]; then r=ok; else r=no; fi
check "Claude Desktop's bundled Claude Code is not offered the CLI's version" "$r" "$out"
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.0"}' | env -u CLAUDE_SL_INSTALLED_VERSION -u CLAUDE_CODE_ENTRYPOINT PATH="$fake_bin/bin:$PATH" "$BASH" "$SCRIPT" 2>/dev/null)
if [[ "$out" == *"v2.1.9 ↑"* ]]; then r=ok; else r=no; fi
check "No entrypoint (older Claude Code) still counts as the CLI" "$r" "$out"
rm -rf "$fake_bin"

# P9: a very deep directory still gets a git cache file (its name must fit in 255 bytes)
deep_root=$(mktemp -d); deep="$deep_root"
for i in 1 2 3 4 5 6 7 8; do deep="$deep/$(printf 'segment-%02d-%030d' "$i" 0)"; done
mkdir -p "$deep"
rm -f "$CLAUDE_SL_CACHE_DIR"/claude-sl-git*
echo "{\"workspace\":{\"current_dir\":\"$deep\"}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1
deep_caches=$(find "$CLAUDE_SL_CACHE_DIR" -maxdepth 1 -name 'claude-sl-git*' | wc -l | tr -d ' ')
check "Deep path (${#deep} chars) still writes its git cache" "$([ "$deep_caches" = 1 ] && echo ok)" "found $deep_caches cache files"
# ...and two deep paths that differ only at the start don't share one
deep2="${deep/segment-01/segment-91}"; mkdir -p "$deep2"
echo "{\"workspace\":{\"current_dir\":\"$deep2\"}}" | "$BASH" "$SCRIPT" >/dev/null 2>&1
deep_caches=$(find "$CLAUDE_SL_CACHE_DIR" -maxdepth 1 -name 'claude-sl-git*' | wc -l | tr -d ' ')
check "Deep paths with the same tail get separate git caches" "$([ "$deep_caches" = 2 ] && echo ok)" "found $deep_caches cache files"
rm -rf "$deep_root" "$CLAUDE_SL_CACHE_DIR"/claude-sl-git*

# P10: two CLAUDE_CONFIG_DIRs are two logins — they must not share the cached account lookup
prof_a=$(mktemp -d); prof_b=$(mktemp -d)
printf '{"oauthAccount":{"accountUuid":"acct-pa"}}' > "$prof_a/.claude.json"
printf '{"oauthAccount":{"accountUuid":"acct-pb"}}' > "$prof_b/.claude.json"
echo "{\"session_id\":\"prof-a\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":11,\"resets_at\":$((port_now + 3600))}}}" \
  | env -u CLAUDE_SL_ACCOUNT CLAUDE_CONFIG_DIR="$prof_a" "$BASH" "$SCRIPT" >/dev/null 2>&1
echo "{\"session_id\":\"prof-b\",\"rate_limits\":{\"five_hour\":{\"used_percentage\":77,\"resets_at\":$((port_now + 7200))}}}" \
  | env -u CLAUDE_SL_ACCOUNT CLAUDE_CONFIG_DIR="$prof_b" "$BASH" "$SCRIPT" >/dev/null 2>&1
pa=$(cut -d$'\037' -f1 "$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-pa" 2>/dev/null)
pb=$(cut -d$'\037' -f1 "$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-pb" 2>/dev/null)
check "Side-by-side CLAUDE_CONFIG_DIR profiles keep separate accounts" "$([ "$pa" = 11 ] && [ "$pb" = 77 ] && echo ok)" "a=$pa b=$pb"

# P11: with CLAUDE_CONFIG_DIR set and no credentials for that profile, the usage fetch finds no
# token (it must not borrow the default profile's Keychain item) and leaves a 1-minute marker
# (the snapshot P10 just published is dropped first: an observation that fresh suppresses the fetch)
rm -f "$CLAUDE_SL_CACHE_DIR"/claude-sl-usage-acct-pa* "$CLAUDE_SL_CACHE_DIR/claude-sl-rate-acct-pa"
echo '{"session_id":"prof-a2","version":"2.1.0"}' \
  | env -u CLAUDE_SL_ACCOUNT -u CLAUDE_SL_USAGE_TOKEN CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_URL="file:///nonexistent" \
    CLAUDE_CONFIG_DIR="$prof_a" "$BASH" "$SCRIPT" >/dev/null 2>&1
for i in $(seq 1 100); do [ -f "$CLAUDE_SL_CACHE_DIR/claude-sl-usage-acct-pa.err" ] && break; sleep 0.1; done
marker=$(cut -d$'\037' -f1 "$CLAUDE_SL_CACHE_DIR/claude-sl-usage-acct-pa.err" 2>/dev/null)
check "No token for this profile → short backoff marker, default profile's token untouched" "$([ "$marker" = notoken ] && echo ok)" "marker=$marker"
rm -rf "$prof_a" "$prof_b" "$CLAUDE_SL_CACHE_DIR"/claude-sl-account-* "$CLAUDE_SL_CACHE_DIR"/claude-sl-rate-acct-p? \
  "$CLAUDE_SL_CACHE_DIR"/claude-sl-usage-acct-pa* "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*

# P13: row 3 — computer, logged-in account (read from .claude.json), messaging name / session id
id_dir=$(mktemp -d)
printf '{"oauthAccount":{"accountUuid":"acct-id","emailAddress":"dev@example.com"}}' > "$id_dir/.claude.json"
out=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"x"},"session_id":"id123456-zz"}' \
  | env -u CLAUDE_SL_ACCOUNT CLAUDE_CONFIG_DIR="$id_dir" "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Row 3: computer · account email · session" "$([ "$(printf '%s\n' "$out" | sed -n 3p)" = "⌂ test-host · dev@example.com · #id123456" ] && echo ok)" "$out"
# ...served from the 5s account cache on the next tick, with the default host being the short hostname
out=$(echo '{"workspace":{"current_dir":"/tmp"},"session_id":"id123456-zz"}' \
  | env -u CLAUDE_SL_ACCOUNT -u CLAUDE_SL_HOST CLAUDE_CONFIG_DIR="$id_dir" HOSTNAME="box-7.corp.example.com" "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Row 3: cached account, hostname trimmed to its first label" "$([ "$(printf '%s\n' "$out" | sed -n 3p)" = "⌂ box-7 · dev@example.com · #id123456" ] && echo ok)" "$out"
# macOS: the LocalHostName (System Settings' name) wins over a network-assigned hostname, which
# a router can hand out with dots in it ("teds.mac.studio.lan" used to show as "teds").
out=$(echo '{"workspace":{"current_dir":"/tmp"},"session_id":"id123456-zz"}' \
  | env -u CLAUDE_SL_ACCOUNT -u CLAUDE_SL_HOST CLAUDE_SL_LOCAL_HOSTNAME="Teds-Mac-Studio" CLAUDE_CONFIG_DIR="$id_dir" HOSTNAME="teds.mac.studio.lan" "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Row 3: macOS LocalHostName beats a dotted network hostname" "$([ "$(printf '%s\n' "$out" | sed -n 3p)" = "⌂ Teds-Mac-Studio · dev@example.com · #id123456" ] && echo ok)" "$out"
# ...and the real lookup is cached: a second tick reads the cache file instead of running scutil.
if [[ "$OSTYPE" == darwin* ]]; then
  rm -f "$CLAUDE_SL_CACHE_DIR/claude-sl-host"
  out=$(echo '{"workspace":{"current_dir":"/tmp"}}' | env -u CLAUDE_SL_HOST -u CLAUDE_SL_LOCAL_HOSTNAME HOSTNAME="x.y" "$BASH" "$SCRIPT" 2>/dev/null | strip)
  printf '%s\037cached-name' "$(date +%s)" > "$CLAUDE_SL_CACHE_DIR/claude-sl-host"
  out2=$(echo '{"workspace":{"current_dir":"/tmp"}}' | env -u CLAUDE_SL_HOST -u CLAUDE_SL_LOCAL_HOSTNAME HOSTNAME="x.y" "$BASH" "$SCRIPT" 2>/dev/null | strip)
  real=$(scutil --get LocalHostName 2>/dev/null)
  check "Row 3: macOS LocalHostName is looked up once, then served from its cache" \
    "$([[ "$out" == *"⌂ ${real:-x}"* ]] && [[ "$out2" == *"⌂ cached-name"* ]] && echo ok)" "$out // $out2"
  rm -f "$CLAUDE_SL_CACHE_DIR/claude-sl-host"
fi
# CLAUDE_SL_IDENTITY=0 hides computer and account; the session stays; with nothing left the row is dropped
out=$(echo '{"workspace":{"current_dir":"/tmp"},"session_id":"id123456-zz"}' \
  | env -u CLAUDE_SL_ACCOUNT CLAUDE_SL_IDENTITY=0 CLAUDE_CONFIG_DIR="$id_dir" "$BASH" "$SCRIPT" 2>/dev/null | strip)
bare=$(echo '{"workspace":{"current_dir":"/tmp"}}' | CLAUDE_SL_IDENTITY=0 "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "CLAUDE_SL_IDENTITY=0 hides computer and account" "$([ "$(printf '%s\n' "$out" | sed -n 3p)" = "#id123456" ] && [ "$(printf '%s' "$bare" | wc -l | tr -d ' ')" = 2 ] && echo ok)" "$out // $bare"
rm -rf "$id_dir" "$CLAUDE_SL_CACHE_DIR"/claude-sl-account-* "$CLAUDE_SL_CACHE_DIR"/claude-sl-seen-*

# P14: rows are fitted to the terminal width (Claude Code exports COLUMNS)
w_json="{\"workspace\":{\"current_dir\":\"$HOME/Projects/Github/clients/some-long-repository-name\"},\"model\":{\"display_name\":\"Claude Opus 5.5\"},\"effort\":\"high\",\"session_id\":\"wide1234-zz\",\"version\":\"2.1.0\",\"context_window\":{\"used_percentage\":43},\"rate_limits\":{\"five_hour\":{\"used_percentage\":33,\"resets_at\":$((port_now + 3600))},\"seven_day\":{\"used_percentage\":12,\"resets_at\":$((port_now + 400000))}}}"
render_w() { fresh_rate; echo "$w_json" | env "$@" CLAUDE_SL_ACCOUNT_LABEL="dev@example.com" CLAUDE_SL_INSTALLED_VERSION="2.1.9" "$BASH" "$SCRIPT" 2>/dev/null | strip; }
widest() { local l m=0; while IFS= read -r l; do (( ${#l} > m )) && m=${#l}; done <<< "$1"; echo "$m"; }
wide=$(render_w COLUMNS=200); none=$(render_w)
check "Wide terminal: three rows with full bars, same as with no COLUMNS" \
  "$([ "$wide" = "$none" ] && [ "$(printf '%s' "$wide" | wc -l | tr -d ' ')" = 3 ] && [[ "$wide" == *"⛁ 43% ⣿⣿⣿⣿⣀⣀⣀⣀⣀⣀ · "* ]] && echo ok)" "$wide"
mid=$(render_w COLUMNS=90)
check "Medium terminal: bars halve to 5 cells, still three rows" \
  "$([ "$(printf '%s' "$mid" | wc -l | tr -d ' ')" = 3 ] && [[ "$mid" == *"◆ Opus 5.5 high · ⛁ 43% ⣿⣿⣀⣀⣀ · "* ]] && [[ "$mid" == *"v2.1.9 ↑"* ]] && (( $(widest "$mid") <= 86 )) && echo ok)" "$mid"
phone=$(render_w COLUMNS=50)
check "Phone width: path abbreviated, bars dropped, labels shortened, rows wrapped — no line over the width, nothing lost" \
  "$((( $(widest "$phone") <= 46 )) && [[ "$phone" == "…/clients/some-long-repository-name"* ]] && [[ "$phone" != *"⣿"* ]] \
     && [[ "$phone" == *"◆ Opus 5.5 hi · ⛁ 43%"* ]] && [[ "$phone" == *"⏱ 33% ↻"* ]] && [[ "$phone" == *"⧖ 12% ↻"* ]] && [[ "$phone" == *" · ↑"* ]] && [[ "$phone" != *"2.1.9"* ]] \
     && [[ "$phone" == *"⌂ test-host"* ]] && [[ "$phone" == *"dev@example.com"* ]] && [[ "$phone" == *"#wide1234"* ]] && echo ok)" "$phone"
tiny=$(render_w COLUMNS=38)
check "Narrower still: the parent folder goes too (…/folder)" "$([[ "$tiny" == "…/some-long-repository-name"* ]] && (( $(widest "$tiny") <= 34 )) && echo ok)" "$tiny"
pinned=$(render_w COLUMNS=50 CLAUDE_SL_WIDTH=0)
check "CLAUDE_SL_WIDTH=0 turns fitting off" "$([ "$pinned" = "$none" ] && echo ok)" "$pinned"

# P15: an account with a weekly limit but no 5-hour window (the usage endpoint says five_hour: null)
fresh_rate; rm -f "$USAGE_CACHE" "$USAGE_CACHE.err"
nofive=$(mktemp)
printf '{"five_hour":null,"seven_day":{"utilization":81.0,"resets_at":"%s"}}' \
  "$(date -u -r "$((port_now + 400000))" '+%Y-%m-%dT%H:%M:%S.034514+00:00' 2>/dev/null || date -u -d "@$((port_now + 400000))" '+%Y-%m-%dT%H:%M:%S.034514+00:00')" > "$nofive"
echo '{"model":{"display_name":"x"},"version":"2.1.0"}' \
  | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$nofive" "$BASH" "$SCRIPT" >/dev/null 2>&1
for i in $(seq 1 50); do [ -f "$USAGE_CACHE" ] || [ -f "$USAGE_CACHE.err" ] && break; sleep 0.1; done
got=$(tr '\037' ' ' < "$USAGE_CACHE" 2>/dev/null)
check "Usage answer with a null 5-hour window is accepted, not treated as a failure" "$([[ "$got" == " 0 81.0 "* ]] && [ ! -f "$USAGE_CACHE.err" ] && echo ok)" "cache='$got' err=$(cat "$USAGE_CACHE.err" 2>/dev/null)"
out=$(echo '{"model":{"display_name":"x"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Weekly known, no 5-hour window: the ⏱ segment is left out (no misleading --)" "$([[ "$out" == *"⧖ 81% "* ]] && [[ "$out" != *"⏱"* ]] && echo ok)" "$out"
rm -f "$nofive" "$USAGE_CACHE" "$USAGE_CACHE.err"

# P16: a per-model weekly limit from the usage endpoint gets its own gauge for the matching model
fresh_rate; rm -f "$USAGE_CACHE" "$USAGE_CACHE.err"
scoped_fx=$(mktemp)
iso() { date -u -r "$1" '+%Y-%m-%dT%H:%M:%S.034514+00:00' 2>/dev/null || date -u -d "@$1" '+%Y-%m-%dT%H:%M:%S.034514+00:00'; }
printf '{"five_hour":null,"seven_day":{"utilization":81.0,"resets_at":"%s"},"limits":[{"kind":"weekly_all","percent":81,"resets_at":"%s"},{"kind":"weekly_scoped","percent":89,"resets_at":"%s","scope":{"model":{"id":null,"display_name":"Fable"}},"is_active":true}]}' \
  "$(iso $((port_now + 400000)))" "$(iso $((port_now + 400000)))" "$(iso $((port_now + 400000)))" > "$scoped_fx"
echo '{"model":{"display_name":"Claude Fable 5.2"},"version":"2.1.0"}' \
  | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$scoped_fx" "$BASH" "$SCRIPT" >/dev/null 2>&1
for i in $(seq 1 50); do [ -f "$USAGE_CACHE" ] || [ -f "$USAGE_CACHE.err" ] && break; sleep 0.1; done
fable=$(echo '{"model":{"display_name":"Claude Fable 5.2"},"effort":"medium","version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
opus=$(echo '{"model":{"display_name":"Claude Opus 5.5"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Per-model weekly limit rides in the weekly segment, for the running model only" \
  "$([[ "$fable" == *"⧖ 81% ⣿⣿⣿⣿⣿⣿⣿⣿⣀⣀ (Fable 89%) ↻"* ]] && [[ "$opus" != *"Fable"* ]] && [[ "$opus" == *"⧖ 81% ⣿⣿⣿⣿⣿⣿⣿⣿⣀⣀ ↻"* ]] && echo ok)" "$fable // $opus"
narrow=$(echo '{"model":{"display_name":"Claude Fable 5.2"},"effort":"medium","version":"2.1.0"}' | COLUMNS=44 "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Narrow terminal: short model names (◆ Fab 5.2 med, ⧖ 81% (Fab 89%) ↻…)" \
  "$([[ "$narrow" == *"◆ Fab 5.2 med"* ]] && [[ "$narrow" == *"⧖ 81% (Fab 89%) ↻"* ]] && [[ "$narrow" != *"Fable"* ]] && echo ok)" "$narrow"
# a model limit that resets at a different time carries its own reset inside the parentheses
printf '81\037%s\037%s\037Fable=89=%s' "$((port_now + 400000))" "$port_now" "$((port_now + 200000))" | sed $'s/^/\037'"0"$'\037/' > "$USAGE_CACHE"
differ=$(echo '{"model":{"display_name":"Claude Fable 5.2"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Model limit with its own reset time shows it inside the parentheses" "$([[ "$differ" =~ \(Fable\ 89%\ ↻[A-Z][a-z]+\.?\ [0-9]+\)\ ↻ ]] && echo ok)" "$differ"
rm -f "$USAGE_CACHE" "$USAGE_CACHE.err"
# The endpoint rounds utilization/percent to whole numbers (99.6 arrives as 100.0); the *_precise
# fields beside them carry the real reading, so a nearly-spent limit doesn't show as spent.
printf '{"five_hour":null,"seven_day":{"utilization":100.0,"utilization_precise":99.6,"resets_at":"%s"},"limits":[{"kind":"weekly_scoped","percent":100,"percent_precise":99.8,"resets_at":"%s","scope":{"model":{"id":null,"display_name":"Fable"}}}]}' \
  "$(iso $((port_now + 400000)))" "$(iso $((port_now + 400000)))" > "$scoped_fx"
echo '{"model":{"display_name":"Claude Fable 5.2"},"version":"2.1.0"}' \
  | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$scoped_fx" "$BASH" "$SCRIPT" >/dev/null 2>&1
for i in $(seq 1 50); do [ -f "$USAGE_CACHE" ] || [ -f "$USAGE_CACHE.err" ] && break; sleep 0.1; done
precise=$(echo '{"model":{"display_name":"Claude Fable 5.2"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "Endpoint's precise utilization wins over its rounded one (99.6 → 99%, not 100%)" \
  "$([[ "$precise" == *"⧖ 99% ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣀ (Fable 99%) ↻"* ]] && echo ok)" "$precise"
[[ "$precise" != *"left"* ]] || check "No credits segment while no limit is spent" no "$precise"
rm -f "$USAGE_CACHE" "$USAGE_CACHE.err"
# Usage credits: once a limit is really spent, the balance from prepaid/credits is shown, as
# claude.ai's settings do ("234.51 credits"); the usage response only says whether credits are on
# and how much of the monthly spend limit is left.
credits_fx="$CLAUDE_SL_CACHE_DIR/credits-fixture.json"
CREDITS_ANCHOR="$CLAUDE_SL_CACHE_DIR/claude-sl-credits-acct-a"
credits_case() {   # $1 = JSON for the usage response's credit fields, $2 = prepaid/credits JSON → output
  fresh_rate; rm -f "$USAGE_CACHE" "$USAGE_CACHE.err"
  printf '{"five_hour":null,"seven_day":{"utilization":100.0,"utilization_precise":100.0,"resets_at":"%s"},%s}' \
    "$(iso $((port_now + 400000)))" "$1" > "$scoped_fx"
  printf '%s' "$2" > "$credits_fx"
  echo '{"model":{"display_name":"Claude Opus 5.5"},"version":"2.1.0"}' \
    | CLAUDE_SL_USAGE_TTL=1 CLAUDE_SL_USAGE_TOKEN=dummy CLAUDE_SL_USAGE_URL="file://$scoped_fx" \
      CLAUDE_SL_CREDITS_URL="file://$credits_fx" "$BASH" "$SCRIPT" >/dev/null 2>&1
  for i in $(seq 1 50); do [ -f "$USAGE_CACHE" ] || [ -f "$USAGE_CACHE.err" ] && break; sleep 0.1; done
  echo '{"model":{"display_name":"Claude Opus 5.5"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip
}
SPEND_ON='"spend":{"enabled":true,"used":{"amount_minor":1049,"currency":"USD","exponent":2},"limit":{"amount_minor":250000,"currency":"USD","exponent":2},"balance":null}'
BAL='{"amount":23451,"currency":"USD","balance":{"money":null,"credits":{"amount_minor":23451,"exponent":2}},"auto_reload_settings":null}'
rm -f "$CREDITS_ANCHOR"
out=$(credits_case "$SPEND_ON" "$BAL")
check "Spent weekly limit shows the usage-credit balance (234.51 credits), not the spend limit" \
  "$([[ "$out" == *"⧖ 100% "*" · 234.51 credits"* ]] && [[ "$out" != *"2,4"* ]] && [ -f "$CREDITS_ANCHOR" ] && echo ok)" "$out"
# An hour ago the balance was 300.00: at 65.49/h the 234.51 left runs out in ~3h, days before the reset.
printf '%s\037%s' "$((port_now - 3600))" 30000 > "$CREDITS_ANCHOR"
out=$(credits_case "$SPEND_ON" "$BAL")
check "Credits that run out before the limit resets say when (· out in ~3h)" "$([[ "$out" == *"234.51 credits · out in ~3h"* ]] && echo ok)" "$out"
# A slow burn that lasts past the reset stays quiet.
printf '%s\037%s' "$((port_now - 3600))" 23500 > "$CREDITS_ANCHOR"
out=$(credits_case "$SPEND_ON" "$BAL")
check "Credits that last until the reset show no warning" "$([[ "$out" == *"234.51 credits"* ]] && [[ "$out" != *"out in"* ]] && echo ok)" "$out"
# Auto-reload never runs out.
printf '%s\037%s' "$((port_now - 3600))" 30000 > "$CREDITS_ANCHOR"
out=$(credits_case "$SPEND_ON" '{"balance":{"credits":{"amount_minor":23451,"exponent":2}},"auto_reload_settings":{"threshold":1000}}')
check "With auto-reload on, no out-of-credits warning" "$([[ "$out" == *"234.51 credits"* ]] && [[ "$out" != *"out in"* ]] && echo ok)" "$out"
# A top-up (balance above the anchor) restarts the measurement.
printf '%s\037%s' "$((port_now - 3600))" 10000 > "$CREDITS_ANCHOR"
out=$(credits_case "$SPEND_ON" "$BAL")
IFS=$'\037' read -r _ anchor_bal < "$CREDITS_ANCHOR"
check "A top-up re-anchors the burn measurement" "$([ "$anchor_bal" = 23451 ] && [[ "$out" != *"out in"* ]] && echo ok)" "$anchor_bal / $out"
# The monthly spend limit can bind first.
out=$(credits_case '"spend":{"enabled":true,"used":{"amount_minor":9000},"limit":{"amount_minor":10000}}' "$BAL")
check "A monthly spend limit below the balance is what's shown" "$([[ "$out" == *"10.00 credits to monthly limit"* ]] && echo ok)" "$out"
# Older extra_usage shape works too; credits off or the balance unavailable → no segment.
out=$(credits_case '"extra_usage":{"is_enabled":true,"monthly_limit":null,"used_credits":1049.0}' "$BAL")
check "Older extra_usage shape still finds the balance" "$([[ "$out" == *"234.51 credits"* ]] && echo ok)" "$out"
out=$(credits_case '"extra_usage":{"is_enabled":false,"monthly_limit":250000,"used_credits":0}' "$BAL")
check "Credits turned off: no credits segment" "$([[ "$out" == *"⧖ 100%"* ]] && [[ "$out" != *"credits"* ]] && echo ok)" "$out"
out=$(credits_case "$SPEND_ON" 'not json')
check "Balance unavailable: no credits segment rather than a guess" "$([[ "$out" == *"⧖ 100%"* ]] && [[ "$out" != *"credits"* ]] && echo ok)" "$out"
# A record in another layout (an earlier build wrote "<left>=<used>=<dp>=<currency>") is ignored.
rm -f "$CREDITS_ANCHOR"
printf '\037\037100.0\037%s\037%s\037\037248633=1367=2=USD' "$((port_now + 400000))" "$port_now" > "$USAGE_CACHE"
out=$(echo '{"model":{"display_name":"Claude Opus 5.5"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "A credits record in another layout is ignored" "$([[ "$out" != *"credits"* ]] && [ ! -f "$CREDITS_ANCHOR" ] && echo ok)" "$out"
# Below 100% the anchor is dropped.
printf '\037\03799.0\037%s\037%s\037\03723451=2=248000=0' "$((port_now + 400000))" "$port_now" > "$USAGE_CACHE"
printf '%s\037%s' "$port_now" 23451 > "$CREDITS_ANCHOR"
out=$(echo '{"model":{"display_name":"Claude Opus 5.5"},"version":"2.1.0"}' | "$BASH" "$SCRIPT" 2>/dev/null | strip)
check "No spent limit: no credits segment, and the burn anchor is dropped" "$([[ "$out" != *"credits"* ]] && [ ! -f "$CREDITS_ANCHOR" ] && echo ok)" "$out"
rm -f "$credits_fx" "$CREDITS_ANCHOR"
rm -f "$scoped_fx" "$USAGE_CACHE" "$USAGE_CACHE.err"

# P12: a shared (sticky) temp dir gets a private per-uid subdirectory; an unusable one falls back to ~/.cache
shared_tmp=$(mktemp -d); chmod 1777 "$shared_tmp"; xdg=$(mktemp -d)
echo "$port_json" | env -u CLAUDE_SL_CACHE_DIR TMPDIR="$shared_tmp" XDG_CACHE_HOME="$xdg" "$BASH" "$SCRIPT" >/dev/null 2>&1
sub="$shared_tmp/claude-sl-$(id -u)"
loose=$(find "$shared_tmp" -maxdepth 1 -type f | wc -l | tr -d ' ')
check "Shared temp dir: caches go in a private per-uid subdirectory" "$([ -f "$sub/claude-sl-rate-acct-a" ] && [ "$loose" = 0 ] && echo ok)" "loose files: $loose"
echo "$port_json" | env -u CLAUDE_SL_CACHE_DIR TMPDIR="/nonexistent/tmp" XDG_CACHE_HOME="$xdg" "$BASH" "$SCRIPT" >/dev/null 2>&1
check "Unusable temp dir: caches fall back to the XDG cache dir" "$([ -f "$xdg/claude-sl/claude-sl-rate-acct-a" ] && echo ok)" "$(ls -A "$xdg")"
rm -rf "$shared_tmp" "$xdg"

# --- Scenario 17: Rapid redraw (consistency) ---
echo ""
echo "  Rapid redraw test (20 iterations)..."
redraw_pass=true
redraw_fail_iter=0
for i in $(seq 1 20); do
  out=$(echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Claude Opus 4.6"},"context_window":{"used_percentage":42},"rate_limits":{"five_hour":{"used_percentage":15}},"output_style":"Learning","session_name":"test"}' | "$BASH" "$SCRIPT" 2>/dev/null)
  lc=$(printf '%s' "$out" | wc -l | tr -d ' ')
  if [ "$lc" -ne 3 ]; then
    redraw_pass=false
    redraw_fail_iter=$i
    break
  fi
done
TOTAL=$((TOTAL + 1))
if $redraw_pass; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Rapid redraw (20x) — always three rows + spacer\n"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Rapid redraw — wrong row count at iteration %d\n" "$redraw_fail_iter"
fi

# --- Scenario 18: Performance ---
echo ""
echo "  Performance test (10 iterations)..."
TOTAL=$((TOTAL + 1))
start_s=$(date +%s)
for i in $(seq 1 10); do
  echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Claude Opus 4.6"},"context_window":{"used_percentage":42},"rate_limits":{"five_hour":{"used_percentage":15}},"output_style":"Learning","session_name":"test"}' | "$BASH" "$SCRIPT" > /dev/null 2>&1
done
end_s=$(date +%s)
elapsed=$((end_s - start_s))
if [ "$elapsed" -le 2 ]; then
  PASS=$((PASS + 1))
  printf "  \033[32m✓\033[0m Performance: 10 renders in %ds (≤ 2s)\n" "$elapsed"
else
  FAIL=$((FAIL + 1))
  printf "  \033[31m✗\033[0m Performance: 10 renders in %ds (> 2s)\n" "$elapsed"
fi

# --- Visual output sample ---
echo ""
echo "━━━ Visual Sample Output ━━━"
echo ""
echo '{"workspace":{"current_dir":"/Users/tedserbinski/Documents/projects"},"model":{"display_name":"Claude Opus 4.6"},"context_window":{"used_percentage":23},"cost":{"total_lines_added":35,"total_lines_removed":31},"rate_limits":{"five_hour":{"used_percentage":8}},"output_style":"Learning","session_name":"","session_id":"abc12345-xxxx"}' | "$BASH" "$SCRIPT" 2>/dev/null
echo ""
echo '{"workspace":{"current_dir":"/Users/tedserbinski/Documents/projects/loretta"},"model":{"display_name":"Claude Sonnet 4.6"},"context_window":{"used_percentage":67},"cost":{"total_lines_added":200,"total_lines_removed":150},"rate_limits":{"five_hour":{"used_percentage":55}},"output_style":"Explanatory","session_name":"dev-session"}' | "$BASH" "$SCRIPT" 2>/dev/null
echo ""
echo '{"workspace":{"current_dir":"/tmp"},"model":{"display_name":"Claude Opus 4.6"},"context_window":{"used_percentage":91},"rate_limits":{"five_hour":{"used_percentage":88}}}' | "$BASH" "$SCRIPT" 2>/dev/null
echo ""
# Both windows live: solid bars, % on the left, absolute reset times (session today, week dated)
echo "{\"workspace\":{\"current_dir\":\"/Users/tedserbinski/Github/loretta\"},\"model\":{\"display_name\":\"Claude Opus 4.7 (1M context)\"},\"context_window\":{\"used_percentage\":74},\"rate_limits\":{\"five_hour\":{\"used_percentage\":84,\"resets_at\":$(($(date +%s)+10800))},\"seven_day\":{\"used_percentage\":38,\"resets_at\":$(($(date +%s)+5*86400))}}}" | "$BASH" "$SCRIPT" 2>/dev/null
echo ""

# --- Summary ---
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [ "$FAIL" -eq 0 ]; then
  printf "\033[32m  All %d tests passed ✓\033[0m\n" "$TOTAL"
else
  printf "\033[31m  %d/%d failed\033[0m\n" "$FAIL" "$TOTAL"
fi
echo ""

rm -f "$TMPFILE"
exit "$FAIL"
