---
name: oracle
description: Run an upstream project's own test suite on fast_rspec, work through its failures, raise its floor or move its pin (rspec-core, -expectations, -mocks, -rails, minitest, webmock, vcr, faker, factory_bot, database_cleaner, simplecov). Use when an "Oracle / …" job is red, after changes to an API that upstream has, or for a new upstream release.
---

# Oracles

```bash
bin/changed HEAD                              # oracles=[…]: those that your change can break
bin/rake test:oracles ORACLE='vcr webmock'    # some of them; without ORACLE all
RBENV_VERSION=jruby-10.1.3.1 bin/rake test:oracles ORACLE=minitest    # after bin/setup with the same variable
```

`apps/fast-rspec/test/oracles/<name>/` has `.sha` (the pinned commit, and its tag), `Gemfile`, `run`, `.floor` (passes; a line per part; `.floor.jruby`, `.floor.truffleruby`) and `skip.txt` (reasons why a suite cannot run; empty today). `webmock-6`, `minitest-6` and `simplecov-1` are the newer majors.

| Verdict | Means |
|---|---|
| `fail`, "regressed" | fewer passes than the floor: your change broke something, or examples went missing |
| `fail` at or above the floor | known failures, each explained in `docs/idea/parity-divergences.md`. Gates nothing |
| `blocked` | the suite crashed, or loaded upstream's library instead of ours: always a failure |

WebMock's suites need a status service that CI starts (`ci.yml`); without it some 160 fail here.

## A failure

1. The log: `apps/fast-rspec/tmp/oracles/<name>.log`; the checkout is next to it.
2. Compare with upstream's library: does the example pass there? If not, it is none of ours.
3. Repair ours by the behaviour, never from upstream's source, and add a unit test of our own.
4. More passes: raise `.floor`, and the numbers in `docs/compat.md`.

## A new upstream release

Move `.sha`; run it; read what changed in the failures and in upstream's changelog; `docs/target/` first, then the code. One pull request per gem.
