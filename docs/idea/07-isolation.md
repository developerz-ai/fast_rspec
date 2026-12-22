# 🧱 Isolation

Everything a worker can collide on is the worker's own, or is named here as shared. `TEST_ENV_NUMBER` is set in every worker for compat with parallel_tests-aware code: empty, `2`, `3`. If the project has set it to something that is no number, such as `_sys` for a run beside another, that stays in front: `_sys`, `_sys_2`, `_sys_3`. Code: `lib/fast_rspec/isolation/`; each resource has an off switch, `FAST_RSPEC_DISABLE=databases,redis,storage,cache,generators`.

| Resource | Fork pool (CRuby) | Thread pool (JRuby, TruffleRuby) |
|---|---|---|
| SQL databases | a clone per worker of every test database, across servers and engines, Sequel's shards included; a replica follows its primary | the same, reached through a connection handler per worker; Sequel databases are shared |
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
A clone is made of every database that the test environment in `database.yml` names, of those that a model or Sequel is connected to by hand, and of Sequel's shards. Left out, and shared by all workers: one with `database_tasks: false`; and one on a server that a model is connected to by hand while the test environment has databases of its own, unless its name says that it is a test database. That is reference data or another application's: it may be big, and in use. The run says so once.

**Nothing is dropped, emptied or written to that we did not make.** A name proves nothing: `app_test_1` may be a clone of `app_test` or a database that the application calls so. So every clone bears a mark, with its own name and its template's: the comment on the database in PostgreSQL, the comment of a procedure `fast_rspec_copy` in MySQL, where no query for tables or views comes across it, and the application id in a SQLite file. It is looked at again right before anything is dropped. A run that is interrupted leaves no clone without one: PostgreSQL's have a name `fast_rspec_unfinished_…` until they are whole.

- **Rails leaves databases by the same names** (`app_test_0`, …) on every machine where `parallelize` has run. They are test databases, and Rails purges them without asking, but they are not to be told from others. They stay as they are. The clones then get the next set of names, `app_test_run2_0`, …, as a second run at the same time does: nobody has to do anything, and the old ones only take up space. Without them the names are those of `ActiveRecord::TestDatabases` (`app_test_0` since 8.1, `app_test-0` before). `FAST_RSPEC_DEBUG=1` tells which names are taken.
- **Names made of `TEST_ENV_NUMBER`** in `database.yml` are used as they are, with what is in them. Such a database is made if it is missing, and renewed after a migration if it was us who made it. One that somebody else made (`rake parallel:create`) and that lacks a column or a migration of the template stops the run, with what to do. Dropping it once is enough: from then on it is ours.
- **Two runs at once**, in two terminals or checkouts, have clones of their own. They know of each other by a lock in the system's temporary directory, under what the server says of itself, so `localhost` and `127.0.0.1` are one. Two containers with one database server do not. Databases named by `TEST_ENV_NUMBER` are the same in every run: the second says that both will see what the other writes.
- **Rows** in the test database are in every clone, because a serial run would find them. Not in a run that Rails' `parallelize` divides: its workers get the schema only, under Rails' names, whatever `TEST_ENV_NUMBER` does in `database.yml`. If there are rows, even a short run of that kind gets workers.
- A connection that a constant or a library has kept from before the fork opens again on the worker's clone. Threads share the object, which cannot lead to several databases: there it raises.
- `maintain_test_schema!` runs in the parent, before anything is cloned.
- **Rights.** PostgreSQL's user needs `CREATEDB` and has to own the test database. MySQL's needs everything on databases of these names, routines included, for the mark is one: ``GRANT ALL ON `app\_test%`.* TO …``. One who may not is told so, and nothing is left behind.

How they are made:

- **PostgreSQL**: `CREATE DATABASE … TEMPLATE`, so extensions, types, schemas and rows come along; settings and rights of the database itself are copied after it. It refuses while anyone is connected to the template: the parent disconnects first, and if somebody else is connected the schema file is loaded instead, or the run stops with an explanation if there are rows to copy.
- **MySQL**: `SHOW CREATE` replayed, rows copied on the server. `GET_LOCK` belongs to the server and is shared by all workers; PostgreSQL's advisory locks and `NOTIFY` belong to a database and are not. Events are copied as well, and run in every clone.
- **SQLite**: a copy of the file; an in-memory database is written to disk for the workers. A copy gets its name when it is whole, and is deleted after the worker's last exit handler, or by the parent if the worker was killed.

Clones on a server are kept and used again, emptied. When one is out of date must not be guessed:

- PostgreSQL's mark has a digest of the system catalogs, all of them with all their columns, and of the migrations' tables. Whatever a migration or a test's own DDL changes is in there. What only follows from rows is not: statistics, file numbers, TOAST tables. One that differs is made anew, as is every one if the template has rows.
- In MySQL a `CREATE TABLE` or `TRUNCATE` waits for the disk more than ten times (8.4). So what `SHOW CREATE` says is compared object by object, and only what differs is dropped and made again. Rows are deleted in one transaction.
- A session that keeps a transaction open in a clone (a console, a database browser) is ended on PostgreSQL. On MySQL the run stops after 5 seconds and says so.

**MySQL databases that name each other.** Views, triggers, routines, events and foreign keys may name their own database or another of the run, and a clone's must name the clones; so must a model with `table_name = "#{database}.logs"` (refused with threads, which share the model). SQL that also uses such a name for a table, a column, an alias or a parameter is refused, with what to do: telling the two apart takes a full SQL parser, and a wrong guess would let workers write into the template. So is SQL with the name in a string, even one that is only data: it may be SQL that something prepares, in this database or another. And SQL with the name and a `/*!80000 … */` comment, which some servers run and others skip. Prepared SQL without the name works on the clone.

**Not recognised**: a database's name that is computed at run time, encoded (`0x…`), or passed in by the application; and in PostgreSQL the options of a foreign server (`postgres_fdw`) and what `dblink` is given. These lead to the template.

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
