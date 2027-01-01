# TrunkSVN 开发与发版规范

## 架构概览
- `Sources/SVNKit/`：核心 SVN 引擎（命令行封装、XML 解析、Keychain 凭据、行级 Diff、增量导出、三语本地化 `L10n`），独立成 SwiftPM library，便于后续扩展 Xcode Finder Sync Extension。
- `Sources/TrunkSVN/`：原生 SwiftUI macOS 界面（macOS 14+）。所有面向用户的文案均需通过 `L("简体中文", "English")`（或 `L10n.t(...)`）实现简/繁/英三语支持。
- `Sources/SVNKitSmoke/`：本地 `svnadmin` 仓库端到端冒烟测试。

## 本地编译注意
- 无完整 Xcode、仅有 Command Line Tools 27.2 时，需自动回退到 `MacOSX26.x` SDK（`scripts/build_app.sh` 与 `scripts/release.sh` 已自动处理）。

## 发版流程（强制约定）
1. 版本号按递增阶段推进：`0.1.x-alpha` → `0.1.0-beta` → `1.0.0-rc.x` → `1.0.0`。
2. **功能冻结与分支策略（自 `v1.0.0-rc.1` 起生效）**：
   - `main` 分支自 `v1.0.0-rc.1` 起进入 **功能冻结（Feature Freeze）** 状态，仅合入 Bug 修复、稳定性与交互微调（发 `1.0.0-rc.x` 直至 `1.0.0` 正式版）；
   - 后续任何新功能开发**必须从 `main` 拉取独立新分支（如 `feat/<feature-name>`）进行**，不得直接在 `main` 上新增功能。
3. 发新版本时**统一使用 `./scripts/release.sh <version> "<更新说明>"`**（或在调用 GitHub Release API 时必须满足同等条件）：
   - 先跑通 `swift run SVNKitSmoke`；
   - 通过 `./scripts/build_app.sh` 构建并签名 `dist/TrunkSVN.app`，打包 `dist/TrunkSVN-v<version>-macOS-arm64.zip` 并写入 SHA-256；
   - 创建 GitHub Release 时**始终设为 `Latest`（`prerelease: false`, `make_latest: "true"`）**，使仓库首页右侧栏直接展示最新版本的下载入口；
   - 自动附带上一版本到当前版本的 `Full Changelog` 对比链接。
