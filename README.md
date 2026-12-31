# TrunkSVN

<p align="center">
  <b>English</b> | <a href="README.zh-CN.md">简体中文</a> | <a href="README.zh-TW.md">繁體中文</a>
</p>

A free, lightweight, native macOS Subversion (SVN) client built with SwiftUI — inspired by **TortoiseSVN**, designed for modern macOS workflows without requiring Xcode to build.

## Why TrunkSVN?

- **Native & Lightweight**: Pure SwiftUI (~6 MB `.app`), launches instantly with minimal memory footprint.
- **TortoiseSVN-Style Workflow**: Familiar working copy management, status badges, right-click actions, live progress logs, and interactive conflict resolution.
- **Fills the Gaps of IDE SVN Plugins**:
  - **One-Click Incremental Patch Package Export**: Select specific revisions or a revision range (`rStart → rEnd`) to export only added/modified files preserving the original directory hierarchy, complete with `CHANGELOG.txt` (including deleted files to clean up) and an optional `.zip` archive.
  - **Full-Featured Repo Browser**: Browse remote repositories without checking out, navigate breadcrumbs, inspect specific revisions, preview files, create folders, copy (branch/tag), move/rename, delete, export, and bookmark URLs.
  - **Cross-Branch / Cross-Revision Compare**: Summarize all differences between any two branches, tags, or revisions (`svn diff --summarize`), inspect side-by-side diffs, and export the diff directly as an incremental patch package.
  - **Multi-Repo Monitor & Menu Bar Helper**: Monitor all local working copies from the macOS menu bar, see local modifications, conflicts, and incoming remote updates at a glance, and receive macOS notifications when teammates commit new revisions.
  - **Essential SVN Operations**: Cleanup (vacuum pristines, remove unversioned/ignored), Relocate (server IP/domain/scheme changes), Lock / Steal Lock (`--force`) / Break Lock, Branch/Tag, Switch, Merge (with eligible revision picker & Dry-Run preview), and `svn:ignore` / `svn:externals` property editing.
- **Trilingual UI**: Instant in-app switching between **English**, **简体中文**, and **繁體中文** (or follow macOS system language).
- **macOS Keychain Integration**: Credentials are stored securely in macOS Keychain per repository host, passed via `--password-from-stdin`.

## Requirements

- macOS 14.0 (Sonoma) or later
- Subversion CLI (`brew install subversion`)
- To build from source: macOS Command Line Tools (`xcode-select --install`) — **full Xcode is not required**

## Build & Install

```bash
# Run core SVNKit smoke tests against a temporary local repository
swift run SVNKitSmoke

# Build & sign dist/TrunkSVN.app (automatically generates icon and selects compatible SDK)
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# Install to /Applications
cp -R dist/TrunkSVN.app /Applications/
```

## Roadmap

- [x] Finder Sync Extension (icon overlay badges & Finder right-click SVN menu)
- [x] Light / Dark / Follow System appearance switcher
- [ ] External Diff / Merge tool integration (VS Code, Beyond Compare, Kaleidoscope, FileMerge)
- [ ] Patch file (`.patch` / `.diff`) export & apply

## License

[GNU GPL v3.0](LICENSE)
