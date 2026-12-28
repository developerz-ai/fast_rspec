# Not released yet

What users notice, one line for each change, under `## Added`, `## Fixed` or `## Changed`. A release renames this file to its version.

## Fixed

- `after(:suite)` hooks wait until no worker runs a test any more, and the first worker's have a second's start on the others'. A directory that a helper makes while it loads, and such a hook deletes, is there until the last test ([#82](https://github.com/developerz-ai/fast_rspec/issues/82)). For tests that are tagged `exclusive: true` or run again, make it in `before(:suite)`: see [Moving an existing suite](../migrating.md).
- In suites with such hooks what failed last time no longer runs first: its worker would have to be replaced, and so run the hooks while others still have tests.
- With `--fail-fast`, a worker whose `before(:suite)` fails while a failure is being confirmed no longer ends the whole run.
- Once `before(:suite)` has failed with one `TEST_ENV_NUMBER`, as its database is not empty any more, say, a new worker gets another number, if one is free.
