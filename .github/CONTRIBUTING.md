# Contributing

fast_rspec is a drop-in replacement, so upstream decides what is right: a difference from RSpec,
Minitest or one of the replaced gems is a bug, unless it is listed in
[`docs/idea/parity-divergences.md`](../docs/idea/parity-divergences.md). A report with a small spec or
test that shows one is the most useful contribution there is.

## The loop

```bash
bin/setup                                # Ruby and the gems, which stay inside tmp/
bin/test test/unit/cli_test.rb           # one file; also file:line, -n NAME, --seed N
bin/check                                # before a pull request: what your change can break
bin/rake test:oracles ORACLE=webmock     # after a change of the WebMock part: WebMock's own suite on our code
bin/integration databases                # after a change of the isolation: real databases, in Docker
```

`bin/check --help` lists the rest.

`bin/check` reads the same map of paths to checks as CI (`bin/changed`), so green here on Ruby 4.0
usually means green there. CI adds Ruby 3.2, JRuby, TruffleRuby, the upstream projects' own suites, sample
Rails apps and real databases. How the pieces fit, and how to run those here: [`docs/idea/10-testing-ci.md`](../docs/idea/10-testing-ci.md).

## What a change needs

- A test that fails without it. For behaviour that upstream has, prove it by running upstream.
- Our own implementation. We never copy upstream's source, and never add a runtime dependency.
- A line under `## [Unreleased]` in `CHANGELOG.md`, if users notice it.
- Numbers from `bin/rake bench` in `docs/benchmarks.md`, if it claims to be faster.

Not accepted: anything that makes users edit their spec, test or support files, new DSL or matchers,
changed flags, output or exit codes, and shims.

The conventions, for people and AI agents alike, are in [`AGENTS.md`](../AGENTS.md). An AI agent
maintains the project: it answers issues and reviews pull requests. A maintainer merges yours once it
is marked ready, every comment is resolved and the "CI OK" check is green. Merging a change of `version.rb` publishes
the gem, so leave that file alone.

How we treat each other: [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md). Security problems: see [`SECURITY.md`](SECURITY.md), not a public issue.
