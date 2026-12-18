## What and why

<!-- One bug fix, feature or doc change per PR. Link the issue. -->

## Checks

- [ ] `swift test -q` and `swift test --package-path Packages/CouchKit3D -q`
- [ ] `npm run check`
- [ ] Docs build, if docs changed: `cd docs && DOCS_BASE=/CouchKit/ npm run build && npm run build`
- [ ] New or changed `CouchKit.*` / `CouchPhone.*` API: `.d.ts`, `docs/reference/js-api.md` and tests updated

## Device tests

<!--
Required when the PR changes Sources/, Packages/ or Tools/DeviceTest/. Run the suite on at least one real Apple TV
and paste the current head’s report.md, replacing this comment (docs/guide/testing-on-apple-tv.md):

  scripts/device-test/run-all --device "<your TV>"                 # smoke: every iteration, ~2 min
  scripts/device-test/run-all --device "<your TV>" --tier merge    # before merge: perf A/B + memory soak

Rendering changes only — link the fixture and benchmark rows in Tests/Bench/README.md.
For optimizations include parity, hot calls and clean before/after frame results per game.

Several TVs, or reports from several machines: scripts/device-test/report merge <run>/*/bundle.json
Maintainers run the models you don't have (Apple TV HD A8, Apple TV 4K A10X) before merging.

A Markdown-only PR can replace this section with one line:
Device tests: not applicable — <reason>
-->
