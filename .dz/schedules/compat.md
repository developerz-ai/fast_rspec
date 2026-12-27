# Brief: are we still drop-in?

Weekly checkup, fired by `schedules: compat`. Drop-in is pillar 1; upstream moves every week.

1. For each gem that has an oracle (`apps/fast-rspec/test/oracles/`) or a section in `docs/target/*.md`: `gem list <name> --remote --exact` vs the version the target doc is dated against.
2. A new upstream minor/major → read its CHANGELOG for changes to the surface in the target doc.
3. Surface changed → update `docs/target/<file>.md` first, then open one issue per change (`compat` label) with the upstream link and the doc diff.
4. Oracles (`bin/rake test:oracles`) still pinned to a SHA older than the latest release → one PR bumping the pin; it merges only on green.
5. Run `bin/rake test:oracles`. A suite with the verdict `blocked`, or one that cannot run, is a finding: report the command, its output and what stays unverified, never as a pass.

Report upstream release/version and pin observations separately from oracle execution outcomes. Describe an oracle as **passed** only after a completed successful run, identifying the scope it verified. Failed or incomplete runs are not passes; report their errors and unverified scope.

No change upstream and no blocked suite → do nothing.

## Rows

- `upstream-version-check` — For each gem that has an oracle (`apps/fast-rspec/test/oracles/`) or a section in `docs/target/*.md`: `gem list <name> --remote --exact` vs the version the target doc is dated against.
- `upstream-changelog-review` — A new upstream minor/major → read its CHANGELOG for changes to the surface in the target doc.
- `target-doc-update-and-issue` — Surface changed → update `docs/target/<file>.md` first, then open one issue per change (`compat` label) with the upstream link and the doc diff.
- `oracle-pin-bump` — Oracles (`bin/rake test:oracles`) still pinned to a SHA older than the latest release → one PR bumping the pin; it merges only on green.
- `oracle-suite-run` — Run `bin/rake test:oracles`. A suite with the verdict `blocked`, or one that cannot run, is a finding: report the command, its output and what stays unverified, never as a pass.
