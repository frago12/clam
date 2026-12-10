# clam

The design is in `aidocs/idea.md`.

## Checks

Run `scripts/check` before you finish. It lints, builds with warnings as errors and runs the tests.

Each lint error names its replacement. Change the code to match it.

Never disable a rule, and never edit `.swiftlint.yml`, `scripts/`, `.githooks/`, `.claude/settings.json` or the `swiftSettings` in `Package.swift` unless I say so. If a rule looks wrong, stop and say why.

After cloning, run `git config core.hooksPath .githooks` once.

## Rules the checks can't enforce

- No protocol with a single conformer. Use the concrete type.
- No `Manager`, `Helper`, `Util` or `Service` types that only forward to something else.
- No generic parameter, option or abstraction without a second real use.
- No `default:` in a `switch` over an enum defined in this package. List every case.
- When a step that sets up the sandbox fails, stop with an error. Never fall back to running a command unsandboxed.
