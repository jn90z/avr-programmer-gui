# Contributing

## Branching and reviews

Keep main as the latest integrated snapshot. Use the v1.3-dev branch for ongoing development. Distinguish passing software checks from hardware qualification before declaring a production release. Make small, focused commits and use pull requests for review. Record user-facing changes in CHANGELOG.md.

## Coding conventions

- Windows PowerShell 5.1 compatibility is required unless the project explicitly changes its platform baseline.
- Prefer Verb-Noun function names for new code, descriptive variables, explicit parameter types and four-space indentation.
- Keep one statement per line for new code. Avoid dense pipelines or nested inline conditionals when clarity suffers.
- Add comment-based help for public functions: SYNOPSIS, DESCRIPTION, PARAMETER, OUTPUTS and EXAMPLE when useful.
- Explain invariants, timing, failure modes and hardware assumptions in comments; do not repeat obvious syntax.
- Keep UI construction, state transitions, backend execution, validation and persistence separate.
- Do not suppress errors silently in new code. Provide actionable messages and log diagnostic details.
- Avoid behavior-changing refactors without regression tests. Preserve production log schema unless a migration is documented.

## Privacy

Never commit firmware, backups, production logs, machine paths, operator identities, customer identifiers, credentials or downloaded binaries. Use environment variables and repo-relative paths. Inspect staged changes; gitignore is not a security boundary.

## Review checklist

Confirm the PowerShell parser succeeds, the documented regression tests are considered, the correct device and port are passed to AVRDUDE, verification stays enabled, destructive actions are confirmed, and no automatic write retry or signature override is introduced. Update README and developer docs when behavior changes. State which tests were actually run.
