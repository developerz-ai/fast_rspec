# shellcheck shell=bash
# Sourced by the bin/ scripts that run several commands side by side: `stage NAME COMMAND...` starts
# one in the background, `settle` waits for all of them and shows the output of those that failed.
logs="$(mktemp -d)"
names=() pids=() commands=() failed=()

stage() {
  local name="$1"; shift
  names+=("$name") commands+=("$*")
  (
    start=$SECONDS status=0
    "$@" >"$logs/$name" 2>&1 || status=$?
    echo $((SECONDS - start)) >"$logs/$name.seconds"
    exit "$status"
  ) &
  pids+=("$!")
}

# Every minute, what is still running and the last it has said: a stage that is slow, or one that hangs.
report_progress() {
  local name
  while sleep "${STAGES_REPORT_SECONDS:-60}"; do
    for name in "${names[@]}"; do
      [ -e "$logs/$name.seconds" ] || echo "… $name, ${SECONDS}s so far: $(tail -c 300 "$logs/$name" 2>/dev/null | tail -n 1 | tail -c 100)"
    done
  done
}

settle() {
  local i name tally reporter
  [ ${#pids[@]} -gt 0 ] || return 0
  report_progress 2>/dev/null &
  reporter=$!
  for i in "${!pids[@]}"; do
    name="${names[$i]}"
    if wait "${pids[$i]}"; then
      # What a suite says about itself, so that skipped tests are seen.
      tally="$(grep -aE '^[0-9]+ runs, ' "$logs/$name" | tail -1 || true)"
      echo "✓ $name ($(<"$logs/$name.seconds")s)${tally:+: $tally}"
    else
      failed+=("$name")
      echo "✗ $name ($(<"$logs/$name.seconds")s)"; sed 's/^/    /' "$logs/$name"
      echo "  again, in apps/fast-rspec: ${commands[$i]}"
    fi
  done
  # With the `sleep` it is in, which would otherwise hold on to our output for up to a minute.
  pkill -P "$reporter" 2>/dev/null || true
  kill "$reporter" 2>/dev/null || true
  wait "$reporter" 2>/dev/null || true
  names=() pids=() commands=()
}

verdict() {
  echo
  if [ ${#failed[@]} -gt 0 ]; then echo "✗ failed: ${failed[*]}"; exit 1; fi
  echo "✓ all green in ${SECONDS}s"
}
