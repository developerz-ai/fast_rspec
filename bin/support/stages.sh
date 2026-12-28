# shellcheck shell=bash
# Sourced by the bin/ scripts that run several commands side by side: `stage NAME COMMAND...` starts
# one in the background, `settle` waits for all of them and shows the output of those that failed. The script
# has a function `again` that prints the command for a stage by its name.
logs="$(mktemp -d)"
names=() pids=() failed=() reporter=
# Seconds that stages have to clean up when the script is told to stop, and half of it for their own stages.
grace="${STAGES_GRACE:-20}"
export STAGES_GRACE=$((grace / 2))

# In a process group of its own, which has all that it starts. `pid` is its number.
in_a_group() {
  set -m
  "$@" </dev/null &
  pid=$!
  set +m
}

stage() {
  local name="$1"; shift
  names+=("$name")
  in_a_group run_stage "$name" "$@"
  pids+=("$pid")
}

run_stage() {
  local name="$1" start=$SECONDS status=0; shift
  "$@" >"$logs/$name" 2>&1 || status=$?
  echo $((SECONDS - start)) >"$logs/$name.seconds"
  return "$status"
}

# The last line that is not indented, as a backtrace is.
last_words() { tail -n 50 "$1" 2>/dev/null | grep -v '^    ' | tail -n 1 | cut -c 1-150; }

# Every minute, what is still running and the last it has said: a stage that is slow, or one that hangs.
report_progress() {
  local name
  while sleep "${STAGES_REPORT_SECONDS:-60}"; do
    for name in "${names[@]}"; do
      [ -e "$logs/$name.seconds" ] || echo "… $name, ${SECONDS}s so far: $(last_words "$logs/$name")"
    done
  done
}

# What is still running, for a script that has to leave before its stages are done. Who does not heed it is killed.
# Bash itself knows what runs, also a stage it has started just now, and none that is through: the number of
# that one may be another process.
stop_stages() {
  local group groups deadline
  trap '' INT TERM
  groups="$(jobs -rp)"
  [ -n "$groups" ] || return 0
  # What bash has forked a moment ago does not listen before it has become the command it is to run.
  sleep 0.3
  deadline=$((SECONDS + grace + 1)) # the second that has begun does not count
  for group in $groups; do kill -TERM -- "-$group" 2>/dev/null || true; done
  for group in $groups; do
    while kill -0 -- "-$group" 2>/dev/null; do
      [ $SECONDS -lt $deadline ] || { kill -KILL -- "-$group" 2>/dev/null || true; break; }
      sleep 0.1
    done
  done
}

settle() {
  local i name tally
  [ ${#pids[@]} -gt 0 ] || return 0
  in_a_group report_progress 2>/dev/null
  reporter=$pid
  for i in "${!pids[@]}"; do
    name="${names[$i]}"
    if wait "${pids[$i]}"; then
      # What a suite says about itself, so that skipped tests are seen.
      tally="$(grep -aE '^[0-9]+ runs, ' "$logs/$name" | tail -1 || true)"
      echo "✓ $name ($(<"$logs/$name.seconds")s)${tally:+: $tally}"
    else
      failed+=("$name")
      echo "✗ $name ($(<"$logs/$name.seconds")s)"; sed 's/^/    /' "$logs/$name"
      echo "  again: $(again "$name")"
    fi
  done
  # With the `sleep` it is in, which would otherwise hold on to our output for up to a minute. Not by TERM: a process
  # that has just been started still has the traps of this script, and would clean up in its place.
  kill -KILL -- "-$reporter" 2>/dev/null || true
  wait "$reporter" 2>/dev/null || true
  names=() pids=() reporter=
}

verdict() {
  echo
  if [ ${#failed[@]} -gt 0 ]; then echo "✗ failed: ${failed[*]}"; exit 1; fi
  echo "✓ all green in ${SECONDS}s"
}
