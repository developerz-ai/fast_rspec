# 🗺️ Roadmap

1.0.0 was released on 2026-12-23. What each step was to prove, and what of it is still open:

| M | Scope | State |
|---|---|---|
| M0 | Skeleton, docs, agent setup, demo apps (upstream green) | ✅ 2026-10-31 |
| M1 | Engine + our Minitest (plain Ruby) + fork runner | ✅ oracles of Minitest 5 and 6; own suite runs on it, on all cores |
| M2 | Our RSpec: core DSL + expectations + CLI + formatters | ✅ oracles of rspec-core and rspec-expectations |
| M2.5 | Our RSpec mocks | ✅ oracle of rspec-mocks |
| M3 | Rails: `ActiveSupport::TestCase`, rspec-rails spec types, a database per worker | ✅ `demo/rails` green on the fast_rspec stack; Rails 8.1 and 7.2 in CI |
| M4 | Our faker, webmock, vcr, database_cleaner + wiring for time, devise, jobs | ✅ oracles, demo apps green. Open: the demo apps with their support files deleted |
| M5 | Wiring of upstream's shoulda and capybara/cuprite (ports and browsers per worker); our simplecov | ✅ system tests in parallel; coverage of the demo apps equal to upstream's |
| M6 | Our factory_bot | ✅ oracle. Open: its share of the win is not measured |
| M7 | Thread pool + sandbox for JRuby and TruffleRuby | ✅ unit suite green on both; the suites of Minitest and RSpec do there as on upstream, but for three examples on JRuby ([compat.md](../compat.md#jruby-and-truffleruby)). Open: the suites of vcr, webmock, database_cleaner and simplecov there, and Rails |
| M8 | Benchmarks against upstream, `llms.txt`, 1.0 | ✅ [benchmarks.md](../benchmarks.md); released through RubyGems' trusted publishing |

Pass counts of all oracles: [compat.md](../compat.md).

Since then, or ahead of plan:

- `--partition I/N` and `fast_rspec timings`, for a suite that several CI machines share: ✅ in 1.0.0, [ci.md](../ci.md).
- `fast_rspec doctor`: ✅ in 1.0.0.

**Later:** `--stale` (test impact), `--failed`, a distributed queue. What is known not to be covered: [compat.md](../compat.md#not-covered-yet).
