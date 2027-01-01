# Contributing to TrunkSVN

Thank you for your interest in contributing to **TrunkSVN**!

## Development Environment

- **macOS 14.0+** (macOS 26/27 recommended to verify Liquid Glass styling)
- **Subversion CLI**: `brew install subversion`
- **Toolchain**: Xcode or macOS Command Line Tools (`xcode-select --install`)

## Project Layout

- `Sources/SVNKit/` — Core SwiftPM library: Subversion CLI wrapper, XML parsers, Keychain/Session credential store, line/word-level diff engine, compact tree builder, conflict parser, pre-commit guard, incremental patch export, and trilingual localization (`L10n`).
- `Sources/TrunkSVN/` — Native SwiftUI macOS application (Full Mode + Lite Mode, Liquid Glass UI, Conflict Radar, 3-Way Conflict Editor, Blame/Annotate Heatmap, Repo Browser, Help Center, Onboarding Guide).
- `Sources/TrunkSVNFinderSync/` — Sandboxed macOS Finder Sync Extension (Retina vector overlay badges, adaptive Light/Dark context menu, toolbar actions).
- `Sources/SVNKitSmoke/` — End-to-end smoke test suite against temporary local `svnadmin` repositories.
- `scripts/build_app.sh` — Builds and bundles `dist/TrunkSVN.app` (including `AppIcon.icns`, Finder Sync Extension, and code signing).

## Building & Testing Locally

```bash
# 1. Run core SVNKit end-to-end smoke tests
swift run SVNKitSmoke

# 2. Build & package dist/TrunkSVN.app
./scripts/build_app.sh
```

## Coding & Localization Guidelines

1. **Trilingual UI (`简体中文` / `繁體中文` / `English`)**: Every user-facing string in `Sources/TrunkSVN/` must use `L("简体中文", "English")` (or `L10n.t(...)` inside `Sources/SVNKit/`). Traditional Chinese is generated automatically with terminology rules and can be overridden with `zhHant:` when needed.
2. **Performance First**: Keep heavy file I/O, `svn` subprocess execution, XML parsing, and diff computation off `@MainActor`. Prefer `Equatable` leaf views and precomputed derived state in `WorkingCopyModel`.
3. **Zero External Dependencies**: `TrunkSVN` intentionally has zero third-party Swift package dependencies — please keep it self-contained using Apple system frameworks and the user's local `svn` binary.
4. **Branching**: Keep `main` stable and open feature/fix pull requests from dedicated branches (e.g. `feat/<name>` or `fix/<name>`).

## Submitting a Pull Request

1. Fork the repository and create a branch from `main`.
2. Make sure `swift run SVNKitSmoke` and `./scripts/build_app.sh` both pass cleanly.
3. Keep PRs focused, include screenshots for UI changes, and avoid committing any private server URLs, credentials, or local workspace paths.
