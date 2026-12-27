# 📚 Docs

**Using it**

| Page | What |
|---|---|
| [`migrating.md`](migrating.md) | Moving an existing suite: from RSpec and parallel_tests, Rails' Minitest, plain Minitest, for a gem with a gemspec; what to look out for, going back |
| [`usage.md`](usage.md) | Commands, how a parallel run works, every setting, what each built-in part does |
| [`changed.md`](changed.md) | `--failed`, `--changed` and `--watch`: running only the tests that matter now, how they are chosen, what that cannot see |
| [`report.md`](report.md) | `fast_rspec report`: what earlier runs have taught, for people and as JSON |
| [`ci.md`](ci.md) | Sharing a suite among CI machines: GitHub Actions, GitLab, CircleCI, Buildkite; timings, failures on the page of a GitHub run, coverage |

**Evidence**

| Page | What |
|---|---|
| [`benchmarks.md`](benchmarks.md) | Upstream baselines and our numbers. Every speed claim points here |
| [`compat.md`](compat.md) | What passes of each upstream gem's own suite, other projects' suites, JRuby and TruffleRuby, what is not covered yet |
| [`idea/parity-divergences.md`](idea/parity-divergences.md) | Every known difference from upstream, with its reason |

**Working on it**

| Page | What |
|---|---|
| [`idea/`](idea/00-seed.md) | Design: pillars, architecture, runner, batteries, isolation, performance, testing and CI, [roadmap](idea/11-roadmap.md), prior art |
| [`target/`](target/README.md) | Exact upstream API surfaces we must stay compatible with |
| `plans/` | Execution plans written by `/planx` (`plans/<YYYY>/<MM>/<DD>/<1NN>-<slug>/`) |

In the root: [`AGENTS.md`](../AGENTS.md), the conventions for contributors and AI agents, and [`llms.txt`](../llms.txt), one file with what a coding agent needs to use the gem.
