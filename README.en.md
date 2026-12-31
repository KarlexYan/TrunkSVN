# TrunkSVN

<p align="center">
  <a href="README.md">简体中文</a> | <a href="README.zh-TW.md">繁體中文</a> | <b>English</b>
</p>

A free, lightweight, native macOS Subversion (SVN) client built with SwiftUI — designed for modern macOS with native macOS 26/27 Liquid Glass styling and an embedded Finder Sync Extension.

## Features

- **Native, Lightweight & Liquid Glass**: Pure SwiftUI (~7 MB `.app`), instant launch and low memory footprint, featuring native macOS 26/27 Liquid Glass UI and live Light / Dark / System appearance switching.
- **Finder Context Menu & Status Badges**: Embedded sandboxed `Finder Sync Extension` rendering 7 crisp Retina vector overlay badges (Normal, Modified, Added, Deleted, Conflicted, Locked, Unversioned) with automatic parent-folder propagation, plus top-level **SVN Update / SVN Commit…**, a full `TrunkSVN ▸` submenu, and a Finder toolbar button.
- **Complete Working Copy Workflow**: Multi-repo sidebar (drag & drop folders), selective commit (auto-add unversioned & auto-delete missing), commit message history reuse, live output progress sheet, and visual conflict resolution.
- **Built for Real-World SVN Teams**:
  - **One-Click Incremental Patch Package Export**: Select specific revisions or a revision range (`rStart → rEnd`) to export only added/modified files preserving the original directory hierarchy, complete with `CHANGELOG.txt` (including deleted files to clean up) and an optional `.zip` archive.
  - **Full-Featured Repo Browser**: Browse remote repositories without checking out, navigate breadcrumbs, inspect specific revisions, preview files, create folders, copy (branch/tag), move/rename, delete, export, and bookmark URLs.
  - **Cross-Branch / Cross-Revision Compare**: Summarize all differences between any two branches, tags, or revisions (`svn diff --summarize`), inspect side-by-side diffs, and export the diff directly as an incremental patch package.
  - **Multi-Repo Monitor & Menu Bar Helper**: Monitor all local working copies from the macOS menu bar, see local modifications, conflicts, and incoming remote updates at a glance, and receive macOS notifications on new remote commits.
  - **Essential SVN Operations**: Cleanup (vacuum pristines, remove unversioned/ignored), Relocate (server IP/domain/scheme changes), Lock / Steal Lock (`--force`) / Break Lock, Branch/Tag, Switch, Merge (with eligible revision picker & Dry-Run preview), and `svn:ignore` / `svn:externals` property editing.
- **Trilingual UI**: Instant in-app switching between **简体中文**, **繁體中文**, and **English** (or follow macOS system language).
- **macOS Keychain Integration**: Credentials are stored securely in macOS Keychain per repository host, passed via `--password-from-stdin`.

## Requirements

- macOS 14.0 (Sonoma) or later (native Liquid Glass activates automatically on macOS 26/27)
- Subversion CLI (`brew install subversion`)
- To build from source: Xcode or macOS Command Line Tools (`xcode-select --install`)

## Build & Install

```bash
# Run core SVNKit smoke tests against a temporary local repository
swift run SVNKitSmoke

# Build & sign dist/TrunkSVN.app (includes app icon & Finder Sync Extension)
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# Install to /Applications
cp -R dist/TrunkSVN.app /Applications/
```

## Roadmap

- [x] Finder Sync Extension (icon overlay badges & Finder right-click SVN menu)
- [x] Light / Dark / Follow System appearance switcher
- [x] macOS 26/27 Liquid Glass UI redesign
- [ ] External Diff / Merge tool integration (VS Code, Beyond Compare, Kaleidoscope, FileMerge)
- [ ] Patch file (`.patch` / `.diff`) export & apply

## License

[GNU GPL v3.0](LICENSE)
