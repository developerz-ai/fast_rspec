# shellcheck shell=bash
# Sourced by the `run` scripts, as `. ../setup.sh SUITE VERSION`: work from the gem directory on the
# Ruby it pins, with the suite's own bundle. Its lockfile is kept per version of what the suite runs
# against, so that switching does not resolve anew and two versions can run side by side.
. "$(dirname "${BASH_SOURCE[0]}")/../../../../bin/support/env.sh"
export BUNDLE_PATH="$PWD/../../tmp/bundle/lib" # in CI, too
bundle_dir="$PWD/tmp/$1_integration/$(tr -cd '0-9a-z._' <<<"$2")"
mkdir -p "$bundle_dir"
# Whole at once, as another run may be reading it.
sed "s#path: '../../..'#path: '$PWD'#" "test/integration/$1/Gemfile" > "$bundle_dir/Gemfile.$$"
mv "$bundle_dir/Gemfile.$$" "$bundle_dir/Gemfile"
export BUNDLE_GEMFILE="$bundle_dir/Gemfile"
bundle check >/dev/null || bundle install
