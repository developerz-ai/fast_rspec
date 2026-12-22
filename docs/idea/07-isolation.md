# 🧱 Isolation

Everything a worker can collide on is the worker's own, or is named here as shared. `TEST_ENV_NUMBER` is set in every worker for compat with parallel_tests-aware code: empty, `2`, `3`. If the project has set it to something that is no number, such as `_sys` for a run beside another, that stays in front: `_sys`, `_sys_2`, `_sys_3`. Code: `lib/fast_rspec/isolation/`; each resource has an off switch, `FAST_RSPEC_DISABLE=databases,redis,storage,cache,generators`.

| Resource | Fork pool (CRuby) | Thread pool (JRuby, TruffleRuby) |
|---|---|---|
| SQL databases | a clone per worker of every database with tasks, across servers and engines; a replica follows its primary | the same, reached through a connection handler per worker; Sequel databases are shared |
| Redis | a key prefix per worker, in every database the app uses | the same |
| Action Cable over Redis | a channel prefix per worker | shared |
| Active Storage's Disk service | a directory per worker; files from before the fork are copied into it when they are asked for, and stay as they are | shared: keys are random |
| `Rails.cache` and other stores on disk or memcached | a directory per worker, deleted afterwards; a key prefix on memcached, and another one instead of `clear` | shared |
| Capybara | port + N, `app_host` and WebMock's `allow` along with it; `tmp/capybara/w<N>` | shared |
| `DATABASE_URL` and the like | lead to the worker's own, for subprocesses and connections made by hand | unchanged: the environment is the process's |
| TCP connections opened while the suite loads | those of Net::HTTP and what is built on it are opened anew; any other is mentioned, once, when a worker writes to it, and shared (`:connections` turns both off) | shared, as threads share the client |
| FactoryBot sequences | untouched: with a database per worker nothing collides | same |
| Faker | seed = suite seed + worker id | a `Random` per thread |
| VCR cassettes | shared: locked, and written whole by a rename | same |
| Directory of generator tests | shared by its path: whoever empties it (`prepare_destination`) has it until the end of the unit | those tests run one after another |

**Whoever has done it already keeps it.** A `parallelize_setup` or `after_parallel_fork` block that connects to a database, sets up Redis or moves the storage or the cache is read from its source, and we stay out of that resource. A block that merely reconnects, flushes or clears is no set-up. Names that `database.yml` makes of `TEST_ENV_NUMBER` are used as they are.

## SQL databases
- **PostgreSQL**: `CREATE DATABASE … TEMPLATE`, so extensions, types, schemas and rows come along; what `ALTER DATABASE … SET` says is copied after it. It refuses while anyone is connected to the template: the parent disconnects first, and if somebody else is connected the schema file is loaded instead, or the run stops with an explanation if there are rows to copy.
- **MySQL**: `SHOW CREATE` replayed, rows copied on the server. `GET_LOCK` belongs to the server and is shared by all workers; PostgreSQL's advisory locks and `NOTIFY` belong to a database and are not.
- MySQL views, triggers and routines may name their own database, and a clone's must name the clone. One that also uses that name for a table, a column, an alias or a parameter is refused, with what to do: telling the two apart takes a full SQL parser, and a wrong guess would let workers write into the template. So is one with the name in a string, even one that is only data: it may be SQL that something prepares, in this database or another. And one with the name and a `/*!80000 … */` comment, which some servers run and others skip. Prepared SQL without the name works on the clone. A name that is computed at run time, encoded (`0x…`) or passed in by the application cannot be recognised.
- **SQLite**: a copy of the file; an in-memory database is written to disk for the workers.
- Server clones are kept, and used again while their schema equals the template's. They are emptied, or made anew if the template has rows. SQLite's are deleted.
- Names are those of `ActiveRecord::TestDatabases` (`app_test_0` since 8.1, `app_test-0` before).
- `maintain_test_schema!` runs in the parent, before anything is cloned.
- **Rows** in the test database are in every clone, because a serial run would find them. Not in a run that Rails' `parallelize` divides: its workers get the schema only, under Rails' names, whatever `TEST_ENV_NUMBER` does in `database.yml`. If there are rows, even a short run of that kind gets workers.
- **Two runs at once** of one project, in two terminals or checkouts, have clones of their own: the second one's are called `app_test_run2_0`. They know of each other by a lock in the system's temporary directory, so two containers with one database server do not.

## Redis
The keys of a worker carry a prefix, `fast_rspec:<random>:`, on every server and in every database that the app uses. Commands get it underneath the app's clients, in redis-client's middleware or in a hook into the redis gem before 5, and replies lose it again. So `db: 5` and `REDIS_URL` mean what they say, and it is no use to look for a test's keys by hand without it.

**Why not a logical database per worker**, which would need no renaming: nothing tells for certain that a database is nobody else's. An empty one may be that of a development server waiting for its next job, a list of claims may be out of date, and tests like to `FLUSHDB`. A key with our prefix is ours; no other key is ever deleted, and no server is contacted that the app does not connect to.

- `FLUSHDB`, `FLUSHALL` and `SWAPDB` touch the worker's keys only; `KEYS`, `SCAN`, `DBSIZE` and `RANDOMKEY` see no others. They go through all keys of the database, so they take longer on a server that holds many more than the tests'. `SELECT`, `MOVE`, `COPY … DB`, transactions, pipelines, blocking commands and `SORT … BY` work as ever.
- **Scripts** have a `redis` of their own that renames keys as well, so also those whose names a script makes up. `EVALSHA` knows the scripts that the worker has loaded. Of others the server says `NOSCRIPT`, as after a restart, and clients send the script again.
- Which arguments are keys is asked of the server, so new commands and those of modules work. The app's user needs `COMMAND`, `EVAL`, `SCAN` and `INFO`, and access to keys named `fast_rspec:*`; a command whose keys cannot be told is refused.
- A worker deletes its keys after the last exit handler, also on Ctrl-C and SIGTERM. The prefix of one that was killed is still in the sorted set `fast_rspec:namespaces` of each database it used, as is that of a process forked by a test if the worker itself never talks to that server. Once it is a day old, the next run there deletes what is left.
- Processes that a test forks have the prefix of their worker. **Other subprocesses do not**: a Sidekiq or AnyCable server that a test starts sees none of its keys. A suite that needs that gives each worker a database it knows to be free, and we stay out: `Minitest.after_parallel_fork { |n| ENV['REDIS_URL'] = "redis://localhost/#{n + 1}" }`, or the same in Rails' `parallelize_setup`.
- What the suite writes **while it loads** has no prefix, and workers do not see it: feature flags set in an initializer, say. Write it in `before(:suite)` or `parallelize_setup`.
- Sentinels and replicas work.
- **Shared by all workers**: a Redis Cluster (said once per run), where the name of a key decides which node has it; functions (`FCALL`), except for the keys they are given; and pub/sub channels other than Action Cable's, keyspace notifications included, which name keys with their prefix. Channels can be told apart with `FastRspec::Isolation.name('updates')` or `TEST_ENV_NUMBER`.

## Not done for you
Nothing says where these are, or moving them would change what the app does. Name them after the worker, in a `before(:suite)` or `parallelize_setup` block: both run in the worker, whereas `spec_helper.rb` is loaded once, before there are workers and a `TEST_ENV_NUMBER`.

- Search indexes: `Searchkick.index_suffix = ENV['TEST_ENV_NUMBER']`, a prefix for Elasticsearch, OpenSearch or Meilisearch.
- Uploads below `public/` by record id (CarrierWave, Shrine), and fixed paths in `tmp/`: `FastRspec::Isolation.tmp_dir('uploads')`.
- Servers a suite starts itself: `FastRspec::Isolation.port(9200)`.
- Memcached without Active Support: Dalli by itself, or sessions in `Rack::Session::Dalli`.
- Subprocesses that read `database.yml` and have no `DATABASE_URL`: put `TEST_ENV_NUMBER` into it.
- Whatever cannot be divided: `exclusive: true` on the RSpec group.

`log/test.log` is shared: lines are appended whole.

## ⚠️ Thread pool reality (from [`../target/db-matchers-system-coverage.md`](../target/db-matchers-system-coverage.md), [`../target/rspec.md`](../target/rspec.md))
- Rails `pin_connection!` pins ONE connection per pool; DatabaseCleaner's transaction `clean` rolls back every pinned connection → threads sharing a pool clobber each other. Hence a connection handler and databases per worker, looked up by worker so that a Capybara server thread reaches its owner's.
- rspec-mocks, `stub_const`, `allow_any_instance_of`, `$stdout` swaps, Sidekiq fake queues, Warden `login_as` are process-global → unsafe across threads.
- Policy (2026-12-21): threads are the pool on JRuby/TruffleRuby. Our own frontends keep mocks per thread; units a frontend marks `exclusive?` (they touch process-global state) run alone after the rest. Forked workers do the same for RSpec's `exclusive: true`, the way out for examples that share a file or a port. Documented in [parity-divergences.md](parity-divergences.md) if it ever differs.

## Coverage gotchas
- SimpleCov's at_exit is pid-guarded and skips on non-zero exit → workers need `SimpleCov.at_fork` + explicit result write. Never set `PARALLEL_TEST_GROUPS` (makes SimpleCov require parallel_tests).
- Coverage must start before app code → with `COVERAGE=1` start it in the parent before preload.
