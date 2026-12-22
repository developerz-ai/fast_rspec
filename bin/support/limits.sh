# shellcheck shell=bash
# Sourced first by the bin/ scripts that start many processes. A run should cost the developer time and
# nothing else: it has a lower priority than the editor, is killed before it when memory runs out, and can
# take four fifths of the memory that is free now, so a test that runs away ends its own run only.
# FAST_RSPEC_DEV_LIMITS=off goes without; so does CI, whose machines do nothing else.
if [ -z "${CI:-}${FAST_RSPEC_DEV_LIMITS:-}" ]; then
  export FAST_RSPEC_DEV_LIMITS=set # for the scripts that this one calls
  renice -n 5 -p $$ >/dev/null 2>&1 || true
  { echo 300 >/proc/self/oom_score_adj; } 2>/dev/null || true
  # Needs systemd 253 and a session of the user's. The scope has the number of this process, which `exec`
  # keeps: bin/stop goes by it. When it is full, one process goes and the run reports what that was running.
  scope=(systemd-run --user --scope --quiet --collect -p OOMPolicy=continue)
  if command -v systemd-run >/dev/null && "${scope[@]}" true 2>/dev/null; then
    limit="$(awk '/^MemAvailable:/ { printf "%dK", $2 * 0.8 }' /proc/meminfo)"
    exec "${scope[@]}" --unit="fast_rspec-$$" -p MemoryMax="$limit" -p MemorySwapMax=0 -- "$0" "$@"
  fi
fi
