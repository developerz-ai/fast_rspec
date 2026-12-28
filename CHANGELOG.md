# Changelog

| Version | Date | In short |
|---|---|---|
| [next](docs/changelog/unreleased.md) | | what is merged and not released yet |
| [1.3.0](docs/changelog/1.3.0.md) | 2026-12-28 | The `simplecov` command, `simplecov uncovered` for CI among others; the doctor names Rakefiles that start Ruby twice |
| [1.2.2](docs/changelog/1.2.2.md) | 2026-12-28 | Runs without a UTF-8 locale, as in a container without `LANG`: coverage, and tests on threads |
| [1.2.1](docs/changelog/1.2.1.md) | 2026-12-28 | RSpec: `after(:suite)` waits for the last test, so it no longer deletes what other workers still use |
| [1.2.0](docs/changelog/1.2.0.md) | 2026-12-28 | `fast_rspec --watch` and `fast_rspec report`; a worker that dies is never passed over; suites of thousands of tiny tests take about half the time; what the suites of Mastodon, Discourse, lobsters and others have shown |
| [1.1.0](docs/changelog/1.1.0.md) | 2026-12-24 | `fast_rspec --changed` runs what your changes can affect, `--failed` what failed last |
| [1.0.2](docs/changelog/1.0.2.md) | 2026-12-24 | rspec-rails: names of Rails' test cases in specs of every type |
| [1.0.1](docs/changelog/1.0.1.md) | 2026-12-24 | `RSpec::Core::RakeTask` on Windows, names of databases before Rails 8.1 |
| [1.0.0](docs/changelog/1.0.0.md) | 2026-12-23 | The first full release: RSpec, Minitest and six batteries on every core |
| [0.1.0](docs/changelog/0.1.0.md) | 2026-11-12 | The skeleton of the project |
