# Contributing to Current

Start with the [build instructions](README.md#build-and-install) and [code map](docs/development.md#where-to-make-changes).

## Reporting a bug

Include your macOS version, Mac architecture, Current version or commit, transfer type, steps to reproduce, expected result and actual result. A small local fixture or public sample is ideal. For browser issues include the browser version and whether the extension was active.

Redact personal filenames, IP addresses, signed URLs, cookies, tracker passkeys and login details. Never attach a queue database, Keychain export or private media. For security issues, use GitHub's private vulnerability reporting option if available. Otherwise request a private contact channel without posting sensitive details.

## Making a change

1. Create a branch from the latest source and keep each change focused.
2. Edit shared browser code in `Browser/Extension/`. The build recreates the platform copies.
3. Add a regression test under `Tests/`. Prefer generated fixtures and loopback servers. Keep public-site checks separate.
4. Run `./build.sh`, `Tests/run.sh` and `git diff --check`. Mention any skipped checks in your pull request.
5. Update the guide for visible behavior changes. Include expected behavior, tests and sanitized screenshots for UI changes.

Keep app bundles, disk images, signing files and local environments out of commits. For dependency changes, update the pins and check the generated third-party inventory after a full build.
