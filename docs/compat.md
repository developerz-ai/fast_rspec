# Compat status

Each library's own test suite, at a pinned upstream commit, runs against fast_rspec with
`bin/rake test:oracles` (`ORACLE=<name>` for one). Upstream's library is taken off the load path;
a suite that still loads any of it counts as `blocked`, not as a pass. Every remaining failure is
explained in [`idea/parity-divergences.md`](idea/parity-divergences.md). How the runner works:
[`idea/09-compat-oracles.md`](idea/09-compat-oracles.md).

CI runs the suites whose implementation a change touches. Falling below the pass count in
`apps/fast-rspec/test/oracles/<name>/.floor` fails the change.

## Latest run

2026-12-21, Ruby 4.0.10 on x86_64-linux. Skips are upstream's own (platform or Ruby version guards).

| Suite | Version | Pass | Fail | Skip | Failures are |
|---|---|---|---|---|---|
| rspec-core | 3.13 (`4d8e9c36`) | 2239 | 0 | 19 |  |
| rspec-expectations | 3.13 (`cafd53dd`) | 2433 | 0 | 8 |  |
| rspec-mocks | 3.13 (`712e3ca9`) | 1836 | 0 | 11 |  |
| minitest | 5.27.0 | 446 | 0 | 10 |  |
| factory_bot | 6.6.0 | 764 | 0 | 0 |  |
| faker | 3.8.0 | 2178 | 1 | 0 | a private helper nothing calls |
| vcr | 6.4.0 | 1989 | 7 | 1 | specs that stub VCR's private methods |
| webmock | 3.34.0 | 5526 | 159 | 0 | specs against live hosts; upstream's own code fails about as many |
| simplecov | 0.22.0 | 389 | 1 | 0 | `open("\|cmd")`, which Ruby 4.0 removed |
| database_cleaner | 2.1 (`23fb7a71`) | 87 | 0 | 0 |  |

Also run against fast_rspec, outside the oracle runner: the demo apps' RSpec and Minitest suites
(Rails 8.1 and plain Ruby, with coverage equal to upstream's), the Rails integration suite on
Rails 8.1 and 7.2, and isolation on real PostgreSQL, MySQL, SQLite and Redis.

## Not covered yet

- Newer majors: webmock 6, simplecov 1.x and minitest 6.1's own suite. Projects on them run, but
  have no oracle.
- rspec-rails' own suite (its acceptance specs build Rails apps); the Rails integration suite
  stands in for it.
- The oracles on JRuby and TruffleRuby. The unit suite runs there in CI.
