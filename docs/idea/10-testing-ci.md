# ✅ Testing & CI

The loop is `bin/test FILE` (seconds), `bin/check` (lint, the unit suite and the package), then CI (a few minutes, every
engine). `bin/check` and CI run only what a change can break. `bin/changed` is the one place that knows what that is, and
`changed_map_test.rb` checks for every file in `lib/` that its gem's own suite is among them, and the command-line
comparison if that loads the file, and all unit tests on every Ruby if every run loads it.

## Suites

| Suite | Proves | Runs on |
|---|---|---|
| `test/unit` | ours, on our own Minitest and runner. `rake test` first checks from outside that a failing test still fails (`test/canary`) | every PR that touches code: all of it on Ruby 3.2 and 4.0, on JRuby and TruffleRuby what the change calls for; all of it on `main` |
| `rake smoke` | the built gem, installed alone, runs both frameworks | 4.0 |
| `demo/{ruby,rails}/bin/stacks` | the same spec and test files pass on the upstream gems, on fast_rspec with four workers and on fast_rspec in one process, the same number of tests each time | the pinned Ruby |
| `test/oracles` | the upstream projects' own suites pass on our implementation, never fewer examples than `.floor` | the pinned Ruby, the suites whose implementation changed |
| `test/integration/{isolation,rails}` | a database per worker on real PostgreSQL, MySQL, SQLite and Redis; `rails test`, rspec-rails and generators in a real app, Rails 8.1 and 7.2 | the pinned Ruby |
| `test/integration/command_line` | `rspec` and `minitest` accept, print, exit with and leave behind what upstream's do, Minitest 6 and 5. `helper_test.rb` checks that the comparison notices a difference, `starting_over_test.rb` that a suite runs on ours where a Rakefile, `m` or a test file loads upstream's gem first | the pinned Ruby |

Databases and Redis are never mocked.

## Pull requests (`ci.yml`)

- Branch protection requires one check, `CI OK`. It accepts a skipped job only where `bin/changed` proved that the
  change cannot reach it. A push to `main` is judged by its own diff in the same way.
- **JRuby and TruffleRuby run the unit tests that name what changed** (`bin/changed --pull-request`). The unit suite takes
  them ten times as long as CRuby (28 and 15 minutes of work, 2026-12-24), and few of its tests load a file of one
  battery, of the Rails integration or of database isolation. For a file that every run loads (`changed_map_test.rb`
  finds out which), a Gemfile or anything new, they run all; for what the tests of one directory share, those tests and
  the ones that load it. Every push to `main` runs all, and so does a release before it is published. Both CRubies
  always run all, so only what differs between the engines can wait for `main`. Our own scripts are tested on CRuby
  alone.
- **A release also runs on Ruby 3.3 and 3.4** (`bin/changed --all`). 1.1.0 went out with a hang that only 3.3 has, and
  that the canary found three days later.
- **A change of nothing but `VERSION`**, as a pull request and on `main`, runs the unit tests and the package. `release.yml` runs all of CI
  on the merged commit before it publishes.
- Every job should finish within 3 minutes. Of the last twenty runs, those that ran everything took 270 to 330 s, and
  the last to end was a part of JRuby's or TruffleRuby's tests or the databases (2026-12-24). So there are six parts
  now in place of four, three in place of two, and Redis has a job of its own. More jobs do not queue: all start
  within half a minute, also when there are 35. The rules that keep it so:
  - **Tests that start processes say `parallelize_me!`.** Most of ours do nothing but start a Ruby and read its output,
    so they can share a process. On CRuby that changes nothing; JRuby and TruffleRuby run every other class alone, one
    test after another, and a start takes them seconds.
  - **Long suites are shared among machines** with fast_rspec's own `FAST_RSPEC_PARTITION=1/3`: the unit tests on JRuby
    and TruffleRuby, and the command-line comparison, which starts three processes per test. A new file is in some
    part without anyone listing it; `changed_test.rb` and `ci_workflow_test.rb` check that no part is missing. Every
    part works out the whole plan and prints its checksum; the parts of one Ruby must print the same one.
  - **`.fast_rspec_timings` makes the parts equal in work.** Without it the four of JRuby had 237 to 591 s of it. It is
    in the repository, so all go by the same. What is left is the machines: the same part took 177 to 254 s in seven
    runs. JRuby's proportions are in it, as it takes the longest. After many new tests, or when a part says that it was
    much more work than planned, make it anew from a run on `main`, whose JRuby jobs keep their logs for two weeks:

    ```sh
    gh run download RUN_ID --pattern 'timings-*' --dir tmp/timings
    cd apps/fast-rspec && RBENV_VERSION=4.0.10 bundle exec exe/fast_rspec timings ../../tmp/timings/*/*.log
    ```
  - **The tests of database isolation run in three parts side by side** on one machine, each with a PostgreSQL and a
    MySQL server of its own. One after another they took 170 to 240 s and left three of its four cores idle.
  - No runtime log is restored for CRuby. With four workers the better order it allows saved less than a second of
    simulated time, about what restoring and saving it costs. The big classes are cut up without it.
  - **Test processes start without Bundler** (`test/test_helper.rb`). Loading it took a third more CPU time in each on
    CRuby and more than twice as much on JRuby (22.6 s against 10.3 s for one `rspec`, on a busy machine, 2026-12-22).
  - **JRuby's class archive is made from a test run**, not from the `ruby --version` that happens to come first. One
    `rspec` start then takes 8.6 s of CPU time instead of 9.9 s (mean of three on a busy machine, 2026-12-22).
  - **TruffleRuby compiles on one thread.** By default the compiler takes every core for processes that are gone before
    it pays off: 2.1 s of CPU time for one `rspec` instead of 5.2 s, and 72 s instead of 103 s for tests that stay in
    one process.
  - **Oracles keep their checkout, bundle and lockfile** in a cache until the pin, the Gemfile or our Ruby changes.
    Those that take seconds share one job: setting up a machine takes longer than most of them.
  - **simplecov 1.x's suite is shared between two machines** (`ORACLE_PART=1/2`). Its sandbox specs start hundreds of
    projects with `bundle exec`, some 1200 s of CPU time that cannot be saved without changing them. Each file is a
    process; the largest go first and are dealt out in turn. `.floor` has a line for each part, so a part that loses
    examples fails by itself, and `changed_test.rb` checks that `bin/changed` names as many parts as there are lines.
- An oracle fails if a suite passes fewer examples than its floor, and also if one gets no result at all, whatever the
  others did: a crash may hide lost examples. A suite that cannot run needs a reason in its `skip.txt`.
- WebMock's suite makes real requests to a status service. Its default host is gone, so CI starts the service that
  WebMock's own CI uses. Any failure beyond the known ones (`KNOWN_FAILURES` in the suite's `run`) then fails the job,
  above the floor too.
- **A job that fails says why in its summary**, on the page of the run: the tests that failed and the commands that
  repeat them in a checkout. `bin/summarize` runs the command of the job for that, and changes neither what it prints
  nor its exit status. The summary of a green job names the tests that failed at first and passed alone.
- **The release** builds the gem before it installs any dependency, signs it in a job that cannot publish, and publishes
  in one that runs nobody else's code.
- Actions are pinned to commits, moved by Dependabot two weeks after a release. Jobs get a read-only token, and no
  checkout leaves it in the working copy. `actionlint` checks the workflows in the lint job.

## Locally

- `bin/setup` on a fresh clone: Ruby, the bundle inside `tmp/bundle`, the pre-commit hook unless the clone has hooks
  of its own. It lints the Ruby files of the commit. `bin/dev` is `bin/setup` and then the unit tests.
- `bin/check --help` lists the commands. All of them work from any directory and find the Ruby themselves. A plain
  `bundle exec` does not where rbenv has 4.0.10 and no alias `4.0`: put `RBENV_VERSION=4.0.10` in front.
- `bin/check` runs its stages side by side and shows the output of those that fail, with the command to repeat each:
  `bin/check smoke` is that stage alone, `bin/check lint FILE…` RuboCop on these files.
  Every minute it says what is still running, and the last line of that.
  `bin/check fast` is lint and the unit tests that name what changed (all of them when every run loads it),
  `bin/check full` adds the oracles, the demo apps, the command-line comparison and the integration suites. Another
  Ruby and `actionlint` are left to CI. What `fast` cannot see: a test that breaks without naming what changed.
- **Where several people or agents share a checkout**, `bin/check` and `bin/check fast` judge everybody's changes. Each
  runs `bin/test` and `bin/check lint` on files by name, and one of them `bin/check` at the end.
- **A run costs time and nothing else** (`bin/support/limits.sh`, for `bin/test`, `bin/check`, `bin/integration` and
  `bin/rake`): it has a lower priority than your editor, goes first when memory runs out, and, where systemd has a
  session, can take four fifths of the free memory at most. A test that runs away ends its own worker, and the run names
  it. `systemctl --user status 'fast_rspec-*'` shows what a run uses. `FAST_RSPEC_DEV_LIMITS=off` goes without.
- `bin/rake test` gives the unit suite a temporary directory of its own and fails if anything is left in it: that is
  either a test that forgets to clean up or a clean-up hook of ours that did not run.
- `bin/integration` runs the integration suites as CI does, or one of them: `databases` (PostgreSQL, MySQL, MariaDB),
  `redis` (with Dragonfly and memcached), `rails-8.1`, `rails-7.2`. The first two start their servers in Docker, on free
  ports, and remove them at the end; `bin/stop` removes what killed runs left, containers and processes, and leaves
  alone what is still running. One file: `bin/integration databases -- test/integration/isolation/clones_test.rb`.
  With servers of your own: `test/integration/isolation/run`, which takes them from `FAST_RSPEC_TEST_POSTGRES_URL`,
  `FAST_RSPEC_TEST_MYSQL_URL`, `FAST_RSPEC_TEST_REDIS_URL`, `FAST_RSPEC_TEST_OLD_REDIS_URL` (6.2), `FAST_RSPEC_TEST_DRAGONFLY_URL` and `FAST_RSPEC_TEST_MEMCACHED_SERVER`, and skips the tests of
  those that are not set.
- A part that failed in CI: `bin/test --partition 2/6`, with the numbers of its job.
- JRuby and TruffleRuby: `RBENV_VERSION=jruby-10.1.3.1 bin/setup`, then `bin/test` with the same variable.
- On JRuby the tests that run a `ruby` command do so in a second Ruby within the same JVM (`test/unit/support/ruby_command.rb`): 1.5 s of CPU instead of 10.

## Look ahead (`canary.yml`, monthly)

Ruby head, 3.3 and 3.4; Rails' main branch; the suites of RSpec's 3.13 branch and Minitest's main branch, held to the
floors of the pinned ones; and the pinned suites of Minitest, expectations and mocks on JRuby and TruffleRuby, held to
`.floor.jruby` and `.floor.truffleruby`. It never blocks a pull request.

## Releases (`release.yml`)

Merging a change of `version.rb` releases it: all of CI runs on that commit whatever it changed, the gem is built and
smoke-tested, signed with a Sigstore attestation and pushed through RubyGems' trusted publishing. The tag and the GitHub
release come last, and only if RubyGems serves byte for byte what the commit builds. Each step first looks at what
exists, so a failed run can be repeated from any point.
