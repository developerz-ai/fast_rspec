# shellcheck shell=bash
# Sourced by the bin/ scripts: work from the gem directory on the Ruby it pins.
script="$(cd "$(dirname "$0")" && pwd)/${0##*/}"
cd "$(dirname "${BASH_SOURCE[0]}")/../../apps/fast-rspec" || exit 1

# What a script is for: the comment at its top.
usage() { sed -n '2,/^[^#]/ s/^# \{0,1\}//p' "$script"; }

# Every bundle here contains this checkout, for which Bundler installs `rspec` and `minitest`
# commands next to the gems. In the shared gem directory they would shadow upstream's for every
# other project on the machine, so the gems go into this one.
if [ -z "${CI:-}" ]; then
  export BUNDLE_PATH="${BUNDLE_PATH:-$(cd ../.. && pwd)/tmp/bundle/lib}"
  # Bundler itself would say so with a page of backtrace.
  if [ ! -d "$BUNDLE_PATH" ] && [ "${script##*/}" != setup ]; then
    echo "${script##*/}: the gems are missing. Run bin/setup first" >&2
    exit 75
  fi
fi

# .ruby-version pins a series (4.0) because CI images only carry its latest patch. rbenv wants
# an exact version, so pick the newest installed patch of the series for it.
if [ -z "${RBENV_VERSION:-}" ] && command -v rbenv >/dev/null 2>&1; then
  series="$(<.ruby-version)"
  if rbenv prefix "$series" >/dev/null 2>&1; then
    export RBENV_VERSION="$series" # an alias for the series; bin/setup then needs no mise
  else
    patch="$(rbenv versions --bare | grep -E "^${series//./\\.}\." | sort -V | tail -1 || true)"
    [ -z "$patch" ] || export RBENV_VERSION="$patch"
  fi
fi
