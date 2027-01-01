# TrunkSVN

<p align="center">
  <a href="README.md">简体中文</a> | <a href="README.zh-TW.md">繁體中文</a> | <b>English</b>
</p>

A free, lightweight, native macOS Subversion (SVN) client built with SwiftUI — designed for modern macOS with native macOS 26/27 Liquid Glass styling and an embedded Finder Sync Extension.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/changes-diff.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/changes-diff-light.png">
    <img alt="TrunkSVN Working Copy & Side-by-Side Diff" src="docs/screenshots/changes-diff.png" width="100%">
  </picture>
</p>

## Features

- **Native, Lightweight, Liquid Glass & Dual Workspace Modes**: Pure SwiftUI (~10 MB `.app`), instant launch and low memory footprint, featuring native macOS 26/27 Liquid Glass UI, live Light / Dark / System appearance switching, and instant **Full Mode / Lite Mode (IDE Companion)** toggling (`⇧⌘L`) — tailored for IntelliJ IDEA users who only need core SVN operations, Finder badges & context menu, Repo Browser, Compact Tree, Word Diff, and `ignore-on-commit` without extra workbench clutter.
- **Finder Context Menu & Status Badges**: Embedded sandboxed `Finder Sync Extension` rendering 7 crisp Retina vector overlay badges (Normal, Modified, Added, Deleted, Conflicted, Locked, Unversioned) with automatic parent-folder propagation, adaptive Light/Dark 2x Retina menu icons, top-level **SVN Update / SVN Commit…**, a context-aware `TrunkSVN ▸` submenu, and a Finder toolbar button.
- **Complete Working Copy Workflow**:
  - Multi-repo sidebar (drag & drop folders) with zero-latency real-time sync of local change, conflict, and incoming update counts;
  - **Compact Directory Tree & Flat Views**: Toggle between flat and compact tree views that automatically collapse single-child folder chains (e.g. `server/src/main/java/.../util`), complete with tri-state folder checkboxes (checked / mixed / unchecked) and right-click batch actions on entire directories;
  - **Word-Level Side-by-Side Diff**: Inline token highlighting for changed lines, plus toggles for **Changes Only**, **Ignore Whitespace**, and **Line Wrap vs. Synchronized Horizontal Scroll** (with pinned line numbers), backed by off-main-thread precomputation and a 48-entry LRU cache;
  - Selective commit (auto-add unversioned & auto-delete missing), batch right-click actions across all checked items, quick commit prefix chips (`feat:`, `fix:`, `refactor:`, `docs:`, `chore:`), commit message history reuse, and live output progress sheet;
  - **Pre-Commit Guard**: Automatically scans checked files before committing to catch unresolved conflict markers (`<<<<<<<`), secrets or local-only configs (`.env`, `*.key`, `local.properties`), oversized files (configurable threshold), and debug statements — letting you one-click move configs to `ignore-on-commit` or commit only safe items;
  - **Multi-Task Custom Changelists & `ignore-on-commit`**: Right-click tracked files to create collapsible custom changelist groups (complete with tri-state checkboxes, one-click **"Only"** group selection, rename, and ungroup), alongside the built-in *Ignore on Commit* (`ignore-on-commit`) group that is never auto-checked or counted in warning badges — backed 100% by native `svn changelist` for seamless interoperability with IntelliJ IDEA, other SVN clients, and the CLI.
- **Pre-Update Conflict Radar & Built-in Conflict Merge Editor**:
  - **Conflict Radar (Pre-Update Preview)**: Click the blue `↓N` badge in the sidebar or header (or the toolbar antenna icon) to scan incoming remote updates before pulling — likely conflicts where both local and remote changed are pinned in orange, with live **"My Local vs. Remote HEAD"** word-level diffs and one-click **"Pull Safe Items Only"**;
  - **Built-in Conflict Merge Editor & External Editor Integration**: Built-in monospace code conflict editor (`<<<<<<< / ======= / >>>>>>>` highlighting, jump-to-next, undo/redo, lossless UTF-8 / GB18030 saving, remaining-marker warnings) plus a visual per-hunk merge view, direct tree-conflict editing, and one-click external IDE launch (IntelliJ IDEA, VS Code, Cursor, Xcode, etc.).
- **Built for Real-World SVN Teams**:
  - **Line-by-Line Annotation (`svn blame` / Annotate + Heatmap)**: Launch a dedicated annotation window from Changes, Log changed-files, or directly inside **Repo Browser (no checkout required)** — featuring a recency heatmap (blue → teal → orange, plus green for local uncommitted lines), click-to-highlight sibling lines with live commit message inspection, Ignore Whitespace (`-x -w`), and one-click **Annotate `rN-1`** to step back past refactoring commits.
  - **One-Click Incremental Patch Package Export**: Select specific revisions or a revision range (`rStart → rEnd`) to export only added/modified files preserving the original directory hierarchy, complete with `CHANGELOG.txt` (including deleted files to clean up) and an optional `.zip` archive.
  - **Full-Featured Repo Browser**: Browse remote repositories without checking out, navigate breadcrumbs, inspect specific revisions, preview files, create folders, copy (branch/tag), move/rename, delete, export, and **bookmark URLs with custom aliases** — with automatic decoding of UTF-8 / non-ASCII URLs in the address bar, breadcrumbs, and history.
  - **Cross-Branch / Cross-Revision Compare**: Summarize all differences between any two branches, tags, or revisions (`svn diff --summarize`), inspect side-by-side diffs, and export the diff directly as an incremental patch package.
  - **Multi-Repo Monitor & Menu Bar Helper**: Monitor all local working copies from the macOS menu bar, see local modifications, conflicts, and incoming remote updates at a glance, receive macOS notifications on new remote commits, and toggle the menu bar icon on/off anytime in Settings.
  - **Essential SVN Operations**: Cleanup (vacuum pristines, remove unversioned/ignored), Relocate (server IP/domain/scheme changes), Lock / Steal Lock (`--force`) / Break Lock, Branch/Tag, Switch, Merge (with eligible revision picker & Dry-Run preview), and `svn:ignore` / `svn:externals` property editing.
- **Enterprise Compatibility & Secure Credential Management**:
  - **Legacy HTTPS / TLS 1.0–1.1 Support**: Built-in OpenSSL 3 compatibility config (enabled by default; modern servers still negotiate TLS 1.3 first) to connect smoothly to older corporate VisualSVN / HTTPS servers, plus one-click untrusted/self-signed certificate trust;
  - **macOS Keychain & One-Click Local Code Signing**: Credentials are stored in macOS Login Keychain by default with in-memory session caching (plus a zero-disk *Session Only* mode). For open-source builds without an Apple Developer ID, built-in **One-Click Local Code Signing** creates a 10-year local certificate in your Login Keychain and signs the app without Xcode or CLI commands — eliminating repeated Keychain prompts across upgrades.
- **Built-in Help Center, Interactive Onboarding & In-App GitHub Updater**: Launches a 6-step interactive guide on first run, includes a searchable 8-topic Help Center (`⌘?`), and automatically checks GitHub Releases for new versions with release notes and one-click download.
- **Trilingual UI**: Instant in-app switching between **简体中文**, **繁體中文**, and **English** (or follow macOS system language).

## Screenshots

| Dark Mode (Liquid Glass) | Light Mode (Liquid Glass) |
| :---: | :---: |
| ![Dark Mode: Changes, Side-by-Side Diff & ignore-on-commit](docs/screenshots/changes-diff.png) | ![Light Mode: Changes, Side-by-Side Diff & ignore-on-commit](docs/screenshots/changes-diff-light.png) |

| Built-in Conflict Editor (3-Way Highlighting & Per-Hunk Merge) | Commit Log & Incremental Patch Package Export |
| :---: | :---: |
| ![Built-in Conflict Merge Editor](docs/screenshots/conflict-editor.png) | ![Commit Log & Incremental Patch Export](docs/screenshots/log-history.png) |

**Repo Browser (UTF-8 / Non-ASCII URL Decoding)**

![Repo Browser](docs/screenshots/repo-browser.png)

## Requirements

- macOS 14.0 (Sonoma) or later (native Liquid Glass activates automatically on macOS 26/27)
- Subversion CLI (`brew install subversion`)
- To build from source: Xcode or macOS Command Line Tools (`xcode-select --install`)

## Download & Install

### Option 1: Prebuilt Binary (Recommended, Apple Silicon)

1. Download the latest `TrunkSVN-v*-macOS-arm64.zip` from [GitHub Releases](https://github.com/KarlexYan/TrunkSVN/releases/latest).
2. Unzip and move `TrunkSVN.app` into `/Applications`.
3. Because open-source builds are not notarized with a paid Apple Developer account, clear the quarantine attribute before the first launch:

```bash
xattr -cr /Applications/TrunkSVN.app
```

> **Tip**: After launching, open **Settings → Credentials** and click **Set Up Local Signing…** once so macOS Login Keychain keeps trusting TrunkSVN across future updates without repeated password prompts.

### Option 2: Build from Source (Apple Silicon & Intel Mac)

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

- [ ] Local Stash / Shelf (Git-stash style) and `.patch` / `.diff` export & apply
- [ ] External third-party Diff / Merge tool integration (Beyond Compare, Kaleidoscope, FileMerge)
- [ ] Homebrew Cask formula

## License

[GNU GPL v3.0](LICENSE)
