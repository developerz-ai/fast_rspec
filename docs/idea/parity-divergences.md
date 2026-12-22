# ⚖️ Parity divergences

Intentional, documented differences from upstream behavior. Every row needs a reason and an oracle test name. Goal: keep this near empty.

| Area | Upstream | FastRspec | Why | Test |
|---|---|---|---|---|
| Runner | One process, files in order | Idle workers take the next file; which worker runs a file depends on timing | Balancing by speed. The order inside a file and the random values of forked workers follow the seed (for threads, see below), and a failure prints the command that repeats its worker's sequence | `runner/pool_test.rb` |
| Runner | `before(:suite)` runs once | Once per forked worker | Each process needs what it sets up. With threads it runs once | `rspec_core/parallel_test.rb` |
| Runner | Tests may read the terminal | A forked worker's stdin is `/dev/null` instead of a terminal | Several workers cannot share a prompt. Serial runs keep it | `runner/fork_pool_test.rb` |
| faker | Private helper `titleize` on `Faker::Base` | Not there | Nothing in faker calls it | oracle: 1 failure |
| vcr | Internals its specs reach into | Different internals | The specs stub private methods | oracle: 7 failures |
| simplecov | One spec opens `"|command"` | Same | Ruby 4.0 removed that; the spec cannot pass on any implementation | oracle: 1 failure |
| webmock | Specs against live hosts | Same | Those hosts no longer answer as recorded; upstream's own code fails them too | oracle |
| Runner | Everything in one process | `after(:suite)` in a forked worker sees only what that worker did; `exit 3` in an example ends the run with 1; a failing parallel run prints one more line, the command that repeats it | Workers are processes. A serial run (`FAST_RSPEC_WORKERS=1`) behaves as upstream | `rspec_core/parallel_test.rb` |
| Runner, threads | `rand` follows the seed | Faker's values do, plain `rand` and `Kernel.srand` are shared by all threads | Ruby has one default generator per process | `rspec_core/parallel_test.rb` |
| Bundler.require | `defined?(WebMock)`, `defined?(VCR)`, `defined?(Faker)` are true | nil until something requires or mentions them | A project that never uses them must not find them there. `require` them where it matters | `upstream_conflict_test.rb` |
| Rails generators | rspec-rails writes specs from the first `rails generate` | Only once there is a `spec/` directory or `.rspec` | A Minitest app must keep getting tests | `test/integration/rails` |
