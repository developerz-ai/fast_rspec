# shellcheck shell=bash
# Sourced by the bin/ scripts: work from the gem directory on the Ruby it pins.
cd "$(dirname "${BASH_SOURCE[0]}")/../../apps/fast-rspec" || exit 1

# Every bundle here contains this checkout, for which Bundler installs `rspec` and `minitest`
# commands next to the gems. In the shared gem directory they would shadow upstream's for every
# other project on the machine, so the gems go into this one.
[ -n "${CI:-}" ] || export BUNDLE_PATH="${BUNDLE_PATH:-$(cd ../.. && pwd)/tmp/bundle/lib}"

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
