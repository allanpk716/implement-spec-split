# The Release trusts CI clearance; Windows never blocks it

`scripts/release.sh` used to rerun the whole self-test list locally and serially, even right after CI had passed the same commit through the same `test-all.sh` entry. On days with several patch releases, each one sat through that rerun. We decided (2026-12-06) that in this skill's own repository a **CI clearance** replaces the local run: the Ubuntu and macOS jobs succeeded on the very SHA about to be tagged. A run still in progress is waited on (polled for a bounded time). A failed, cancelled, missing or timed-out job, or a `gh` error, falls back to the local run, now in parallel. `--local-tests` forces the local run. Every other gate stays: nothing open, no active claim, a clean tree equal to origin, the version check, and the fetch again before tagging.

Windows is reported but never required. Its suite is still converging on known failures and takes about an hour, so making it required would push nearly every Release back to the local run and undo the gain. The Release's real dependents are macOS (the owner's machine) and Linux. Managed repositories keep `.release-tests` unchanged, because their CI job names follow no convention. Giving them a clearance needs its own way to declare which jobs are required.

## Considered Options

- Keep the local rerun and only parallelise it: rejected as the only change. It still duplicates work CI has already done.
- Require all three platforms: rejected for the reason above.
- Run only the suites a change affects: rejected. The file-to-suite map needs hand maintenance, and the docs-pin suite touches nearly every file anyway.
