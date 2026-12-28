# Not released yet

What users notice, one line for each change, under `## Added`, `## Fixed` or `## Changed`. A release renames this file to its version.

## Fixed

- `after(:suite)` hooks wait until no worker runs a test any more, and the first worker's have a second's start on the others'. A directory that a helper makes while it loads, and such a hook deletes, is there until the last test ([#82](https://github.com/developerz-ai/fast_rspec/issues/82)). For tests that are tagged `exclusive: true` or run again, make it in `before(:suite)`: see [Moving an existing suite](../migrating.md).
- A worker in which `before(:suite)` fails while others go on runs its `after(:suite)` hooks at the end, too, and no longer at once.
