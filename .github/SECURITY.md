# Security

Report a vulnerability privately, through
[GitHub's form](https://github.com/developerz-ai/fast_rspec/security/advisories/new), not in a public
issue. Say which version, what an attacker needs, and how to reproduce it.

Fixes go into a new release of the latest version; older versions do not get patches.

## What counts

fast_rspec runs your own tests, on your machine and in CI, with your permissions. Code in a spec file
doing what code can do is not a vulnerability, and VCR cassettes count as code: like upstream's VCR
we load their YAML with all its object types, so replay only cassettes you would also run. What we
do want to hear about:

- a response, a runtime log or a coverage result that runs code or writes outside its directory
- a test run that reaches a database, Redis or host it was told to stay away from
- a gem on RubyGems that differs from this repository

Each release is built and published by [`release.yml`](workflows/release.yml) without an API key, and
from 1.0.0 on carries a Sigstore attestation, shown on its RubyGems page, that names the commit.
