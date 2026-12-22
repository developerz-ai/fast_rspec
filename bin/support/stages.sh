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

settle() {
  local i name tally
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
  names=() pids=() commands=()
}

verdict() {
  echo
  if [ ${#failed[@]} -gt 0 ]; then echo "✗ failed: ${failed[*]}"; exit 1; fi
  echo "✓ all green in ${SECONDS}s"
}
