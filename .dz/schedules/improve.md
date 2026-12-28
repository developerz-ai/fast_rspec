# Brief: monthly improvement

Fired on the first Monday of the month by `schedules: improve` (`weeks_of_month: [1]`). fast_rspec is maintained by agents only. Once a month, leave it measurably faster
and one step ahead of the next Ruby, Rails and RSpec/Minitest release. Read `AGENTS.md` first.

## 1. Canary first
`gh run list --workflow canary.yml --limit 1 --json conclusion,url,createdAt`; it runs on the 1st: Ruby head,
3.3 and 3.4, Rails' main branch, the next RSpec 3.13 and Minitest, the oracles on JRuby and TruffleRuby. A job
that was cancelled has hung: its log ends with the test. Fix ours; file upstream-linked issues for theirs, never
shims. No run in 7 days → `gh workflow run canary.yml` and read it before step 3.

## 2. At most three improvements, in this order
1. Anything the canary found.
2. Compat: open `compat`-labelled issues; failing oracles.
3. Speed: run `bin/rake bench` on `main`; pick a trick from `docs/idea/08-performance.md`
   (🔬 → ✅). Only before/after numbers that were measured count (the `benchmark` skill), and go into
   `docs/benchmarks.md`. If the benchmark fails, report BLOCKED with the command and its output.
4. Correctness: open `bug` issues; flaky-under-parallel reports first.
5. Docs drift: `README.md`, `AGENTS.md`, `llms.txt`, `docs/target/*` still match the code and upstream.
6. Simplification: dead code, slow or flaky tests.

## 3. Ship
One PR per improvement, with evidence (canary log, bench table, failing test). User-visible →
`docs/changelog/unreleased.md`. Never bump the version here. Nothing worth changing → do nothing.


## Rows

- `canary` — Canary freshness, results and findings: read the latest run; if none in 7 days, trigger it and read it before step 3. Fix ours; file upstream-linked issues for theirs, never shims.
- `compat` — Open `compat`-labelled issues and failing oracles.
- `speed` — Run `bin/rake bench` on `main`; pick a trick from `docs/idea/08-performance.md` (🔬 → ✅). Only measured before/after numbers, recorded in `docs/benchmarks.md`, count. If the benchmark fails, report BLOCKED with the command and its output, never a pass or silent skip.
- `correctness` — Open `bug` issues, with flaky-under-parallel reports first.
- `docs-drift` — Check that `README.md`, `AGENTS.md`, `llms.txt` and `docs/target/*` still match the code and upstream.
- `simplification` — Dead code and slow or flaky tests.
