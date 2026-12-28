# Not released yet

What users notice, one line for each change, under `## Added`, `## Fixed` or `## Changed`. A release renames this file to its version.

## Fixed

- Without a UTF-8 locale, as in a container that sets no `LANG`, a run with coverage could end with exit code 1 although every test had passed: the report of the run before was read as US-ASCII. On threads, as on JRuby and TruffleRuby, no test ran at all there. Nor did any where a spec file is in another encoding than UTF-8. Reports and Ruby files are now read the same way everywhere. Found by [@dblock](https://github.com/dblock) in Grape.
