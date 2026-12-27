# fast_rspec on CI

One machine already runs a suite on all of its cores. If that is not enough, several machines can share it: with `FAST_RSPEC_PARTITION=2/4` a machine runs the second of four parts. `rspec`, `fast_rspec`, `bin/rails test` and `rake test` all understand it, and `fast_rspec --partition 2/4` is the same. Every test is in exactly one part, whatever the seed and the number of cores, and a part with a failure fails. Test classes and top-level groups stay whole unless one is [too long for a machine](#long-classes-and-groups).

- On one machine: [keep what a run has learned](#keep-what-a-run-has-learned) · [failures on the page of a GitHub run](#failures-on-the-page-of-a-github-run)
- On several: [GitHub Actions](#several-machines-on-github-actions) · [GitLab CI, CircleCI, Buildkite and others](#gitlab-ci-circleci-buildkite-and-others) · [timings](#timings) · [one plan](#one-plan) · [coverage](#coverage) · [how many machines](#how-many-machines) · [long classes and groups](#long-classes-and-groups)

## Keep what a run has learned

This is for one machine that runs the whole suite. Each run writes down how long everything took and which tests got in each other's way, in `tmp/fast_rspec/`. A CI job starts without that, so every run is like the first one. One step keeps it, here on GitHub Actions, in front of the tests:

```yaml
      - uses: actions/cache@v6
        with:
          path: tmp/fast_rspec # in a gem without a tmp/, ~/.cache/fast_rspec
          key: fast_rspec-${{ github.run_id }}-${{ github.run_attempt }}
          restore-keys: fast_rspec-
      - run: bundle exec fast_rspec
```

No two runs have the same key, as GitHub never changes what it has saved under one. `restore-keys` then finds the latest log, of this branch or else of the main one. It is saved when the job is green. With several jobs in the workflow, by Ruby version say, put what tells them apart in front of the number in both lines: `fast_rspec-${{ matrix.ruby }}-`.

What it is good for:

- **The run ends sooner.** Test files that take long go first, and are divided, so nobody waits for one at the end.
- **Tests that clash stay apart.** What failed beside others and passed alone runs alone from the start the next times, instead of failing first.

Elsewhere it is the same directory in the cache of your CI system. The log is an aid only: a job without it, or with an old one, runs the same tests. Machines that share a suite do not go by it, but by [timings in the repository](#timings).

## Several machines on GitHub Actions

```yaml
name: Tests
on: [push, pull_request]
jobs:
  test:
    name: Tests ${{ matrix.part }}
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        part: [1/4, 2/4, 3/4, 4/4]
    env:
      FAST_RSPEC_PARTITION: ${{ matrix.part }}
    steps:
      - uses: actions/checkout@v7
      - uses: ruby/setup-ruby@v1
        with: { bundler-cache: true }
      - run: bundle exec fast_rspec

  # The one check to require in the branch protection, however many parts there are.
  tests:
    name: Tests
    needs: test
    if: always()
    runs-on: ubuntu-latest
    steps:
      - run: test "${{ needs.test.result }}" = success
```

The list has to name all parts: if you make it five, write `[1/5, 2/5, 3/5, 4/5, 5/5]`. A Rails app needs its database service and `bin/rails db:test:prepare` before the tests, as it does without parts.

## GitLab CI, CircleCI, Buildkite and others

They number the copies of a job, and `auto` goes by these numbers. So the number of machines is in one place only.

```yaml
# .gitlab-ci.yml
test:
  image: ruby:3.4
  parallel: 4
  variables:
    FAST_RSPEC_PARTITION: auto
  script:
    - bundle install
    - bundle exec fast_rspec
```

```yaml
# .circleci/config.yml
version: 2.1
jobs:
  test:
    docker:
      - image: cimg/ruby:3.4
    parallelism: 4
    environment:
      FAST_RSPEC_PARTITION: auto
    steps:
      - checkout
      - run: bundle install
      - run: bundle exec fast_rspec
workflows:
  tests:
    jobs: [test]
```

```yaml
# .buildkite/pipeline.yml
steps:
  - label: Tests
    command: bundle install && bundle exec fast_rspec
    parallelism: 4
    env:
      FAST_RSPEC_PARTITION: auto
```

`auto` also works on Semaphore (`parallelism`), Azure Pipelines (`strategy: parallel`), Bitbucket (`parallel` steps) and Heroku CI. Where a job has no number, the run ends with an error that says what to do instead. A matrix over something else, such as Ruby versions with GitLab's `parallel: matrix`, numbers its jobs as well: name the parts yourself there.

## Timings

Without timings the parts have the same number of tests, not the same amount of work. In a [simulation](idea/03-runner.md#partitions) with the times of eleven real suites, the slowest of four parts had 1.7 times its fair share that way, and 1.1 times with timings. `fast_rspec timings` writes them to `.fast_rspec_timings`; commit that file.

```bash
bundle exec fast_rspec            # the whole suite, once, on any machine
bundle exec fast_rspec timings
git add .fast_rspec_timings
```

If no machine ever runs the whole suite, make them from the parts. Each leaves what it has measured in `tmp/fast_rspec/`, if there is a `tmp/`: a gem without one needs a `mkdir tmp` before the tests. On GitHub Actions add this step to the job above:

```yaml
      - uses: actions/upload-artifact@v7
        with:
          name: timings-${{ strategy.job-index }}
          path: tmp/fast_rspec/partition-*.log
```

```bash
gh run download RUN_ID --pattern 'timings-*' --dir tmp/timings
bundle exec fast_rspec timings tmp/timings/*/*.log
```

Give it the logs of one run, all of them: a class that several parts have divided is the sum of what they measured.

- A suite that runs in one process, as with `parallelize(workers: 1)` or `FAST_RSPEC_WORKERS=1`, keeps no log of a normal run. For that one, `fast_rspec --partition 1/1` measures all of it, and `fast_rspec timings tmp/fast_rspec/partition-1-of-1.log` does the rest.
- **What it holds:** one line for each test class or top-level group, and the slow tests of the few longest, by which these are divided.
- **Nothing else counts for who runs what.** A log in `tmp/` may be on one of the machines only, from a cache say, and then some tests would run on none. If you do not want to commit the file, have a job before the tests hand the same one to all parts.
- **When to do it again:** when a part says that it was much more work than planned. New files need nothing: until then they count as much as others in their directory.
- **On which machine:** any. If it is twice as fast as the last one, nothing changes, as only proportions matter. A line changes when its class takes a quarter more or less of the suite's time than before, so there are few diffs and few merge conflicts.
- A new checkout, on CI or on a laptop, plans its first run by this file, too.

## One plan

The machines cannot talk to each other, so each works out the whole plan and takes its part. The first lines of every part name the plan, as in `(plan 7dba1544, the same for every partition)`. If two parts name different ones, some tests have run twice and others not at all. `fast_rspec timings` refuses the logs of such parts, so a job that gets the logs of all parts, as above, and runs it finds this out by itself.

It happens where the machines do not have the same tests in the same order:

- a loop over a directory without a `sort`, such as `Dir.children('fixtures').each { |file| it("reads #{file}") { … } }`, as every file system has an order of its own;
- files that only one of them has, or tests that are only defined under some condition;
- names with a random number or the time in them;
- another `.fast_rspec_timings`, or another commit.

The order in which the files are loaded, the directory of the project and `describe SomeClass.new` do no harm.

## Failures on the page of a GitHub run

Nobody has to look for a failure in the log of a job. Two lines after the tests:

```yaml
      - run: bundle exec fast_rspec # or rspec, bin/rails test, rake test: whatever runs your tests
      - run: bundle exec fast_rspec report --github
        if: always()
```

What the tests print stays as it is. The second step starts none, and goes by what the run has left:

- **in the summary of the job** each failed test with its message, and the commands that repeat them in a checkout; which test classes and groups failed and [passed when they ran again, alone](usage.md#tests-that-get-in-each-others-way), and what to do about them; and [what holds up the run](report.md), if it could be shorter by a second and a tenth;
- **at the line in the pull request** an error for each failed test, and a warning for each group that passed only alone. GitHub shows ten of each for a step.

A run in which nothing of that happened gets no summary. Where several machines divide the suite, each job has a summary of its own. The step is green even if tests have failed: the one before it is red already. For other CI systems there is [`report --json`](report.md#--json).

Like the log, this needs a place: in a gem without a `tmp/` it is the user's cache directory, which is fine for two steps of one job.

## Coverage

Each part reports the coverage of its own tests. SimpleCov puts them together in one more job. A `minimum_coverage` belongs there, and out of the test helper, as no part reaches it alone.

```yaml
      # in the job `test`, after the tests
      - uses: actions/upload-artifact@v7
        with:
          name: coverage-${{ strategy.job-index }}
          path: coverage/.resultset.json
          include-hidden-files: true

  coverage:
    needs: test
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: ruby/setup-ruby@v1
        with: { bundler-cache: true }
      - uses: actions/download-artifact@v8
        with: { pattern: coverage-*, path: parts }
      - run: bundle exec ruby collate.rb

  # In place of the job of this name above, or coverage that is too low would not keep anybody from merging.
  # If a part fails, `coverage` is skipped, and that is no success either.
  tests:
    name: Tests
    needs: coverage
    if: always()
    runs-on: ubuntu-latest
    steps:
      - run: test "${{ needs.coverage.result }}" = success
```

```ruby
# collate.rb
require 'simplecov'

SimpleCov.collate Dir['parts/*/.resultset.json'], 'rails' do # without 'rails' in a gem
  minimum_coverage 90
end
```

The results name files by their full path, so the project has to be in the same directory in all jobs, which it is on hosted runners.

## How many machines

Every machine has to check out, install, boot the app and set up a database before its first test. If that takes 1 minute and the tests take 12 on one machine, two machines need 7 minutes, four need 4, and eight 2.5. But eight machines cost 20 machine minutes, and two cost 14. So go on while a part's tests take clearly longer than the start, and prefer machines with more cores, which pay for the start only once.

## Long classes and groups

A test class or top-level group that alone would be more work than a machine's share is divided among machines, by the time that its tests take. That needs no setting, but only happens where the tests can do without each other, by the same rules as for the workers of one machine:

- **Minitest:** classes with `parallelize_me!` or in a Rails suite that calls `parallelize`, and any with 50 tests or more. Not those with a fixed order or their own way to run. In a Rails suite that does not call `parallelize`, that is all of them: each class stays whole.
- **RSpec:** nested groups, and with `--order random` single examples too. A group with `before(:context)` or `after(:context)` stays whole.

What is set up once for the class is then set up on each of the machines. No part can be shorter than the longest class that has to stay whole, or the longest single test: `fast_rspec timings` names the class or group that takes the most.
