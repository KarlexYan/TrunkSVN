# TrunkSVN

<p align="center">
  <b>简体中文</b> | <a href="README.zh-TW.md">繁體中文</a> | <a href="README.en.md">English</a>
</p>

一款免费、轻量、原生的 macOS Subversion（SVN）图形化客户端，使用 SwiftUI 编写，原生适配 macOS 26/27 Liquid Glass（液态玻璃）设计语言，内置 Finder 右键菜单与文件状态角标扩展。

## 核心特性

- **原生轻量 & Liquid Glass**：纯 SwiftUI 打造（约 7 MB `.app`），秒开低内存；原生支持 macOS 26/27 液态玻璃界面与「浅色 / 深色 / 跟随系统」实时外观切换。
- **Finder 右键菜单与文件状态角标**：内置沙盒化 `Finder Sync Extension`，在 Finder 中直接展示 7 种 Retina 矢量状态角标（正常、已修改、已添加、已删除、冲突、已锁定、未版本化，自动向上级父目录汇总传播），并提供顶层「SVN 更新 / SVN 提交…」与完整 `TrunkSVN ▸` 右键子菜单及工具栏快捷入口。
- **完整工作副本工作流**：多工作副本管理（支持拖入目录添加）、勾选式提交（自动 Add 未版本化 / Delete 丢失项）、历史提交说明复用、实时逐行进度弹窗、可视化冲突解决。
- **补齐 IDE 插件短板**：
  - **一键导出增量变更包**：在日志中多选若干提交或指定版本区间（`r起 → r止`），按原目录结构导出新增/修改文件，自动生成 `CHANGELOG.txt`（附提交记录与需清理的删除清单）并一键打包 `.zip`。
  - **远程仓库浏览器（Repo Browser）**：免检出浏览远程目录、面包屑导航、指定版本查看、预览文件、新建目录、复制建分支/标签、重命名/移动、删除、导出与收藏。
  - **跨分支 / 跨版本差异对比**：基于 `svn diff --summarize` 列出两个分支、标签或版本间的全部差异文件，支持右侧左右对比并一键导出为增量变更包。
  - **多仓库聚合监控 & 菜单栏常驻助手**：在顶部菜单栏聚合查看所有工作副本的本地改动、冲突与远程更新数，支持后台定时静默检查并发出 macOS 系统通知。
  - **顺手的 SVN 运维工具**：Cleanup（释放锁、清理未版本化/忽略文件、压缩 `.svn/pristine`）、Relocate（服务器换 IP/域名重定位）、锁管理（获取锁 / 强制抢锁 / 强制解锁）、Branch/Tag、Switch、Merge（支持查询可合并版本一键勾选 + Dry-Run 预演）、`svn:ignore` / `svn:externals` 属性编辑。
- **三语实时切换**：内置 **简体中文 / 繁體中文 / English**，支持跟随系统或在设置页即时切换，无需重启。
- **macOS 钥匙串凭据管理**：账号密码按主机安全存入 macOS 钥匙串，支持在设置页查看、修改与删除，支持自签名 HTTPS 证书信任。

## 运行环境

- macOS 14.0 及以上（macOS 26/27 自动开启 Liquid Glass 视觉效果）
- Subversion 命令行工具：`brew install subversion`
- 从源码编译：Xcode 或 macOS Command Line Tools（`xcode-select --install`）

## 编译与安装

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

- [x] Finder Sync 扩展（Finder 图标状态角标 + 右键 SVN 菜单与工具栏快捷入口）
- [x] 浅色 / 深色 / 跟随系统外观主题切换
- [x] macOS 26/27 Liquid Glass 视觉适配
- [ ] 外部 Diff / 合并工具集成（VS Code、Beyond Compare、Kaleidoscope、FileMerge）
- [ ] `.patch` / `.diff` 补丁导出与应用

## 开源协议

[GNU GPL v3.0](LICENSE)
