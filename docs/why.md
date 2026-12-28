# Why one gem, and what makes it fast

fast_rspec is distilled from the tools that Ruby projects test with, and from the best test runners of other languages. This page says which idea comes from where, what we measured, and what we tried and threw away. We take ideas and public behaviour, never code: everything here is our own implementation, judged by the [upstream projects' own test suites](compat.md).

## Why all in one

A usual Rails app has some ten test gems, a directory of support files that connects them, and a parallel runner on top. Each gem is good at its own job. What costs you is what lies between them:

- **Running in parallel concerns every one of them.** Two workers write the same VCR cassette. Coverage has to be merged. A browser test needs a server port of its own, and WebMock has to allow it. DatabaseCleaner must not empty the database of a neighbour. Faker has to give the same values for a seed, whichever worker asks. No single gem can solve that, so each application solves it again, in its support files. Here it is solved once, and tested together.
- **Loading is work, too.** Each gem brings its own dependencies and loads all it has. One gem can load a part when a test first needs it. For five trivial examples RSpec takes 0.54 s, and fast_rspec 0.21 s ([benchmarks](benchmarks.md#fast_rspec-against-upstream)).
- **One version to update**, with no other gem behind it: zero runtime dependencies.

What speaks against it: it is a lot of code from one source, and it has to follow what upstream changes. So it is a drop-in: your tests stay as they are, every part has an [off switch](usage.md), and [going back](migrating.md) is a change of the Gemfile. Gems that are fine as they are stay in your Gemfile: Capybara, Cuprite, Devise and shoulda are only set up for you.

## Whose ideas these are

| Idea | From | What we made of it |
|---|---|---|
| Load the application once, then fork | [test-queue](https://github.com/tmm1/test-queue), [flatware](https://github.com/briandunn/flatware), Rails | also the test files are loaded once. Workers share that memory, and connections are closed before |
| Workers fetch the next piece of work, instead of getting a fixed share | [test-queue](https://github.com/tmm1/test-queue), [pytest-xdist](https://github.com/pytest-dev/pytest-xdist) | one short message for each class or group, not for each test |
| A log of how long everything took | [parallel_tests](https://github.com/grosser/parallel_tests), [knapsack](https://github.com/KnapsackPro/knapsack) | always on, without a setting. It can be committed, so that CI machines get equal parts |
| One reporter that sees a single run | [turbo_tests](https://github.com/serpapi/turbo_tests) | output, formatters and exit codes are those of a serial run, in the same order |
| What failed last runs first; small runs stay in one process | [Jest](https://jestjs.io) | decided by measured time, not by the number of tests |
| Some tests run alone, after the others | [ExUnit](https://hexdocs.pm/ex_unit) | `exclusive: true` |
| A database belongs to one owner, also when other threads use it | [Ecto's SQL sandbox](https://hexdocs.pm/ecto_sql/Ecto.Adapters.SQL.Sandbox.html) | on JRuby and TruffleRuby, where workers are threads |
| A database for each worker | parallel_tests, Rails | copied from the test database, rows included, instead of loading the schema again; kept until something changes. Redis keys, caches, uploads and ports are divided as well |
| A failure comes with the command that repeats it | [ci-queue](https://github.com/Shopify/ci-queue) | it replays what that worker had run before, in the same order |
| Run only what a change can affect | [Mix](https://hexdocs.pm/mix/Mix.Tasks.Test.html) `--stale`, [Crystalball](https://github.com/toptal/crystalball) | [`--changed`](changed.md): goes by the content of files and by the methods that a test has called, and runs more when in doubt |
| `TEST_ENV_NUMBER`, `parallelize_setup`, `after_parallel_fork` | parallel_tests, Rails, [minitest-parallel_fork](https://github.com/jeremyevans/minitest-parallel_fork) | what a project has written for these goes on working |

And above all RSpec, Minitest, WebMock, VCR, Faker, factory_bot, DatabaseCleaner and SimpleCov, whose interfaces are so good that we did not want to change a word of them.

## What made it fast

1. **All cores, and none of them idle.** A long class starts early and is divided if it alone would hold up the run. A worker that is done gets more at once. On 8 cores, 64 files of CPU-bound tests take 2.2 s instead of 14.5.
2. **Less work for each test.** What an example might need, such as its metadata, its descriptions or a message about a failure, is made when somebody asks for it. 10,000 trivial RSpec examples take 1.0 s in one process instead of 3.2.
3. **Little talk between processes.** Numbers instead of names, and one packed message for all tests of a class that just passed.
4. **Only as many workers as pay.** Two quick tests are done before a second worker would be ready. The log knows what a worker costs in your project, and what the tests are worth.
5. **Databases are copied, not built.** PostgreSQL copies a whole database by its files, SQLite is a file. If nothing has changed, the copy of the last run is used again.
6. **Memory stays shared.** One garbage collection before the fork keeps workers from copying the application's memory for themselves: 7 MB instead of 60 for each, with a heap of 800,000 objects.

All numbers with machine, versions and commands: [`benchmarks.md`](benchmarks.md) and [`idea/08-performance.md`](idea/08-performance.md).

## What we tried and left out

These sounded right, and measuring said no:

- **Longest tests first, for all of them.** 4 to 6 % shorter in simulations. But many suites pass only in an order close to their own, so only those that would hold up the end go ahead.
- **`Process.warmup` before the fork.** Better for memory than one garbage collection. It also moves objects, and old C extensions crashed on it. Found with Jekyll's suite, and taken out in 1.2.0.
- **YJIT in every worker.** Each compiles for itself: a suite of 3 s of CPU took 10. It pays for long suites, so the choice is yours.
- **Switching off garbage collection while tests run.** It cost 3 % more CPU, and one long test could take all memory.
- **More and smaller pieces of long classes.** 1 % in simulations, and each cut is a risk for tests that know each other.
- **Running failed tests again until they pass.** It hides defects. Here a failure in a parallel run gets one more try, alone, and the report names what passed only then. `FAST_RSPEC_CONFIRM=0` leaves out even that.

## Where it does not help

- A suite that waits for one long test takes as long as that test.
- Where a good parallel runner is in place already, the gain is smaller, or there is none: see [our own projects](benchmarks.md#our-own-public-projects), one of which is a tenth slower here.
- Thousands of tiny tests are quickest in one process. Minitest is lean already: 1.1 to 2 times as fast there.

More for those who want to work on it: [the comparison of all these tools](idea/prior-art.md), [the runner](idea/03-runner.md), [isolation](idea/07-isolation.md) and [everything that was measured](idea/08-performance.md).
