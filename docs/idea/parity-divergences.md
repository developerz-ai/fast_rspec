# ⚖️ Parity divergences

Intentional, documented differences from upstream behavior. Every row needs a reason and an oracle test name. Goal: keep this near empty.

| Area | Upstream | FastRspec | Why | Test |
|---|---|---|---|---|
| Runner | One process, files in order | Idle workers take the next file; which worker runs a file depends on timing. A worker never runs one before another that a serial run has before it, but a file that needs what an earlier one left behind may not find it | Balancing by speed. The order inside a file and the random values of forked workers follow the seed (for threads, see below), and a failure prints the command that repeats its worker's sequence (`FAST_RSPEC_SEQUENCE`: its units, in its order, with its seeds) | `runner/pool_test.rb` |
| Runner | `before(:suite)` runs once | Once per forked worker | Each process needs what it sets up. With threads it runs once | `rspec_core/parallel_test.rb` |
| Runner | Tests may read the terminal | A forked worker's stdin is `/dev/null` instead of a terminal | Several workers cannot share a prompt. Serial runs keep it | `runner/fork_pool_test.rb` |
| Runner | Formatters get the exception itself | In a parallel run they get one rebuilt from what the worker sent: `backtrace_locations` is nil, `receiver` is known only if it is a plain value, `detailed_message` is never highlighted, `args`, `result` and `tag` are nil, and `example_group_instance` is nil in `example_started` | The objects stay in the worker's process; `FAST_RSPEC_WORKERS=1` behaves as upstream | `rspec_core/transferred_failures_test.rb` |
| faker | Private helper `titleize` on `Faker::Base` | Not there | Nothing in faker calls it | oracle: 1 failure |
| factory_bot | A sequence over an Enumerator, drawn from several threads, raises `FiberError` | An enumerator not yet started when the sequence got it is replayed in each drawing thread; one advanced beforehand still raises `FiberError` off its own thread | Threads cannot share a fiber. Replay runs the enumerator's side effects again, and the first draw after a thread switch costs its position | `factory_bot/sequence_test.rb` |
| faker | `Faker::Config.random` set by the suite is one generator | Each worker thread gets a copy in its current state; on TruffleRuby, whose copies share state, `Random.new` of one draw from it plus the worker id | Threads must not share a generator, and values stay reproducible per worker | `faker/wiring_test.rb` |
| faker | In Rails, with `gem 'faker', require: false` and a `require 'faker'` after the boot, faker's locale files win over the app's | The app's win, as with a plain `gem 'faker'` | With ours, faker loads when it is first needed, so the order of loading says nothing about what the app wants. A `require 'faker'` stands in the helpers of projects with a plain `gem 'faker'` too, where the app's files win, and once the line is out of the Gemfile nothing tells the two apart | `test/integration/rails/faker_test.rb` |
| rspec-rails | Every group and example asks `RSpec::Core::Metadata.relative_path` for its file, so specs can stub that private method | Asked once per file | It would cost every group and example a regular expression search | oracle: 10 failures |
| vcr | Internals its specs reach into | Different internals | The specs stub private methods | oracle: 7 failures |
| simplecov | 0.22 and 1.x disagree on output and defaults | One implementation takes the names of both and does as 1.x does: see [below](#simplecov-022-and-webmock-3) | The bundle has no upstream simplecov whose version could tell, and a new project gets 1.x | oracle `simplecov-1`; the 33 failures of `simplecov` are [listed below](#the-33-failures-of-simplecov-022s-suite) |
| simplecov | Bundler.require loads the gem, which reads `.simplecov`: a `SimpleCov.start` there is all that some projects have | Nothing reads the file until something requires or mentions SimpleCov, so such a project gets no report. `require 'simplecov'` in the first line of the test helper brings it back; `fast_rspec doctor` asks for it | As for Bundler.require below: what a project does not mention is not loaded | `doctor/implicit_loading_test.rb` |
| simplecov | The commands `simplecov run`, `status`, `history`, `badge`, `tests`, `affected`, `ratchet`, `dead-code`, `serve`, `watch` and `completions`, `SimpleCov::Production`, `track_tests` | Not there: such a command ends with one line and exit code 1; `track_tests` and `production_coverage` warn and the run goes on | `tests` and `affected` need `track_tests`, which would cost every test a look at all counters, and `dead-code` production coverage, which is no part of a test run. For the others there is a tool already, such as `fast_rspec --watch`, or nobody has asked | `simplecov/cli_test.rb`, `simplecov/unusual_runs_test.rb`, `test/oracles/simplecov-1/left_out.txt` |
| simplecov | Without a `.simplecov`, `simplecov uncovered --annotate` and `simplecov show` for the whole project end with `undefined method 'root'` (1.4.0) | They answer | Nobody can rely on it | `simplecov/cli/annotations_test.rb`, `simplecov/cli/settings_test.rb` |
| simplecov | If the `.simplecov` raises an error, `simplecov clean` says so and removes `coverage` | It removes nothing and ends with exit code 1 | The file may have named another directory, and what is removed is gone | `simplecov/cli/clean_and_open_test.rb` |
| simplecov | Without a UTF-8 locale, `simplecov patch` misses files whose names are not ASCII, and `coverage` and `merge` end with a backtrace for them (1.4.0) | They are found | Reports are in UTF-8, whatever the machine is set to | `simplecov/cli/settings_test.rb` |
| simplecov | `index.html` is a page of upstream's | A page of ours; `coverage.json` beside it is upstream's format | Zero runtime dependencies, and no copy of upstream's assets | `simplecov/lifecycle_test.rb` |
| simplecov | Works out the branches of a file nothing loads by itself, and numbers some its own way | Has Ruby list them, with Ruby's numbers | A report merged from processes of which only some load the file must have each branch once | `simplecov/unusual_runs_test.rb`; oracle `simplecov-1`: [43 failures](#the-924-failures-of-simplecov-132s-suite) |
| simplecov | 1.x's suite has a spec for most private methods | Those methods are not there | They are how upstream does it, not what a project meets | oracle `simplecov-1`: [786 failures](#the-924-failures-of-simplecov-132s-suite); whole files of such specs are in its `left_out.txt` |
| webmock | Some 160 specs ask httpstat.us | Same | It no longer answers, for upstream's own code either. With a status service in its place, as in CI, they pass | oracle |
| webmock | 3.x and 6 disagree | As 6 does: see [below](#simplecov-022-and-webmock-3) | As for simplecov | oracles `webmock-6` and `webmock` |
| webmock | Failure messages come from hashdiff | From a comparison of our own, with the same result. It gives up on lists that take more than 100,000 comparisons, all lists of a body together, and shows them whole or by places; hashdiff takes 12 s and more for those | Zero runtime dependencies | `webmock/matching_test.rb`; oracle `webmock-6`: 1 failure, a spec that looks at `Hashdiff` itself |
| webmock | A query or form with an empty parameter name (`?=1`) raises `NoMethodError` | The name is an empty string, as with the notation `:flat` | Nobody can rely on it | `webmock/matching_test.rb` |
| Runner | Everything in one process | `after(:suite)` in a forked worker sees only what that worker did; `exit 3`, `raise Interrupt` or another exception that RSpec lets through in an example ends the run with 1, as does an exit handler of an example that raises or exits with an error; a failing parallel run also prints the command that repeats it, with a hint on what to look for | Workers are processes. A serial run (`FAST_RSPEC_WORKERS=1`) behaves as upstream | `rspec_core/parallel_test.rb` |
| minitest 6 | `minitest/autorun` no longer loads `minitest/mock`; it is in the minitest-mock gem | It loads ours, as under 5 | A bundle that moves from 5 to 6 would lose `Object#stub`. One method more surprises less than one missing; mocha, rr and flexmock work beside it | `minitest/compat_test.rb`; oracle `minitest-6`: 1 failure, a spec that lists every `must_*` and meets the mock's `must_verify` |
| Runner | What fails has failed | In a parallel run it runs once more, with its class or top-level group, alone and after all others, and has failed if it fails again. The run names what passed only then, on stderr if stdout is for machines. So a failure that needs what an earlier file left behind passes, as may one that is a matter of chance, where a serial run fails; and a test with a lasting effect, on a file say, has it twice. `FAST_RSPEC_CONFIRM=0` switches it off, serial runs do not have it | Files that share a directory or a port are green on upstream, and have to be here. See [03-runner.md](03-runner.md#a-failure-runs-again-alone) | `runner/verdicts_test.rb`, `rspec_core/confirmation_test.rb`, `minitest/confirmation_test.rb` |
| Runner | RSpec shows each result as it comes | In a parallel run whose report would wait more than 10 s for units that run again, those come last in dots, documentation and HTML, their groups once more. Lists at the end, JSON and JUnit are in serial order | The run would look as if it hung | `rspec_core/confirmation_test.rb` |
| Runner | Minitest reports classes in the order it runs them | A parallel run reports each class when it has finished; the list of failures at the end is in serial order | Waiting for the ones before it would hold back what is known. `FAST_RSPEC_WORKERS=1` behaves as upstream | `test/integration/command_line/minitest_test.rb`, `minitest/confirmation_test.rb` |
| Runner | Each process of `parallel_rspec`, `turbo_tests` or `parallel_test` is an ordinary run; `parallelize` in it starts workers | One worker where `PARALLEL_TEST_GROUPS` is set or `TEST_ENV_NUMBER` is empty or a number, also under `parallelize`, unless `FAST_RSPEC_WORKERS` says otherwise | The tool started a process per core and numbered the databases. Workers would take the numbers of the other processes | `configuration_test.rb`, `test/integration/rails/rails_test_command_test.rb` |
| Runner | Everything in one process | The same, however many workers were asked for, while test-prof's profilers or Knapsack's report are on | They add up in memory what they report at the end | `rspec_core/third_party_test.rb`, `minitest/third_party_test.rb` |
| Runner, threads | A Minitest test may rescue the `Interrupt` of a SIGINT that it sends to its own process | That ends the run, as Ctrl-C does | The process is that of all threads, and nothing tells who has sent the signal | `minitest/pool_test.rb` |
| Runner, threads | `rand` follows the seed | Faker's values do, plain `rand` and `Kernel.srand` are shared by all threads | Ruby has one default generator per process | `rspec_core/parallel_test.rb` |
| Runner, threads | Everything runs on the main thread | A test on a worker thread misses thread and fiber variables that were set there: while files loaded, or in `before(:suite)` (`I18n.locale`, `Time.zone`). It fails, runs again alone, on the main thread, and passes; for some runs it is kept apart then | A thread starts without them, and nothing tells which of them a suite needs | `rspec_core/threads_test.rb` |
| rspec-mocks, threads | A stub on a class or a shared object answers whoever calls | Only its own worker and threads of no worker. A stubbed constant, and other changes to the process, show in all threads | Tests of other workers must not get its answers. See [03-runner.md](03-runner.md#threads) | `rspec_mocks/space_test.rb` |
| Runner | `--fail-fast` runs nothing after the failure that meets the limit | Within a unit, the same on forked workers. Units other workers already started, and any later unit on the thread pool, still run; their results are not reported | Workers run at the same time. `FAST_RSPEC_WORKERS=1` behaves as upstream | `rspec_core/parallel_test.rb` |
| Runner | A test may close every open file or socket of its process | In a forked worker that closes the connection to the parent process: the worker ends, and the report says so in place of that test's result | The result has no other way out. `FAST_RSPEC_WORKERS=1` runs it as upstream does | `runner/fork_pool_test.rb` |
| Rails `parallelize` | A worker empties or drops `app_test_0`, `app_test_1`, …, whoever made them | Only databases with our mark are touched. Where others have these names, the workers' are called `app_test_run2_0`, … | A name does not prove that a database is a worker's. See [07-isolation.md](07-isolation.md) | `test/integration/isolation/clones_test.rb` |
| Rails `parallelize`, MySQL | Every table is truncated before each run, so the first id is always 1 | Ids that rolled-back transactions used up stay used up in the next run; a table that was left with rows starts at 1 | To give them back takes a write to disk for each table, and a serial run does not get them back either. See [07-isolation.md](07-isolation.md) | `test/integration/isolation/contents_test.rb` |
| Rails, no `parallelize` | The suite runs in one process, against the test database | It runs in workers like any other, each with a database of its own, and `parallelize_setup` hooks run there | That is what the gem is for. `FAST_RSPEC_WORKERS=1` runs it in one process | `test/integration/rails/rails_test_command_test.rb` |
| Rails `parallelize` | `ActiveRecord::TestDatabases.create_and_load_schema` makes and fills a worker's database | It does nothing in a worker that has a database from us | It would add a second number to the name and load the schema again. Tests of that method itself fail in a worker | `test/integration/isolation/databases_test.rb` |
| Runner, threads | A thread or a job that outlives its test goes on using the test database | Active Record raises in it once its worker has finished | The worker's database is gone, and the only other one is what all clones are made of | `test/integration/isolation/clones_test.rb` |
| faker | Its 318 files on `I18n.load_path` are YAML | Two Ruby files | I18n reads YAML and JSON with `File.read`, which the test that calls Faker first may have stubbed. A spec that parses every file on that path as YAML has to leave out those of gems | `faker/i18n_bridge_test.rb` |
| Bundler.require | `defined?(WebMock)`, `defined?(VCR)`, `defined?(Faker)` are true | nil until something requires or mentions them | A project that never uses them must not find them there. `require` them where it matters | `upstream_conflict_test.rb` |
| rspec-rails | Controller specs without `render_views` swap the controller class's `view_paths` for the example | Only the controller instance gets an empty-template lookup context; the class's `view_paths` stay as they are | Examples may share the class across threads | `test/integration/rails/rspec_rails_test.rb`; oracle: 1 failure (`view_rendering_spec.rb:187`) |
| rspec-rails | Since 8.1.1 examples run in the Rails executor wherever `executor_around_test_case` is true, which `load_defaults` 7.0 makes it | Only where a file in `config/` names the setting | It switches the query cache on. 112 of 17,449 examples of one application, 3 of 2,044 of Discourse and 2 of 1,956 of a gem fail by it, on upstream as well, and passed before. An update must not do that; [migrating.md](../migrating.md#rspec-rails-811-and-the-rails-executor) tells | `test/integration/rails/rspec_rails_edges_test.rb` |
| rspec-rails | `have_enqueued_mail` finds nothing if it has a `with` but not the mailer's method, or if it has the method and the mail was sent with `deliver_later!` | Those mails are found, and their arguments compared. A `not_to` that passes on upstream for this reason only can fail here | To find the mail is what the test asks for, and with `not_to` such an expectation passes whatever is enqueued | `test/integration/rails/rspec_rails_matchers_test.rb` |
| webmock | `WebMock::Util::URITemplate` is Addressable's | Our own template matcher; where Addressable gives a second exploded variable of a `;` expression `{}`, ours gives nil | Zero runtime dependencies | `webmock/uri_template_test.rb` |
| webmock | `?a=1&a[b]=2` raises `IndexError`, in a request as in a stub | `a[b]` is a parameter of that name | A request must neither fail for its parameters nor pass for `?a=1` | `webmock/matching_test.rb` |
| webmock | `array_including` directly in a `query:` hash, form bodies with names that are not ASCII, and templates without a scheme whose query has reserved characters never match | They match what they say | The test asks for just that. One that relies on them not matching passes upstream only | none yet |
| webmock | Of a real response that curb hands to `on_body` or `on_header`, or writes to a file, callbacks and cassettes lose the status text, the headers or the body, and after a redirect they have the headers of both responses. A body that Patron streams or writes to a file is lost as well | They have the whole response, and of a redirect the last one | A cassette without its body plays back something else than the server said | `webmock/clients_test.rb` for Patron |
| webmock | em-http-request with a user in the URL: `Authorization` is a list of user and password, which `basic_auth` does not match | The header that is sent | The test asks for just that | none yet |
| webmock | async-http with a host that is no host raises `Addressable::URI::InvalidURIError` | `WebMock::Util::URI::InvalidURIError` | Zero runtime dependencies | none yet |
| vcr | `recompress_response` raises for a body with `deflate` | It is compressed again, as in upstream's next version | The option asks for just that | `vcr/cassette_test.rb` |
| rspec-expectations | `throw_symbol` takes an exception that is no `StandardError` for a block that has thrown nothing: `not_to throw_symbol` passes if the block raises `NotImplementedError`, or if an expectation or a double in it fails | The exception goes on | The test did not get to what it asks about, and nobody would learn that it failed | `rspec_expectations/matchers_test.rb` |
| rspec-core | With several formatters, each repeats a failure's `Shared Example Group: …` lines once more for every one that printed it before | Each prints them once | Upstream appends to a list it keeps; no tool can depend on the repetition | `rspec_core/formatters_test.rb` |
| rspec-core | Backtraces show the frames of webmock and the other test gems | Those of our batteries are left out, as rspec's own are; `-b` shows them | They are part of the framework here, and point nobody to a mistake | `rspec_core/filters_test.rb` |
| rspec-core, minitest | Code that loads the framework before the suite asks for it, a Rakefile or a test file with `minitest/autorun` in its first line, runs in one process | Where another gem brings upstream's gem along, that process starts over once, with ours and the same command line: what stood before `require 'fast_rspec'` runs twice. A `bin/rspec` of the project's own is started again as well, with all it sets up. `FAST_RSPEC_DEBUG=1` says so. Where the system does not tell the command line, or only a title in which the arguments cannot be told apart (`bundle exec m -n '/a b/' FILE`), the run ends with 1 and names a way around. An `rspec` command starts over there, too, with the directories that `ruby -I` was given, but without its other options (`-w`, `-r`) | Half of upstream's framework and half of ours fail in ways nobody can make sense of | `upstream_conflict_test.rb`, `upstream/command_line_test.rb`, `test/integration/command_line/starting_over_test.rb` |
| Datadog CI | It finds `rspec-core` or `minitest` among the loaded gems and records each test | Nothing is recorded, and nothing says so, until `gem 'rspec-core', require: false` or `gem 'minitest', require: false` is in the Gemfile. The tests still run on ours. `fast_rspec doctor` asks for the line | It looks for the gem by its name; to claim another gem's name would mislead Bundler and RubyGems | `doctor/tools_test.rb` |
| Ruby LSP | It finds `minitest` in the Gemfile and shows Run and Debug buttons beside tests | Outside of Rails, none until `gem 'minitest', require: false` is in the Gemfile. `fast_rspec doctor` says so. Its list of tests works without | The same | `doctor/tools_test.rb` |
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
- The summary goes to stderr instead of stdout, in 1.x's words, and cuts percentages to two decimals where 0.22
  rounded them: 5 of 7 lines are `71.42%`, not `71.43%`. Nothing passes or fails because of that. 0.22 already cut them
  for `minimum_coverage` and in `.last_run.json`. What looks for `(71.43%) covered` or `Line Coverage: 71.43%` in the
  log of a CI job needs a new pattern, such as `/Line coverage: .*\((\d+\.\d+)%\)/`.
- `coverage.json` has 1.3's schema, with relative paths. Empty groups are not listed. `project_filename` has no slash in
  front.
- Contradictory settings raise `SimpleCov::ConfigurationError`.
- A configuration block no longer sees the instance variables around it: `minimum_coverage @floor` sets no limit. With a
  parameter it does: `SimpleCov.start { |config| config.minimum_coverage @floor }`.

**webmock 3**

- A header declared with a string is that header: `'content_type' => ..` is no `Content-Type`. Symbols still are.
- `with(body: { .. })` matches a JSON body only if the request says it is JSON.
- `to_return` without anything, and `to_raise(:timeout)`, raise `ArgumentError`.
- Net::HTTP unpacks a stubbed body with `Content-Encoding: gzip`, as it does a real one.
- `webmock/rspec` turns WebMock on when it is required, not before the first example.
- An app that answers through `to_rack` always gets a `Host`, as from a server. Sinatra 4.1 and later answers hosts that it does not
  know with a 403 in its development environment, which is the one without `APP_ENV` or `RACK_ENV`: set `APP_ENV=test`.
- `Curl::Multi` is intercepted. `Set-Cookie` values keep their order.
- Failure messages read differently.

## The 33 failures of simplecov 0.22's suite

Its floor was 389 of 390 while we did as 0.22 does, and is 357 since we do as 1.x does. The table names every example
that fails: the 32 between the two floors, and `result_merger_spec:243`, which failed before.

One more depends on the order: `result_merger_spec:52` writes to the coverage directory itself, which 0.22 makes as soon
as somebody asks for `coverage_path`, and 1.x and ours when they write to it. The runner of this oracle makes it first.

To see that nothing else was lost, the suite also ran on the real simplecov 1.3.2 (2026-12-23). 31 of the 33 fail there
as well, all but the two of the last row. `simplecov_spec.rb` does not even load there, as it asks for
`coverage_start_arguments_supported?`; it ran without that condition. Nine more fail there and pass here, because we kept
what they are about: `coverage_criterion` (`configuration_spec:162`, `:166`, `:172`, `:178`, `:185`, `:225`),
`MultiFormatter[]` (`multi_formatter_spec:10`), patterns that begin with a slash (`filters_spec:47`), and the `rails`
profile for who looks it up before anything has loaded it (`defaults_spec:34`).

| Specs of 0.22 | Failures | What 1.3.2 changed |
|---|---|---|
| `return_codes_spec[1:1:1:1:2]`, `[1:1:2:1:2]`, `[1:1:3:1:2:2]`, `[1:1:4:1:2:2]` | 4 | The summary goes to stderr, where they expect nothing |
| `coverage_for_eval_spec:21` | 1 | The same: it looks for the summary on stdout |
| `result_merger_spec:79`, `:118`, `:123`, `:142`, `:162`, `results_combiner_spec:89` | 6 | A line that one result calls irrelevant and the other uncovered is uncovered. It was irrelevant |
| `result_merger_spec:71` | 1 | `.resultset.json` is written on one line, the spec counts more than 50 |
| `result_merger_spec:208` | 1 | An entry that is no result, `{ 'a' => [1] }`, is left out when the file is read. Ours raises when it is to be stored |
| `result_merger_spec:243` | 1 | Nothing: it opens `"\|command"`, which Ruby 4.0 removed. This one failed before, too |
| `source_file_spec:28` | 1 | `project_filename` has no slash in front |
| `source_file_spec:176` | 1 | No warning about more coverage data than lines, a defect of Ruby 1.9 |
| `source_file_spec:771` | 1 | `SourceFile.new` needs the coverage data |
| `last_run_spec:31` | 1 | A `.last_run.json` that holds a list is not one: it reads as `nil` |
| `minimum_coverage_by_file_check_spec:20`, `:26` | 2 | The check asks the result for its files; the spec's double answers another method |
| `default_formatter_spec:11`, `:22` | 2 | `Formatter.from_env`, for a service of CodeClimate that is gone, is not there |
| `simplecov_spec:24`, `:34`, `:39`, `:44`, `:49`, `:54` | 6 | They switch merging off by stubbing `use_merging`, and `SimpleCov.result` now asks `merging`. Calling `use_merging false` still works |
| `simplecov_spec:86`, `:91`, `:96` | 3 | They pretend to measure by stubbing `running`; now Ruby's `Coverage` is asked |
| `simplecov_spec:329`, `:335` | 2 | Nothing: they call the private `start_coverage_measurement`, which only we do not have. That lines are measured, and branches where they are asked for, is in `simplecov/lifecycle_test.rb` |

## The 924 failures of simplecov 1.3.2's suite

Its 372 examples that run a whole project all pass. Of the 3,686 others 924 fail; all of them pass on the real 1.3.2 in
the same harness with the same seed (2026-12-22, those about the command 2026-12-28). Each failure has one reason, and
the counts add up.

What is private was not judged by us but looked up for each method and constant that a failing example calls, stubs or
replaces: with reflection on the real library, in the comments above its definition, and in its type signatures.
Upstream ships `sig/simplecov.rbs` as its public API and keeps `sig/internal/` for "internal classes".

| Failures | Reason |
|---|---|
| 538 | The class or method is declared in `sig/internal` only: what is behind the `simplecov` command (159), `ResultMerger` (79), `StaticCoverageExtractor` (71), parts of `SourceFile` (39), `ResultAdapter` (39), `Combine` (37), `ParallelResultMerger` (17), `UnloadedFileInjector` (16), `RunIdentity` (15) and others |
| 108 | It is `private`, or a `private_constant` |
| 80 | It is marked `@api private` |
| 36 | It is in the public signature, but in no documentation, and is a step of upstream's own: `current_run` (8; the roadmap calls the object internal), `real_source_positions` (8), `ParallelTestsAdapter.ensure_loaded` (7) and `.env_suggests_parallel_tests?` (3), `collect_own_coverage` (4), `warn_about_start_in_dot_simplecov` (3), `load_coverage` (3) |
| 14 | They count how often `SimpleCov.result` reads the setting `merging` |
| 10 | They look at instance variables or stub a step in the middle: `Deprecation` (4), `ExitCodeHandling` (2), the configuration (3), `lines_of_code` without statistics (1) |
| 87 | Parts we do not offer: `track_tests` and its context map, production coverage (52), commands of `simplecov` (35) |
| 39 | They pretend to run on an older Ruby: 35 on where Ruby before 3.4 places branches, 4 without `Coverage.supported?`. We ask the Ruby that runs |
| 4 | Branch numbers (3), and `A::B` for a class `B` inside of `A` where upstream says `B` (1): we give what Ruby gives for a loaded file |
| 5 | The default filters are gone, because an example before them fails while it has them replaced. They pass without it |
| 2 | The comment at the top of the baseline file is worded our way |
| 1 | While a `configure` block without a parameter runs, the object it was written in reaches the settings, from other threads as well. Upstream's does not; 0.22's blocks could call helpers that use them |

Below the private parts there is behaviour that a project does see. What the failing examples say about it was run on the
real 1.3.2 and here, with the same output: worker and run ids, where a deprecation points, generated branches in
templates and in files that do not parse, merging runs with different criteria, a parent process that measured nothing,
exit statuses, files that are gone. `ResultAdapter`'s spec was run with our string keys: 36 of its 42 examples pass, four
hand it class names as strings, which Ruby's Coverage does not, and two expect less of the name of a class that breaks
its own `to_s`. Five defects of ours came up that way and are fixed. Of the `simplecov` command every option was run on
1.4.0 and here, in some 1,650 calls. Of its 159 examples 16 only stub a private method that names a directory or file,
and pass if ours is asked by that name.
