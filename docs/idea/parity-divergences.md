# ⚖️ Parity divergences

Intentional, documented differences from upstream behavior. Every row needs a reason and an oracle test name. Goal: keep this near empty.

| Area | Upstream | FastRspec | Why | Test |
|---|---|---|---|---|
| Runner | One process, files in order | Idle workers take the next file; which worker runs a file depends on timing. A worker never runs one before another that a serial run has before it, but a file that needs what an earlier one left behind may not find it | Balancing by speed. The order inside a file and the random values of forked workers follow the seed (for threads, see below), and a failure prints the command that repeats its worker's sequence (`FAST_RSPEC_SEQUENCE`: its units, in its order, with its seeds) | `runner/pool_test.rb` |
| Runner | `before(:suite)` runs once | Once per forked worker | Each process needs what it sets up. With threads it runs once | `rspec_core/parallel_test.rb` |
| Runner | Tests may read the terminal | A forked worker's stdin is `/dev/null` instead of a terminal | Several workers cannot share a prompt. Serial runs keep it | `runner/fork_pool_test.rb` |
| faker | Private helper `titleize` on `Faker::Base` | Not there | Nothing in faker calls it | oracle: 1 failure |
| factory_bot | A sequence over an Enumerator, drawn from several threads, raises `FiberError` | An enumerator not yet started when the sequence got it is replayed in each drawing thread; one advanced beforehand still raises `FiberError` off its own thread | Threads cannot share a fiber. Replay runs the enumerator's side effects again, and the first draw after a thread switch costs its position | `factory_bot/sequence_test.rb` |
| faker | `Faker::Config.random` set by the suite is one generator | Each worker thread gets a copy in its current state; on TruffleRuby, whose copies share state, `Random.new` of one draw from it plus the worker id | Threads must not share a generator, and values stay reproducible per worker | `faker/wiring_test.rb` |
| rspec-rails | Every group and example asks `RSpec::Core::Metadata.relative_path` for its file, so specs can stub that private method | Asked once per file | It would cost every group and example a regular expression search | oracle: 10 failures |
| vcr | Internals its specs reach into | Different internals | The specs stub private methods | oracle: 7 failures |
| simplecov | 0.22 and 1.x disagree on output and defaults | One implementation takes the names of both and does as 1.x does: see [below](#simplecov-022-and-webmock-3) | The bundle has no upstream simplecov whose version could tell, and a new project gets 1.x | oracle `simplecov-1`; 33 failures of `simplecov` are specs of what 1.x changed or keeps elsewhere, 1 opens `"|command"`, which Ruby 4.0 removed |
| simplecov | The `simplecov` command, `SimpleCov::Production`, `track_tests` | Not there; `track_tests` and `production_coverage` warn and the run goes on | The command and production coverage are no part of a test run; tests per line would cost every test a look at all counters | `simplecov/unusual_runs_test.rb`, `test/oracles/simplecov-1/left_out.txt` |
| simplecov | `index.html` is a page of upstream's | A page of ours; `coverage.json` beside it is upstream's format | Zero runtime dependencies, and no copy of upstream's assets | `simplecov/lifecycle_test.rb` |
| simplecov | Works out the branches of a file nothing loads by itself, and numbers some its own way | Has Ruby list them, with Ruby's numbers | A report merged from processes of which only some load the file must have each branch once | `simplecov/unusual_runs_test.rb`; oracle `simplecov-1`: 42 failures |
| simplecov | 1.x's suite has a spec for most private methods | Those methods are not there | They are how upstream does it, not what a project meets | oracle `simplecov-1`: about 640 failures; whole files of such specs are in its `left_out.txt` |
| webmock | Some 160 specs ask httpstat.us | Same | It no longer answers, for upstream's own code either. With a status service in its place, as in CI, they pass | oracle |
| webmock | 3.x and 6 disagree | As 6 does: see [below](#simplecov-022-and-webmock-3) | As for simplecov | oracles `webmock-6` and `webmock` |
| webmock | Failure messages come from hashdiff | From a comparison of our own, the same text but for lists where `null` and `false` trade places: those are shown whole | Zero runtime dependencies | oracle `webmock-6`: 2 failures |
| Runner | Everything in one process | `after(:suite)` in a forked worker sees only what that worker did; `exit 3`, `raise Interrupt` or another exception that RSpec lets through in an example ends the run with 1; a failing parallel run also prints the command that repeats it, with a hint on what to look for | Workers are processes. A serial run (`FAST_RSPEC_WORKERS=1`) behaves as upstream | `rspec_core/parallel_test.rb` |
| minitest 6 | `minitest/autorun` no longer loads `minitest/mock`; it is in the minitest-mock gem | It loads ours, as under 5 | A bundle that moves from 5 to 6 would lose `Object#stub`. One method more surprises less than one missing; mocha, rr and flexmock work beside it | `minitest/compat_test.rb`; oracle `minitest-6`: 1 failure, a spec that lists every `must_*` and meets the mock's `must_verify` |
| Runner | What fails has failed | In a parallel run it runs once more, with its class or top-level group, alone and after all others, and has failed if it fails again. The run names what passed only then, on stderr if stdout is for machines. So a failure that needs what an earlier file left behind passes, as may one that is a matter of chance, where a serial run fails; and a test with a lasting effect, on a file say, has it twice. `FAST_RSPEC_CONFIRM=0` switches it off, serial runs do not have it | Files that share a directory or a port are green on upstream, and have to be here. See [03-runner.md](03-runner.md#a-failure-runs-again-alone) | `runner/verdicts_test.rb`, `rspec_core/confirmation_test.rb`, `minitest/confirmation_test.rb` |
| Runner | RSpec shows each result as it comes | In a parallel run whose report would wait more than 10 s for units that run again, those come last in dots, documentation and HTML, their groups once more. Lists at the end, JSON and JUnit are in serial order | The run would look as if it hung | `rspec_core/confirmation_test.rb` |
| Runner | Minitest reports classes in the order it runs them | A parallel run reports each class when it has finished; the list of failures at the end is in serial order | Waiting for the ones before it would hold back what is known. `FAST_RSPEC_WORKERS=1` behaves as upstream | `test/integration/command_line/minitest_test.rb`, `minitest/confirmation_test.rb` |
| Runner | Each process of `parallel_rspec`, `turbo_tests` or `parallel_test` is an ordinary run; `parallelize` in it starts workers | One worker where `PARALLEL_TEST_GROUPS` is set or `TEST_ENV_NUMBER` is empty or a number, also under `parallelize`, unless `FAST_RSPEC_WORKERS` says otherwise | The tool started a process per core and numbered the databases. Workers would take the numbers of the other processes | `configuration_test.rb`, `test/integration/rails/rails_test_command_test.rb` |
| Runner | Everything in one process | The same, however many workers were asked for, while test-prof's profilers or Knapsack's report are on | They add up in memory what they report at the end | `rspec_core/third_party_test.rb`, `minitest/third_party_test.rb` |
| Runner, threads | `rand` follows the seed | Faker's values do, plain `rand` and `Kernel.srand` are shared by all threads | Ruby has one default generator per process | `rspec_core/parallel_test.rb` |
| Runner | `--fail-fast` runs nothing after the failure that meets the limit | Within a unit, the same on forked workers. Units other workers already started, and any later unit on the thread pool, still run; their results are not reported | Workers run at the same time. `FAST_RSPEC_WORKERS=1` behaves as upstream | `rspec_core/parallel_test.rb` |
| Bundler.require | `defined?(WebMock)`, `defined?(VCR)`, `defined?(Faker)` are true | nil until something requires or mentions them | A project that never uses them must not find them there. `require` them where it matters | `upstream_conflict_test.rb` |
| rspec-rails | Controller specs without `render_views` swap the controller class's `view_paths` for the example | Only the controller instance gets an empty-template lookup context; the class's `view_paths` stay as they are | Examples may share the class across threads | `test/integration/rails/rspec_rails_test.rb` |
| webmock | `WebMock::Util::URITemplate` is Addressable's | Our own template matcher; where Addressable gives a second exploded variable of a `;` expression `{}`, ours gives nil | Zero runtime dependencies | `webmock/uri_template_test.rb` |
| rspec-core | With several formatters, each repeats a failure's `Shared Example Group: …` lines once more for every one that printed it before | Each prints them once | Upstream appends to a list it keeps; no tool can depend on the repetition | `rspec_core/formatters_test.rb` |
| rspec-core | Backtraces show the frames of webmock and the other test gems | Those of our batteries are left out, as rspec's own are; `-b` shows them | They are part of the framework here, and point nobody to a mistake | `rspec_core/filters_test.rb` |
| Rails generators | rspec-rails writes specs from the first `rails generate` | Only once there is a `spec/` directory or `.rspec` | A Minitest app must keep getting tests | `test/integration/rails` |

## simplecov 0.22 and webmock 3

What a project notices that comes from the older major. Everything it calls still works.

**simplecov 0.22**

- Old settings (`add_filter`, `add_group`, `track_files`, `minimum_coverage_by_file`, `nocov_token`,
  `# :nocov:` comments) print a deprecation warning that names the new one.
- Totals can move, so check `minimum_coverage` once: test files are left out of the report, files that never loaded
  are counted by reading their source, a line that only one of two merged results calls code counts as code,
  `add_filter 'lib'` leaves out the directory `lib` but not `mylib`, and a pattern
  such as `%r{/models/}` no longer meets a directory at the top level.
- The summary goes to stderr, in 1.x's words. `coverage.json` has 1.3's schema, with relative paths. Empty groups are
  not listed. `project_filename` has no slash in front.
- Contradictory settings raise `SimpleCov::ConfigurationError`.

**webmock 3**

- A header declared with a string is that header: `'content_type' => ..` is no `Content-Type`. Symbols still are.
- `with(body: { .. })` matches a JSON body only if the request says it is JSON.
- `to_return` without anything, and `to_raise(:timeout)`, raise `ArgumentError`.
- Net::HTTP unpacks a stubbed body with `Content-Encoding: gzip`, as it does a real one.
- `webmock/rspec` turns WebMock on when it is required, not before the first example.
- `Curl::Multi` is intercepted. `Set-Cookie` values keep their order.
- Failure messages read differently.
