#!/usr/bin/env bash
# PostToolUse (Edit, Write): the first edit in an area says what proves a change there. Once for each agent of a
# session, as every word stays in its context. Never blocks.
IFS=$'\t' read -r session agent path < <(jq -r '[.session_id, .agent_id // "main", .tool_input.file_path // ""] | @tsv' 2>/dev/null)
case "$path" in
  */lib/fast_rspec/runner/* | */lib/fast_rspec/isolation/*)
    area=parallel
    say="This runs before, across and after a fork, and in threads on JRuby and TruffleRuby. Proof beside the unit tests: demo/ruby/bin/stacks (serial and parallel runs give the same), bin/integration databases redis for isolation. The fork-safety-auditor agent gives a second look." ;;
  */lib/fast_rspec/rspec/* | */lib/fast_rspec/minitest/* | */lib/fast_rspec/batteries/* | */lib/compat/*)
    area=upstream
    say="Upstream decides what is right here: docs/target/, or run it. \`bin/changed HEAD\` names the oracles for this file, bin/rake test:oracles ORACLE=<name> runs one. A difference that stays needs a row in docs/idea/parity-divergences.md." ;;
  *) exit 0 ;;
esac
seen="${CLAUDE_PROJECT_DIR:-.}/tmp/reminders"
mkdir -p "$seen"
find "$seen" -mindepth 1 -maxdepth 1 -mtime +2 -exec rmdir {} +
mkdir "$seen/$session-$agent-$area" 2>/dev/null || exit 0
jq -cn --arg say "$say" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $say}}'
