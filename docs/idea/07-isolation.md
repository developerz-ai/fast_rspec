# 🧱 Isolation

Everything a worker can collide on is the worker's own, or is named here as shared. `TEST_ENV_NUMBER` is set in every worker for compat with parallel_tests-aware code: empty, `2`, `3`. If the project has set it to something that is no number, such as `_sys` for a run beside another, that stays in front: `_sys`, `_sys_2`, `_sys_3`. Code: `lib/fast_rspec/isolation/`; each resource has an off switch, `FAST_RSPEC_DISABLE=databases,redis,storage,cache,generators`.

| Resource | Fork pool (CRuby) | Thread pool (JRuby, TruffleRuby) |
|---|---|---|
| SQL databases | a clone per worker of every database with tasks, across servers and engines; a replica follows its primary | the same, reached through a connection handler per worker; Sequel databases are shared |
| Redis | databases of the worker's own, prefixes where they run out | prefixes |
| Action Cable over Redis | a channel prefix per worker | shared |
| Active Storage's Disk service | a directory per worker; files from before the fork stay readable | shared: keys are random |
| `Rails.cache` and other file stores | a directory per worker, deleted afterwards | shared |
| Capybara | port + N, `app_host` and WebMock's `allow` along with it; `tmp/capybara/w<N>` | shared |
| `DATABASE_URL`, `REDIS_URL` and the like | lead to the worker's own, for subprocesses and connections made by hand | unchanged: the environment is the process's |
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
Clients go on naming the app's databases (`db: 5`); underneath, redis-client's middleware, or a hook into the redis gem before 5, leads to the worker's part.

- Every worker claims logical databases for itself: `(databases - 2) / workers` of them, at least one. With the usual 16 that is 7 each for 2 workers, 3 for 4, 1 for 8. Database 0 is never claimed, nor one that has data in it or that another run has claimed. A claim is the name of a connection, so it ends with the worker. Databases are emptied afterwards; what a killed worker leaves is recognised by a list in the last database and removed when that number is claimed again.
- The app's further databases get a key prefix in the last logical database. So does everything of a worker that finds no database free, and of threads, which keep to the database they asked for.
- Kept in both: `SELECT`, `MOVE` and `COPY … DB` (6.2+ with prefixes), `FLUSHDB`, `FLUSHALL` (the worker's databases only), `KEYS`, `SCAN`, `DBSIZE`, transactions, pipelines, blocking commands, `SORT … BY`.
- **With a prefix only**: a script sees prefixed names in `KEYS`; names it makes up itself, and what subprocesses write, are not in the namespace. `SWAPDB` is refused. More `databases` in `redis.conf`, or fewer workers, avoid all of this.
- Refused everywhere: `RESET`, and connections to a replica server.
- Sentinels work. After a failover the worker starts with an empty database on the new primary.
- **Shared by all workers**: a Redis Cluster (said once per run), and pub/sub channels other than Action Cable's, keyspace notifications included. Channels and keys can be told apart with `FastRspec::Isolation.name('updates')` or `TEST_ENV_NUMBER`.

## Not done for you
Nothing says where these are, or moving them would change what the app does. Name them after the worker, in a `before(:suite)` or `parallelize_setup` block: both run in the worker, whereas `spec_helper.rb` is loaded once, before there are workers and a `TEST_ENV_NUMBER`.

- Search indexes: `Searchkick.index_suffix = ENV['TEST_ENV_NUMBER']`, a prefix for Elasticsearch, OpenSearch or Meilisearch.
- Uploads below `public/` by record id (CarrierWave, Shrine), and fixed paths in `tmp/`: `FastRspec::Isolation.tmp_dir('uploads')`.
- Servers a suite starts itself: `FastRspec::Isolation.port(9200)`.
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
