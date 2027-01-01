# TrunkSVN

<p align="center">
  <a href="README.md">简体中文</a> | <a href="README.zh-TW.md">繁體中文</a> | <b>English</b>
</p>

<p align="center">
  <a href="https://github.com/KarlexYan/TrunkSVN/releases/latest"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/KarlexYan/TrunkSVN?include_prereleases&style=flat-square&color=0a84ff"></a>
  <a href="https://github.com/KarlexYan/TrunkSVN/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/KarlexYan/TrunkSVN/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14%2B%20%7C%20Liquid%20Glass%2026%2F27-007aff?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/SwiftUI-Zero%20Dependencies-f05138?style=flat-square&logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-GPL%20v3-34c759?style=flat-square"></a>
</p>

<p align="center">
  A free, open-source, high-performance native macOS Subversion (SVN) client.<br>
  Zero third-party dependencies (~12 MB SwiftUI app), native macOS 26/27 Liquid Glass styling, embedded Finder Sync Extension, Pre-Update Conflict Radar, Built-in 3-Way Conflict Editor, Line-by-Line Blame Heatmap, and instant Full / Lite Mode switching.
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/changes-diff.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/changes-diff-light.png">
    <img alt="TrunkSVN Working Copy Changes, Multi-Task Changelists & Word-Level Diff" src="docs/screenshots/en/changes-diff.png" width="100%">
  </picture>
</p>

## Why TrunkSVN?

Subversion clients on macOS are often outdated, paid, or sluggish on large corporate repositories. **TrunkSVN** is built from scratch for modern macOS and real-world enterprise SVN teams:

- **Pure Native Performance (Zero Dependencies)**: ~12 MB pure SwiftUI + AppKit bundle with instant launch and low memory usage. Persistent working-copy state caching (0ms sidebar switching), O(1) derived indexing & memoized compact directory trees, concurrent two-sided Diff fetching (2× faster remote log & branch diffs), background prewarming with a 64-entry pre-rendered LRU Diff cache, and off-main-thread I/O & XML parsing.
- **Native Liquid Glass & Dual Workspace Modes (`⇧⌘L`)**: Built for macOS 26/27 Liquid Glass sidebars and centered glass toolbars with live Light / Dark / System switching. Toggle seamlessly between **Full Mode** and **Lite Mode (IDE Companion)** anytime — ideal for IntelliJ IDEA users who want a clean, zero-clutter SVN companion.
- **Local-First & Zero Telemetry**: Every command runs directly through your local `svn` CLI to your own server — **no analytics, no proxies, no cloud**. Includes built-in legacy TLS 1.0–1.1 compatibility and one-click local code signing so Keychain never nags across updates.

## Key Highlights

### 1. Fast, Ergonomic Working Copy Workflow
- **Flat & Compact Directory Tree Views**: Automatically collapse single-child folder chains (e.g. `src/main/java/com/acme/commerce/service`) into one clean row, complete with **tri-state folder checkboxes** (checked / mixed / unchecked) and right-click batch revert, update, or ignore on entire directories.
- **Word-Level Side-by-Side Diff**: Inline token highlighting for modified lines, plus toggles for **Changes Only**, **Ignore Whitespace** (filter pure indentation noise), and **Line Wrap vs. Synchronized Horizontal Scroll** with pinned line numbers and next/previous hunk navigation.
- **Multi-Task Custom Changelists & `ignore-on-commit`**: Juggling a feature and an urgent hotfix? Right-click tracked files to create collapsible custom changelists with tri-state checkboxes and one-click **"Only"** scoped selection. Built-in `ignore-on-commit` keeps local configs out of commits and red badges. Backed 100% by native `svn changelist` for full interoperability with IntelliJ IDEA and the `svn` CLI.
- **Batch Context Menu & Quick Commit**: Check multiple files and right-click any checked row for batch actions with item counts; quick commit prefix chips (`feat:`, `fix:`, `refactor:`, `docs:`, `chore:`) and recent 25-message history; auto-adds unversioned items, auto-deletes missing items, and streams live cancellable output.

### 2. Safety Nets Before Both Update & Commit
- **Pre-Update Conflict Radar**: Click the blue `↓N` badge in the sidebar or header (or the toolbar antenna icon) to scan incoming updates before pulling — likely conflicts where both local and remote changed are pinned in orange, with live **"My Local vs. Remote HEAD"** word-level diffs and one-click **"Pull Safe Items Only"**.
- **Pre-Commit Guard**: Sub-millisecond static scan before every commit to catch stray conflict markers (`<<<<<<<`), secrets or local configs (`.env`, `*.key`, `local.properties`), oversized files (configurable MB limit), and debug statements (`System.out.println`, `console.log`, `debugger`) — with one-click move to `ignore-on-commit` or commit safe files only.
- **Built-In 3-Way Conflict Merge Editor + External IDE Launch**: Native monospace code editor (`<<<<<<< / ||||||| / ======= / >>>>>>>` highlighting, jump-to-next, undo/redo, lossless UTF-8 / GB18030 saving) plus a visual **Per-Hunk Merge** tab (Use Mine / Use Theirs / Keep Both), and one-click launch into IntelliJ IDEA, VS Code, Cursor, or Xcode.

### 3. Power Tools Beyond IDE Plugins
- **Line-by-Line Annotation (`svn blame` / Annotate + Heatmap)**: Open a dedicated annotation window from Changes, Log changed-files, or directly in **Repo Browser (no checkout required)**. Features a recency heatmap (cool blue → teal → warm orange, plus green for local uncommitted edits), click-to-highlight sibling lines with commit message inspection, Ignore Space (`-x -w`), and one-click **Annotate `rN-1`** to step back past refactoring commits.
- **One-Click Incremental Patch Package Export**: Multi-select revisions in Log (or enter `rStart → rEnd`) to export only added/modified files preserving the original folder hierarchy, complete with `CHANGELOG.txt` (including deleted paths) and an optional `.zip` archive.
- **Remote Repo Browser (`⌘B`) & Cross-Branch Compare**: Explore remote repositories without checking out, inspect any historical revision, preview files, mkdir/copy/move/delete/export remotely, and save **custom bookmark aliases** with automatic UTF-8 / non-ASCII URL decoding. Compare any two branches, tags, or revisions (`svn diff --summarize`) side by side and export diffs directly as patch packages.
- **Finder Sync Extension**: Embedded sandboxed extension rendering 7 crisp Retina vector overlay badges (Normal, Modified, Added, Deleted, Conflicted, Locked, Unversioned — with parent-folder propagation while `ignore-on-commit` never turns parent folders red), adaptive Light/Dark 2x Retina icons, top-level **SVN Update / SVN Commit…**, and a context-aware `TrunkSVN ▸` submenu synced live with Full/Lite mode and UI language.
- **Multi-Repo Monitor & Maintenance Toolkit**: Optional macOS menu bar monitor with silent remote polling and notifications; full SVN maintenance suite including Cleanup (release locks, vacuum `.svn/pristine`), Relocate, Lock / Steal / Break, Branch / Tag, Switch, Merge (eligible revision picker + Dry-Run preview), and `svn:ignore` / `svn:externals` property editing.

### 4. Enterprise Compatibility, Local Signing & Built-In Docs
- **Legacy Corporate HTTPS / TLS 1.0–1.1 Ready**: Built-in OpenSSL 3 compatibility config (enabled by default; modern servers still negotiate TLS 1.3 first) for older corporate VisualSVN servers, plus one-click self-signed certificate trust.
- **macOS Keychain & One-Click Local Code Signing**: Stores credentials securely in macOS Login Keychain (or zero-disk *Session Only* mode in RAM). Built-in **One-Click Local Code Signing** creates a 10-year local certificate in your Login Keychain without Xcode or CLI commands and offers one-click re-signing after upgrades — eliminating repeated Keychain prompts.
- **Interactive Onboarding, 9-Topic Help Center (`⌘?`) & Auto-Updater**: 6-step guided tour on first launch, searchable trilingual Help Center (with a **Git → SVN Quick Mapping** and **FAQ & Troubleshooting**), built-in GitHub Release update checker, and instant **简体中文 / 繁體中文 / English** switching.

## Full Mode vs. Lite Mode (`⇧⌘L`)

> Live inside IntelliJ IDEA and only want a crisp macOS companion for Finder badges, Repo Browser, and core SVN actions? Press `⇧⌘L` anytime to toggle **Lite Mode**:

| Feature Area | Full Mode | Lite Mode (IDE Companion) |
| :--- | :---: | :---: |
| Update / Commit / Revert / Add / Delete / Log / Cleanup / Relocate / Properties / Export | ✅ | ✅ |
| Finder Overlay Badges & Context Menu (auto-streamlined in Lite Mode) | ✅ | ✅ |
| Remote Repo Browser (UTF-8 URL decoding + custom bookmark aliases) | ✅ | ✅ |
| Flat / Compact Directory Tree, Word-Level Diff, `ignore-on-commit` | ✅ | ✅ |
| External Conflict Resolver, Trilingual UI, Themes, In-App Auto-Updater | ✅ | ✅ |
| Conflict Radar, Pre-Commit Guard, Multi-Task Custom Changelists | ✅ | Hidden |
| Blame Heatmap, Incremental Patch Export, Cross-Branch Compare, 3-Way Code Editor | ✅ | Hidden |
| Branch / Tag / Switch / Merge, Locks, Menu Bar Monitor & Background Polling | ✅ | Hidden |

## Screenshots

| Dark Mode (Multi-Task Changelist + Word Diff + `ignore-on-commit`) | Light Mode (Compact Tree + Tri-State Folder Checkboxes + Word Diff) |
| :---: | :---: |
| ![Dark Mode: Working Copy, Changelists & Word Diff](docs/screenshots/en/changes-diff.png) | ![Light Mode: Compact Directory Tree & Word Diff](docs/screenshots/en/changes-diff-light.png) |

| Pre-Update Conflict Radar (Likely Conflicts + Local vs. HEAD Diff + Pull Safe Only) | Built-In 3-Way Conflict Merge Editor (Highlighting + Per-Hunk Merge) |
| :---: | :---: |
| ![Pre-Update Conflict Radar](docs/screenshots/en/conflict-radar.png) | ![Built-In 3-Way Conflict Merge Editor](docs/screenshots/en/conflict-editor.png) |

| Line-by-Line Annotation (`svn blame` Heatmap + `rN-1` Step-Back) | Commit Log & One-Click Incremental Patch Package Export |
| :---: | :---: |
| ![Line-by-Line Blame Heatmap](docs/screenshots/en/blame-heatmap.png) | ![Commit Log & Incremental Patch Export](docs/screenshots/en/log-history.png) |

**Remote Repo Browser (UTF-8 Path Decoding + Custom Bookmark Aliases)**

![Remote Repo Browser](docs/screenshots/en/repo-browser.png)

## Keyboard Shortcuts

| Shortcut | Action | Shortcut | Action |
| :---: | :--- | :---: | :--- |
| `⌘ U` | SVN Update Working Copy | `⌘ ↩` | Commit Checked Changes |
| `⌘ R` | Refresh Status | `⇧ ⌘ L` | Toggle Full / Lite Mode |
| `⌘ N` | Checkout Repository | `⌘ O` | Open Local Working Copy |
| `⌘ B` | Open Repo Browser | `⌘ 0` | Show Main Window |
| `⌘ ,` | Open Settings | `⌘ ?` | Open Help Center & FAQ |

## Requirements

- **macOS 14.0 (Sonoma) or later** (native Liquid Glass activates automatically on macOS 26/27)
- **Subversion CLI**: `brew install subversion`
- **Build from source**: Xcode or macOS Command Line Tools (`xcode-select --install`)

## Download & Install

### Option 1: Prebuilt Binary (Recommended, Apple Silicon)

1. Download the latest `TrunkSVN-v*-macOS-arm64.zip` from [GitHub Releases](https://github.com/KarlexYan/TrunkSVN/releases/latest).
2. Unzip and move `TrunkSVN.app` into `/Applications`.
3. Because free open-source builds are not notarized with a paid Apple Developer account, clear the quarantine attribute once before first launch:

```bash
xattr -cr /Applications/TrunkSVN.app
```

> **Tip**: After launching, open **Settings (`⌘,`) → Credentials** and click **Set Up Local Signing…** once so macOS Login Keychain trusts TrunkSVN across future upgrades without repeated password prompts.

### Option 2: Build from Source (Apple Silicon & Intel Mac)

```bash
git clone https://github.com/KarlexYan/TrunkSVN.git
cd TrunkSVN

# 1. Run all 16 end-to-end SVNKit smoke tests against a temporary svnadmin repo
swift run SVNKitSmoke

# 2. Build & sign dist/TrunkSVN.app (AppIcon, Finder Sync Extension & signing)
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 3. Install to /Applications
cp -R dist/TrunkSVN.app /Applications/
```

## Architecture

```text
TrunkSVN/
├── Sources/
│   ├── SVNKit/              # Standalone SwiftPM core: svn CLI wrapper, XML parsers, Keychain, word-level diff, compact tree, pre-commit guard, patch export, trilingual L10n
│   ├── TrunkSVN/            # Native SwiftUI + AppKit macOS app (Full/Lite modes, Liquid Glass, Conflict Radar, 3-Way Editor, Blame Heatmap, Help Center)
│   ├── TrunkSVNFinderSync/  # Sandboxed Finder Sync Extension (Retina vector overlay badges, adaptive Light/Dark context menu)
│   └── SVNKitSmoke/         # 16 end-to-end smoke tests using temporary local svnadmin repositories
└── scripts/                 # build_app.sh (icon generation, bundling & signing) & release.sh (automated GitHub Releases)
```

## Roadmap

- [ ] Local Stash / Shelf (Git-stash style) and `.patch` / `.diff` export & apply
- [ ] External third-party Diff / Merge tool integration (Beyond Compare, Kaleidoscope, FileMerge)
- [ ] Homebrew Cask formula

## Contributing & Security

- Issues and pull requests are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.
- See [SECURITY.md](SECURITY.md) for our local-first privacy architecture and security reporting policy.

## License

[GNU GPL v3.0](LICENSE)
