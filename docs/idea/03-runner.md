# ⚙️ Runner

## Architecture pick: Puma-style preload + fork (decided 2026-10-31)
All cores by default. Same playbook as Puma's `preload_app!` + `fork_worker`:

1. **Boot clean in the parent**: load app + helpers + support files, eager-load (CI), warm lazy caches (I18n, factories, faker tables).
2. **Make memory fork-friendly**: `GC.start(full_mark: true, immediate_sweep: true)` ×3 → `GC.compact` → `Process.warmup` (Ruby 3.3+) → close DB/Redis/HTTP sockets. Old objects promoted and compacted = pages stay shared (copy-on-write) across workers.
3. **Fork N = cores** workers; each reconnects, takes its isolation slot, enables YJIT.
4. **Refork** (Puma `fork_worker` idea, ⚙️): after worker 0 finishes its first units (hot YJIT code, warmed caches), new/replacement workers fork from *it*, not the cold parent.
5. **Workers pull work** (work-stealing) until the queue is empty; parent only dispatches and reports.

| Alternative | Verdict |
|---|---|
| Ractors | ❌ v1 — user code, ActiveRecord, globals and mutable constants aren't Ractor-shareable; 🔬 later for the pure engine (scheduler, result encoding) |
| Threads (CRuby) | ❌ GVL serializes Ruby; fine only for IO-bound suites |
| Spawn N processes (parallel_tests) | ❌ pays boot N times (decided 2026-12-21: dropped, engines without fork use threads) |
| Threads (JRuby/TruffleRuby) | ✅ no GVL — real parallelism, one warm JIT for every worker; units touching process-global state run alone after the rest; per-thread isolation ([07-isolation.md](07-isolation.md)) |

## Flow
1. **Discover** files (from args, `.rspec`, `test/**/*_test.rb`). No loading yet beyond the helper.
2. **Preload** helper + app once in the parent (bootsnap honored).
3. **Plan** units: the frontend's driver names them (top-level example group, test class) and splits an outsized one.
4. **Order** longest-first from the runtime log `tmp/fast_rspec/runtime.log` (unknown units: by weight, scaled to the known ones; no `tmp/` in the project → no log). Equal costs keep the driver's seeded order.
5. **Fork** N workers (threads without fork); each pulls the next unit (work-stealing → no idle tail).
6. **Stream** results back (one length-prefixed Marshal message per unit).
7. **Report** in the parent through upstream's reporter/formatters, de-interleaved.
8. **Persist** runtime log, `--only-failures` status file, merged coverage.

## Defaults
| Knob | Default | Override |
|---|---|---|
| workers | `Etc.nprocessors` | `-n N`, `FAST_RSPEC_WORKERS` |
| pool | fork (CRuby), thread (JRuby/Truffle) | `FAST_RSPEC_POOL=fork\|thread` |
| small suite | run serial when the runtime log says the whole suite takes < 0.5 s (no fork tax) | asking for a worker count (`-n`, `FAST_RSPEC_WORKERS`) forces |
| fail fast | honored across workers (broadcast stop) | `--fail-fast` |

## Must-haves
- One-line repro on failure: `fast_rspec -n1 --seed 1234 spec/a_spec.rb spec/b_spec.rb` (the failing worker's unit sequence).
- Ctrl-C: first = graceful (finish units, report), second = kill.
- Crash of a worker → its in-flight unit re-queued once, then reported as an error.
