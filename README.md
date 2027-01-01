# TrunkSVN

<p align="center">
  <b>简体中文</b> | <a href="README.zh-TW.md">繁體中文</a> | <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/KarlexYan/TrunkSVN/releases/latest"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/KarlexYan/TrunkSVN?include_prereleases&style=flat-square&color=0a84ff"></a>
  <a href="https://github.com/KarlexYan/TrunkSVN/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/KarlexYan/TrunkSVN/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14%2B%20%7C%20Liquid%20Glass%2026%2F27-007aff?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/SwiftUI-Zero%20Dependencies-f05138?style=flat-square&logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-GPL%20v3-34c759?style=flat-square"></a>
</p>

<p align="center">
  一款免费、开源、纯原生的高性能 macOS Subversion（SVN）图形化客户端。<br>
  零第三方依赖、约 12 MB 原生 SwiftUI 应用，原生适配 macOS 26/27 Liquid Glass 液态玻璃设计语言，内置 Finder 扩展、更新前冲突雷达、内置三方冲突合并器、逐行代码追溯热力图与「完整 / 精简」双模式切换。
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/zh-Hans/changes-diff.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/zh-Hans/changes-diff-light.png">
    <img alt="TrunkSVN 工作副本变更、多任务分组与词级左右 Diff" src="docs/screenshots/zh-Hans/changes-diff.png" width="100%">
  </picture>
</p>

## 为什么选择 TrunkSVN？

macOS 上的 SVN 工具要么年久失修、要么昂贵臃肿，或者对企业内网旧版 HTTPS、中文路径与日常发版痛点水土不服。**TrunkSVN** 专为现代 macOS 与真实企业团队协作打造：

- **纯原生高性能架构（零第三方依赖）**：约 12 MB 原生 SwiftUI + AppKit，秒开低内存；持久化工作副本状态缓存（切换项目 0ms 瞬切）、O(1) 派生索引与缓存压缩目录树、并发双端 Diff 拉取（日志与跨分支对比 2x 提速）、后台预热 + 64 项预渲染 LRU Diff 缓存、全后台 I/O 与 XML 解析，即使面对大型 Java/Vue 企业项目也丝滑流畅。
- **原生 Liquid Glass & 双工作模式（`⇧⌘L`）**：原生适配 macOS 26/27 悬浮液态玻璃侧边栏与居中胶囊工具栏，支持浅色 / 深色 / 跟随系统实时切换；一键在 **「完整模式」** 与 **「精简模式（IDEA 伴侣）」** 间无损切换，重度 IDE 用户也能享受极简清爽体验。
- **本地优先 & 零遥测隐私保障**：所有操作直连本机 `svn` CLI 与你的私有服务器，**零数据统计、零第三方中转**；内置企业旧版 TLS 1.0–1.1 兼容与一键本机代码签名，彻底告别开源版钥匙串反复弹窗。

## 核心亮点

### 1. 日常工作副本效率拉满
- **平铺 / 压缩目录树双视图**：一键将深层单链空目录自动压缩为单行（如 `src/main/java/com/acme/commerce/service`），支持目录级**三态勾选框**（全选 / 半选 / 不选）与右键文件夹批量还原、更新、忽略。
- **词级高亮并排 Diff**：修改行以深红 / 深绿精准高亮真正改动的词块，支持 **仅差异**、**忽略空白**（过滤纯缩进噪音）及 **自动换行 / 固定行号同步横向滚动**，支持 `上一处 / 下一处` 快速跳转。
- **多任务自定义变更列表 & `ignore-on-commit`**：同时推进多个需求或热修时，右键已版本化文件即可「新建分组并移入…」，每个分组自带三态勾选框与一键 **「仅勾本组」**；内置 `ignore-on-commit` 折叠分组收纳本机私有配置（永不自动勾选、不计入红点、不把 Finder 父目录标红）。底层 100% 走原生 `svn changelist`，与 IntelliJ IDEA 与命令行无缝互通。
- **批量勾选右键 & 快捷提交**：勾选多个文件后右键自动合并批量生效并标注件数；提供 `feat:` / `fix:` / `refactor:` / `docs:` / `chore:` 快捷前缀胶囊与最近 25 条历史提交说明复用；提交时自动 Add 未版本化项、Delete 丢失项，并提供实时逐行输出与可取消进度弹窗。

### 2. 更新前与提交前双保险
- **更新前「冲突雷达」（Conflict Radar）**：点击侧边栏或顶部蓝色 `↓N` 徽章（或工具栏天线图标），更新前提前扫描远程改动，将「本地与远程同时修改」的高危冲突文件置顶标橙，直接预览 **「我的本地改动 vs 远程 HEAD」** 词级 Diff，并支持一键 **「仅拉取安全项（跳过冲突）」**。
- **提交前「防呆安检」（Pre-Commit Guard）**：提交前毫秒级自动扫描勾选文件，拦截残留冲突标记（`<<<<<<<`）、疑似密钥或本机私有配置（`.env`、`*.key`、`local.properties` 等）、超大文件（阈值可自定义）与调试打印语句（`System.out.println`、`console.log`、`debugger` 等），支持一键移入 `ignore-on-commit` 或跳过风险项仅提交安全文件。
- **内置 3-Way 冲突合并编辑器 + 外部 IDE 联动**：内置原生等宽代码编辑器（高亮 `<<<<<<< / ||||||| / ======= / >>>>>>>` 冲突块、跳转下一处、撤销/重做、UTF-8 / GB18030 原编码无损保存）与 **「逐块合并」** 面板（每块一键采用我的 / 采用他人 / 保留双方），同时自动识别并一键唤起 IntelliJ IDEA / VS Code / Cursor / Xcode 等外部编辑器。

### 3. 补齐 IDE 插件短板的团队利器
- **逐行代码追溯（`svn blame` / Annotate + 热力图）**：支持从变更列表、日志变更文件以及**远程仓库浏览器（免检出直接追溯远程文件）**一键打开；左侧按修改时间冷暖热力图着色（蓝→青→橙，绿标本地未提交行），点击任意行高亮同版本所有代码并展示完整提交说明，支持「忽略空白（`-x -w`）」与一键 **「回溯到 `rN-1`」** 穿透格式化/重构提交追查原作者。
- **一键导出增量变更包**：在日志中多选提交或指定版本区间（`r起 → r止`），按原目录结构导出所有新增/修改文件，自动生成含删除清单的 `CHANGELOG.txt` 并可一键打成 `.zip`，上线发补丁省心省力。
- **远程仓库浏览器（`⌘B`）& 跨分支对比**：免检出浏览远程目录、历史版本号时光机、预览文件、远程新建目录/建分支/打标签/重命名/删除/导出、**自定义收藏别名**，地址栏与面包屑自动解码中文 URL；支持基于 `svn diff --summarize` 跨分支/跨版本列出全部差异并一键导出增量包。
- **Finder 右键菜单与实时文件状态角标**：内置沙盒化 `Finder Sync Extension`，渲染 7 种 Retina 矢量角标（正常、修改、新增、删除、冲突、锁定、未版本化，自动向上汇总父目录），提供自适应系统深浅色的 2x Retina 菜单图标、顶层「SVN 更新 / SVN 提交…」与上下文感知的 `TrunkSVN ▸` 子菜单（自动跟随完整/精简模式与三语实时切换）。
- **多仓库监控 & 运维工具箱**：顶部状态栏聚合监控所有工作副本的本地改动、冲突与远程更新（支持后台定时静默检查与 macOS 通知，也可随时关闭）；内置 Cleanup（释放锁、压缩 `.svn/pristine`）、Relocate、Lock / Steal / Break、Branch / Tag、Switch、Merge（可合并版本查询 + Dry-Run 预演）与 `svn:ignore` / `svn:externals` 属性管理。

### 4. 企业兼容、本地签名与新手友好
- **企业旧版 HTTPS / TLS 1.0–1.1 开箱直连**：内置 OpenSSL 3 兼容配置（默认开启，现代服务器仍优先协商 TLS 1.3），无需折腾环境即可连接企业老版 VisualSVN，支持一键信任内网自签名证书。
- **macOS 钥匙串 + 一键本机代码签名**：凭据由 macOS 登录钥匙串安全托管（另提供零落盘的「仅本次运行记住」模式）；针对免付费开发者证书的开源分发版，内置 **「一键配置本机签名」**（无需 Xcode 或命令行，自动生成 10 年期本机证书并重签应用，升级新版顶部横幅一键沿用），彻底告别钥匙串反复弹窗。
- **6 步交互式新手指引 + 9 章节帮助中心（`⌘?`）+ 软件内自动更新**：首次启动自动引导上手，内置可全文搜索的三语帮助手册（含 **Git → SVN 概念对照表** 与 **常见问题排错 FAQ**），并内置 GitHub Releases 自动检查更新。

## 完整模式 vs 精简模式（`⇧⌘L` 实时切换）

> 如果你平时主要在 IntelliJ IDEA 里操作代码，只想用一个清爽的 macOS 伴侣工具补齐 Finder 扩展、远程仓库浏览和基础提交更新，按 `⇧⌘L` 即可秒切 **精简模式**：

| 功能模块 | 完整模式（Full） | 精简模式（Lite · IDEA 伴侣） |
| :--- | :---: | :---: |
| 更新 / 提交 / 还原 / 添加 / 删除 / 日志 / Cleanup / Relocate / 属性 / 导出 | ✅ | ✅ |
| Finder 状态角标 & 右键菜单（随模式自动精简） | ✅ | ✅ |
| 远程仓库浏览器（中文 URL 自动解码 + 自定义别名收藏） | ✅ | ✅ |
| 平铺 / 压缩目录树、词级并排 Diff、`ignore-on-commit` | ✅ | ✅ |
| 外部编辑器解冲突、三语实时切换、外观切换、自动检查更新 | ✅ | ✅ |
| 更新前冲突雷达、提交前防呆安检、多任务自定义变更列表 | ✅ | 隐藏 |
| 逐行 Blame 热力图、增量变更包、跨分支对比、内置 3-Way 编辑器 | ✅ | 隐藏 |
| Branch / Tag / Switch / Merge、锁管理、顶部状态栏后台监控 | ✅ | 隐藏 |

## 界面预览

| 深色模式（多任务变更列表 + 词级 Diff + `ignore-on-commit`） | 浅色模式（压缩目录树 + 三态文件夹勾选 + 词级 Diff） |
| :---: | :---: |
| ![深色模式：工作副本变更、多任务分组与词级 Diff](docs/screenshots/zh-Hans/changes-diff.png) | ![浅色模式：压缩目录树与词级 Diff](docs/screenshots/zh-Hans/changes-diff-light.png) |

| 更新前冲突雷达（预计冲突预警 + 本地 vs HEAD Diff + 仅拉取安全项） | 内置 3-Way 冲突合并编辑器（冲突块高亮 + 逐块合并） |
| :---: | :---: |
| ![更新前冲突雷达](docs/screenshots/zh-Hans/conflict-radar.png) | ![内置 3-Way 冲突合并编辑器](docs/screenshots/zh-Hans/conflict-editor.png) |

| 逐行代码追溯（Blame / Annotate + 时间热力图 + 回溯 `rN-1`） | 提交历史日志 & 一键导出增量变更包 |
| :---: | :---: |
| ![逐行代码追溯与热力图](docs/screenshots/zh-Hans/blame-heatmap.png) | ![提交历史日志与增量变更包导出](docs/screenshots/zh-Hans/log-history.png) |

**远程仓库浏览器（中文路径自动解码 + 自定义收藏别名）**

![远程仓库浏览器](docs/screenshots/zh-Hans/repo-browser.png)

## 常用快捷键

| 快捷键 | 功能 | 快捷键 | 功能 |
| :---: | :--- | :---: | :--- |
| `⌘ U` | SVN 更新当前工作副本 | `⌘ ↩` | 提交已勾选的改动 |
| `⌘ R` | 刷新当前状态 | `⇧ ⌘ L` | 完整模式 / 精简模式实时切换 |
| `⌘ N` | 检出远程仓库（Checkout） | `⌘ O` | 打开本地工作副本 |
| `⌘ B` | 打开远程仓库浏览器 | `⌘ 0` | 显示 / 回到主窗口 |
| `⌘ ,` | 打开偏好设置 | `⌘ ?` | 打开内置帮助文档（含 FAQ） |

## 运行环境

- **macOS 14.0（Sonoma）及以上**（macOS 26/27 自动启用原生 Liquid Glass 效果）
- **Subversion CLI**：`brew install subversion`
- **从源码编译**：Xcode 或 macOS Command Line Tools（`xcode-select --install`）

## 下载与安装

### 方式一：直接下载预编译版本（推荐，Apple Silicon）

1. 前往 [GitHub Releases](https://github.com/KarlexYan/TrunkSVN/releases/latest) 下载最新 `TrunkSVN-v*-macOS-arm64.zip`。
2. 解压并将 `TrunkSVN.app` 拖入「应用程序（`/Applications`）」。
3. 由于免费开源版本未使用付费 Apple Developer 证书公证，首次打开前请在终端执行一次以下命令清除系统下载隔离属性：

```bash
xattr -cr /Applications/TrunkSVN.app
```

> **省心提示**：首次启动后，建议在 **设置（`⌘,`）→ 账号与凭据** 中点击一次 **「一键配置本机签名…」**，让 macOS 登录钥匙串长期稳定信任 TrunkSVN，后续升级新版不再反复弹出钥匙串密码框。

### 方式二：从源码编译（支持 Apple Silicon 与 Intel Mac）

```bash
git clone https://github.com/KarlexYan/TrunkSVN.git
cd TrunkSVN

# 1. 运行核心层冒烟测试（自动创建临时本地 svnadmin 仓库验证 16 组场景）
swift run SVNKitSmoke

# 2. 编译并打包为 dist/TrunkSVN.app（含应用图标、Finder 扩展与本机签名）
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 3. 安装到「应用程序」
cp -R dist/TrunkSVN.app /Applications/
```

## 项目架构

```text
TrunkSVN/
├── Sources/
│   ├── SVNKit/              # 独立 SwiftPM 核心引擎：svn CLI 封装、XML 解析、Keychain、词级 Diff、压缩树、防呆安检、增量导出、三语 L10n
│   ├── TrunkSVN/            # 原生 SwiftUI + AppKit macOS 界面（完整/精简双模式、Liquid Glass、冲突雷达、冲突编辑器、Blame 热力图、帮助中心）
│   ├── TrunkSVNFinderSync/  # 沙盒化 Finder Sync 扩展（Retina 矢量角标、自适应深浅色右键菜单）
│   └── SVNKitSmoke/         # 基于临时本地 svnadmin 仓库的 16 组端到端冒烟测试
└── scripts/                 # build_app.sh（图标生成、打包与签名）& release.sh（一键发版）
```

## 后续计划

- [ ] 本地变更暂存架（类 Git Stash）与 `.patch` / `.diff` 补丁导出与应用
- [ ] 外部三方 Diff / 合并工具直连（Beyond Compare、Kaleidoscope、FileMerge）
- [ ] Homebrew Cask 一键安装

## 参与贡献与安全隐私

- 欢迎提交 Issue 与 Pull Request！开发约定与提交流程请参阅 [CONTRIBUTING.md](CONTRIBUTING.md)。
- 本地优先架构与安全漏洞披露机制请参阅 [SECURITY.md](SECURITY.md)。

## 开源协议

[GNU GPL v3.0](LICENSE)
