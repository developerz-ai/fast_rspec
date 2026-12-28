# Not released yet

What users notice, one line for each change, under `## Added`, `## Fixed` or `## Changed`. A release renames this file to its version.

## Added

- The `simplecov` command: `uncovered` (with `--annotate github` for pull requests), `report`, `coverage`, `show`, `diff`, `patch`, `merge`, `open` and `clean`, with the options and output of simplecov 1's own. A CI job that kept simplecov for `simplecov uncovered` can do without. See `docs/usage.md`.
- `fast_rspec doctor` names a Rakefile whose `rake spec` starts Ruby twice, because another gem keeps rspec-core in the bundle, and the line that saves the second start. On JRuby that is a matter of seconds. It also names a `bin/simplecov` that starts upstream's.

## Changed

- "Slower than others" in `fast_rspec report` shows by how much, and then how long it takes in all: `11 s of 12 s`. The list was always in that order and showed only the second number.
