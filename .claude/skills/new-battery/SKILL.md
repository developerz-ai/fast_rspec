---
name: new-battery
description: Add a gem to fast_rspec, or more of its API — rebuilt as a battery (webmock, vcr, faker, factory_bot, database_cleaner, simplecov) or wired while it stays upstream's (shoulda, capybara, devise). Use when a method, option or require path of such a gem is missing, or for a new third-party gem.
---

# Battery or wiring

`docs/idea/06-batteries.md` has the verdict per gem and its reason. Rebuild only what costs every run or every test on upstream and has a bounded API; wire everything else. A new gem starts with that decision and a row there.

## More of a battery's API

1. What does upstream do? Its section in `docs/target/`; missing there, write it first, from running upstream. Never copy its source.
2. `lib/fast_rspec/batteries/<name>/`, under upstream's constant. Every require path of upstream's is a file in `lib/compat/`.
3. A unit test in `test/unit/<name>/`, then the gem's own suite: `bin/rake test:oracles ORACLE=<name>`. The floor rises with the passes (`oracle` skill).
4. A difference that stays: a row in `docs/idea/parity-divergences.md`.

## A new battery, also

- `<name>/wiring.rb`: `applies?` only looks, `configured_by_user?` goes by the project's own calls and not by state that upstream's library sets itself, `install!` can run twice.
- Nothing loads before a test needs it: `test/unit/autoloads_test.rb`.
- State per worker, in threads as well; files that workers share are written whole and under a lock (`docs/idea/07-isolation.md`).
- An oracle with a floor, an entry in `ALL_ORACLES` of `bin/changed`, the name in `FAST_RSPEC_DISABLE`, a row in `README.md` and `docs/usage.md`.

## A wiring

`lib/fast_rspec/wiring/<name>.rb`: the gem stays in the user's Gemfile and never gets into our gemspec. Set it up as an expert would, for each worker, and step aside where the project has done it. Its test runs in a real app: `test/integration/rails/wiring_test.rb`.
