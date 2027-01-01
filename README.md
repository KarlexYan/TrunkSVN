# TrunkSVN

<p align="center">
  <b>简体中文</b> | <a href="README.zh-TW.md">繁體中文</a> | <a href="README.en.md">English</a>
</p>

一款免费、轻量、原生的 macOS Subversion（SVN）图形化客户端，使用 SwiftUI 编写，原生适配 macOS 26/27 Liquid Glass（液态玻璃）设计语言，内置 Finder 右键菜单与文件状态角标扩展。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/changes-diff.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/changes-diff-light.png">
    <img alt="TrunkSVN 工作副本变更与左右差异对比" src="docs/screenshots/changes-diff.png" width="100%">
  </picture>
</p>

## 核心特性

- **原生轻量 & Liquid Glass & 双工作模式**：纯 SwiftUI 打造（约 10 MB `.app`），秒开低内存；原生支持 macOS 26/27 液态玻璃界面与「浅色 / 深色 / 跟随系统」实时外观切换；内置 **「完整模式 / 精简模式（IDEA 伴侣）」一键实时切换（`⇧⌘L`）**——重度 IDEA 用户切到精简模式即可隐藏分支合并、锁管理、冲突雷达、防呆安检、自定义分组、Blame、增量包、跨分支对比及状态栏常驻监控，只保留最清爽的核心 SVN 操作、Finder 扩展、仓库浏览器、压缩目录树、词级 Diff 与 `ignore-on-commit`。
- **Finder 右键菜单与文件状态角标**：内置沙盒化 `Finder Sync Extension`，在 Finder 中直接展示 7 种 Retina 矢量状态角标（正常、已修改、已添加、已删除、冲突、已锁定、未版本化，自动向上级父目录汇总传播），并提供自适应系统深浅色模式的 2x Retina 图标、顶层「SVN 更新 / SVN 提交…」与完整 `TrunkSVN ▸` 右键子菜单（按选中对象上下文智能过滤菜单项）及工具栏快捷入口。
- **完整工作副本工作流**：
  - 多工作副本侧边栏管理（支持拖入目录添加），本地修改、冲突与远程更新角标 0 延迟实时同步；
  - **压缩目录树 / 平铺双视图**：过滤栏一键切换树形目录视图，自动把单层空目录压缩成一行（如 `server/src/main/java/.../util`），支持目录级三态勾选框（全选 / 半选 / 不选）及直接右键文件夹批量还原、更新或忽略；
  - **词级高亮并排 Diff**：修改行以深红 / 深绿精准标出变动的词块，支持「仅差异」「忽略空白」（屏蔽缩进格式化噪音）与「自动换行 / 固定行号同步横向滚动」开关，后台线程预计算 + 48 项 LRU 缓存秒切文件零卡顿；
  - 勾选式提交（自动 Add 未版本化 / Delete 丢失项）、变更列表多选勾选右键批量操作、快捷提交前缀胶囊（`feat:` / `fix:` / `refactor:` / `docs:` / `chore:`）、历史提交说明复用与实时逐行进度弹窗；
  - **提交前防呆安检（Pre-Commit Guard）**：点击提交前毫秒级自动扫描勾选文件，精准拦截残留冲突标记（`<<<<<<<`）、疑似密钥/本地私有配置（`.env`、`*.key`、`local.properties` 等）、超大文件（阈值可自定义）与常见调试打印语句；支持一键移入 `ignore-on-commit` 或跳过风险项仅提交其余安全文件；
  - **多任务自定义变更列表 & `ignore-on-commit`**：右键已版本化文件可随时「新建分组并移入…」将并行开发的多个需求/热修拆分成独立可折叠分组（自带三态勾选框、一键 **「仅勾本组」**、重命名与解散），同时内置「提交时忽略 (`ignore-on-commit`)」分组（默认永不勾选、不计入侧边栏红点与 Finder 父目录标红）；底层 100% 走原生 `svn changelist`，与 IntelliJ IDEA、命令行及其他 SVN 客户端无缝互通。
- **更新前「冲突雷达」& 内置冲突合并编辑器**：
  - **冲突雷达（更新前预览）**：点击侧边栏或头部蓝色 `↓N` 徽章（或工具栏天线图标），更新前先扫描远程待拉取清单，将「本地与远程同时修改」的高危冲突文件置顶标橙，支持直接预览「我的本地改动 vs 远程 HEAD」词级 Diff，并可一键 **「仅拉取安全项（跳过冲突）」**；
  - **内置冲突合并编辑器 + 外部编辑器集成**：冲突解决对话框内置原生等宽代码编辑器（高亮 `<<<<<<< / ======= / >>>>>>>` 冲突块、快速跳转下一处、撤销/重做、UTF-8 / GB18030 原编码无损保存与残留标记提醒）与「逐块合并」可视化面板，同时支持树冲突直接编辑及一键切换外部编辑器（自动识别 IntelliJ IDEA / VS Code / Cursor / Xcode 等）。
- **补齐 IDE 插件短板**：
  - **逐行代码追溯（`svn blame` / Annotate + 热力图）**：支持在变更列表、日志变更文件以及**仓库浏览器（免检出直接追溯远程文件）**一键打开独立代码追溯窗口；按修改时间冷暖热力图着色（蓝→青→橙，绿标本地未提交行），点击任意行高亮同版本代码并展示完整提交说明，支持「忽略空白（`-x -w`）」与一键 **「回溯到 `rN-1`」** 穿透格式化/重构提交追查原作者。
  - **一键导出增量变更包**：在日志中多选若干提交或指定版本区间（`r起 → r止`），按原目录结构导出新增/修改文件，自动生成 `CHANGELOG.txt`（附提交记录与需清理的删除清单）并一键打包 `.zip`。
  - **远程仓库浏览器（Repo Browser）**：免检出浏览远程目录、面包屑导航、指定版本查看、预览文件、新建目录、复制建分支/标签、重命名/移动、删除、导出与**自定义别名收藏**，地址栏/面包屑/历史记录自动解码显示中文 URL。
  - **跨分支 / 跨版本差异对比**：基于 `svn diff --summarize` 列出两个分支、标签或版本间的全部差异文件，支持右侧左右对比并一键导出为增量变更包。
  - **多仓库聚合监控 & 顶部状态栏助手**：在顶部菜单栏聚合查看所有工作副本的本地改动、冲突与远程更新数，支持后台定时静默检查与 macOS 系统通知，并可在设置中随时开关状态栏图标。
  - **顺手的 SVN 运维工具**：Cleanup（释放锁、清理未版本化/忽略文件、压缩 `.svn/pristine`）、Relocate（服务器换 IP/域名重定位）、锁管理（获取锁 / 强制抢锁 / 强制解锁）、Branch/Tag、Switch、Merge（支持查询可合并版本一键勾选 + Dry-Run 预演）、`svn:ignore` / `svn:externals` 属性编辑。
- **企业环境兼容与安全凭据管理**：
  - **旧版 HTTPS / TLS 1.0–1.1 兼容**：内置 OpenSSL 3 兼容配置（默认开启，现代服务器仍优先协商 TLS 1.3），开箱直连企业旧版 VisualSVN 等 HTTPS 仓库，支持一键信任自签名/异常证书；
  - **macOS 钥匙串 + 一键本机代码签名**：凭据默认由 macOS 登录钥匙串安全托管（带进程内内存缓存，另提供「仅本次运行记住、退出即清空」零落盘模式）；针对免 Apple Developer ID 的开源分发版，内置 **「一键配置本机代码签名」**（无需 Xcode 或命令行，自动生成 10 年期本机专属证书并重签应用，升级新版一键沿用），彻底解决系统钥匙串反复弹窗问题。
- **内置帮助文档、新手操作指引 & 软件内自动检查更新**：首次打开自动弹出 6 步交互式操作指引，内置可搜索 8 章节三语帮助中心（`⌘?`）；支持自动静默或手动检查 GitHub 最新 Release，弹窗展示更新日志并一键下载安装包。
- **三语实时切换**：内置 **简体中文 / 繁體中文 / English**，支持跟随系统或在设置页即时切换，无需重启。

## 界面预览

| 深色模式（Liquid Glass） | 浅色模式（Liquid Glass） |
| :---: | :---: |
| ![深色模式：工作副本变更、左右 Diff 与 ignore-on-commit](docs/screenshots/changes-diff.png) | ![浅色模式：工作副本变更、左右 Diff 与 ignore-on-commit](docs/screenshots/changes-diff-light.png) |

| 内置冲突合并编辑器（3-Way 高亮 + 逐块合并） | 提交历史日志与增量变更包导出 |
| :---: | :---: |
| ![内置冲突合并编辑器](docs/screenshots/conflict-editor.png) | ![提交历史日志与增量变更包导出](docs/screenshots/log-history.png) |

**远程仓库浏览器（Repo Browser，自动解码中文 URL）**

![远程仓库浏览器](docs/screenshots/repo-browser.png)

## 运行环境

- macOS 14.0 及以上（macOS 26/27 自动开启 Liquid Glass 视觉效果）
- Subversion 命令行工具：`brew install subversion`
- 从源码编译：Xcode 或 macOS Command Line Tools（`xcode-select --install`）

## 下载与安装

### 方式一：直接下载预编译版本（推荐，Apple Silicon）

1. 前往 [GitHub Releases](https://github.com/KarlexYan/TrunkSVN/releases/latest) 下载最新 `TrunkSVN-v*-macOS-arm64.zip`。
2. 解压并将 `TrunkSVN.app` 拖入「应用程序（`/Applications`）」。
3. 由于开源版本未使用付费 Apple Developer 证书公证，首次打开前请在终端执行以下命令清除系统下载隔离属性：

```bash
xattr -cr /Applications/TrunkSVN.app
```

> **提示**：首次启动后，建议在 **设置 → 账号与凭据** 中点击一次 **「一键配置本机签名…」**，即可让 macOS 登录钥匙串长期稳定信任 TrunkSVN，后续升级新版本也不再反复弹出钥匙串密码框。

### 方式二：从源码编译（支持 Apple Silicon 与 Intel Mac）

```bash
# 运行核心层冒烟测试（自动建临时本地仓库验证）
swift run SVNKitSmoke

# 编译并打包为 dist/TrunkSVN.app（含图标、Finder Sync 扩展与本地签名）
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 安装到「应用程序」
cp -R dist/TrunkSVN.app /Applications/
```

## 后续计划

- [ ] 本地变更暂存架（类 Git Stash）与 `.patch` / `.diff` 补丁导出与应用
- [ ] 外部三方 Diff / 合并工具直连（Beyond Compare、Kaleidoscope、FileMerge）
- [ ] Homebrew Cask 一键安装

## 开源协议

[GNU GPL v3.0](LICENSE)
