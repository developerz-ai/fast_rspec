---
name: benchmark
description: Measure fast_rspec before and after a change, or against upstream RSpec, Minitest or a battery's original gem. Use when a change claims or risks speed, boot time, memory or allocations, or somebody asks for a benchmark or profile.
---

# Benchmark

| Question | Command |
|---|---|
| against upstream, for `docs/benchmarks.md` | `bin/rake bench` (idle machine, some minutes). `BENCH_SUITE='1 file' BENCH_RUNS=9 bin/rake bench` for part of it |
| before and after | the same command in two copies, see below |
| allocations | `GC.stat(:total_allocated_objects)` around the code: exact, whatever else the machine does |
| where the time goes | `ruby -rstackprof` or `vernier`, installed outside the bundle |

## Before and after

1. Two copies, so that nobody's edits get in: `git archive <base> apps/fast-rspec | tar x -C "$DIR/before"`, and the same of the commit or a copy of the files for `"$DIR/after"`. `$DIR` is a new temporary directory.
2. Without Bundler, whose start would drown the difference: `ruby -I$GEM/lib/compat -I$GEM/lib $GEM/exe/rspec SUITE`, with `GEM=$DIR/before/apps/fast-rspec`.
3. Take turns: before, after, before, after; at least 5 pairs, more if they overlap. Compare CPU time (`user` + `sys`) as well as wall time: on a busy machine only that is steady.
4. Fix what varies: `--seed 1`, `FAST_RSPEC_WORKERS`, `RUBY_YJIT_ENABLE=0` (a shell may export it), and delete `tmp/fast_rspec/` or keep it for both, as the runtime log decides the plan.

## Report

Ruby, cores, what else was running; median and range of both; in how many pairs the new one won. Overlapping ranges mean "no measurable change": then the simpler code stays. A result that decided something, "no gain" included, gets a line in `docs/idea/08-performance.md`; what README claims stands in `docs/benchmarks.md`.
