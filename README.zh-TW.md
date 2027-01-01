# TrunkSVN

<p align="center">
  <a href="README.md">简体中文</a> | <b>繁體中文</b> | <a href="README.en.md">English</a>
</p>

一款免費、輕量、原生的 macOS Subversion（SVN）圖形化用戶端，採用 SwiftUI 開發，原生支援 macOS 26/27 Liquid Glass 設計語言，內建 Finder 右鍵選單與檔案狀態角標延伸功能。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/changes-diff.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/changes-diff-light.png">
    <img alt="TrunkSVN 工作副本變更與左右差異對比" src="docs/screenshots/changes-diff.png" width="100%">
  </picture>
</p>

## 核心特色

- **原生輕量、Liquid Glass 與雙工作模式**：純 SwiftUI 打造（約 10 MB `.app`），啟動迅速、低記憶體佔用；支援 macOS 26/27 液態玻璃介面與「淺色 / 深色 / 跟隨系統」即時外觀切換；內建 **「完整模式 / 精簡模式（IDEA 伴侶）」一鍵即時切換（`⇧⌘L`）**——主力在 IDEA 開發的使用者切換精簡模式即可隱藏分支合併、鎖定管理、衝突雷達、防呆安檢、自訂分組、Blame、增量包、跨分支對比與狀態列常駐監控，只留最清爽的核心 SVN 操作、Finder 延伸功能、倉庫瀏覽器、壓縮目錄樹、詞級 Diff 與 `ignore-on-commit`。
- **Finder 右鍵選單與狀態角標**：內建沙盒化 `Finder Sync Extension`，於 Finder 直接顯示 7 種 Retina 向量狀態角標（正常、已修改、已新增、已刪除、衝突、已鎖定、未版本控管，並自動向上層父目錄彙總），提供自適應系統深淺色模式的 2x Retina 圖示、頂層「SVN 更新 / SVN 提交…」與完整 `TrunkSVN ▸` 右鍵子選單（依選取對象自動過濾無效項目）及工具列入口。
- **完整工作副本工作流**：
  - 多工作副本側邊欄管理（支援拖放檔案夾新增），本機改動、衝突與遠端更新角標零延遲即時同步；
  - **壓縮目錄樹 / 平鋪雙檢視**：篩選列一鍵切換樹狀目錄檢視，自動將單層空目錄壓縮成一行（如 `server/src/main/java/.../util`），支援目錄級三態勾選框（全選 / 半選 / 不選）與直接右鍵檔案夾批次還原、更新或忽略；
  - **詞級標亮並排 Diff**：修改行以深紅 / 深綠精準標示變動詞塊，支援「僅差異」「忽略空白」（屏蔽縮排格式化雜訊）與「自動換行 / 固定行號同步水平捲動」開關，背景執行緒預先計算＋48 項 LRU 快取秒切檔案零卡頓；
  - 勾選式提交（自動 Add 未版本控管 / Delete 遺失項目）、變更清單多選勾選右鍵批次操作、快捷提交前綴膠囊（`feat:` / `fix:` / `refactor:` / `docs:` / `chore:`）、歷史提交訊息重用與即時逐行進度視窗；
  - **提交前防呆安檢（Pre-Commit Guard）**：點擊提交前毫秒級自動掃描勾選檔案，精準攔截殘留衝突標記（`<<<<<<<`）、疑似金鑰/本機私有組態（`.env`、`*.key`、`local.properties` 等）、超大檔案（門檻可自訂）與常見除錯列印語句；支援一鍵移入 `ignore-on-commit` 或略過風險項僅提交其餘安全檔案；
  - **多任務自訂變更清單與 `ignore-on-commit`**：右鍵已版本控管檔案可隨時「建立分組並移入…」將並行開發的多個需求/熱修拆成獨立可摺疊分組（內建三態勾選框、一鍵 **「僅勾本組」**、重新命名與解散），同時內建「提交時忽略 (`ignore-on-commit`)」分組（預設永不勾選、不計入側邊欄紅點與 Finder 父目錄標紅）；底層 100% 採用原生 `svn changelist`，與 IntelliJ IDEA、命令列及其他 SVN 用戶端無縫互通。
- **更新前「衝突雷達」與內建衝突合併編輯器**：
  - **衝突雷達（更新前預覽）**：點擊側邊欄或頂部藍色 `↓N` 徽章（或工具列天線圖示），更新前先掃描遠端待拉取清單，將「本機與遠端同時修改」的高危衝突檔案置頂標橘，支援直接預覽「我的本機改動 vs 遠端 HEAD」詞級 Diff，並可一鍵 **「僅拉取安全項（略過衝突）」**；
  - **內建衝突合併編輯器＋外部編輯器整合**：衝突解決對話框內建原生等寬程式碼編輯器（標亮 `<<<<<<< / ======= / >>>>>>>` 衝突區塊、快速跳轉下一處、復原/重做、UTF-8 / GB18030 原編碼無損儲存與殘留標記提醒）與「逐塊合併」視覺化面板，同時支援樹衝突直接編輯與一鍵切換外部編輯器（自動偵測 IntelliJ IDEA / VS Code / Cursor / Xcode 等）。
- **補足 IDE 外掛短板**：
  - **逐行程式碼追溯（`svn blame` / Annotate + 熱力圖）**：支援於變更清單、日誌變更檔案以及**遠端倉庫瀏覽器（免檢出直接追溯遠端檔案）**一鍵開啟獨立追溯視窗；依修改時間冷暖熱力圖著色（藍→青→橘，綠標本機未提交行），點擊任意行標亮同版本程式碼並顯示完整提交訊息，支援「忽略空白（`-x -w`）」與一鍵 **「回溯到 `rN-1`」** 穿透格式化/重構提交追查原作者。
  - **一鍵匯出增量變更包**：在日誌中多選提交或指定版本區間（`r起 → r止`），按原目錄結構匯出新增/修改檔案，自動產生 `CHANGELOG.txt`（含提交紀錄與需清理的刪除清單）並可同步封裝為 `.zip` 壓縮檔。
  - **遠端倉庫瀏覽器（Repo Browser）**：無需檢出即可瀏覽遠端目錄、麵包屑導覽、指定版本檢視、預覽檔案、建立檔案夾、複製建立分支/標籤、重新命名/移動、刪除、匯出與**自訂別名書籤收藏**，網址列/麵包屑/歷史紀錄自動解碼顯示中文 URL。
  - **跨分支 / 跨版本差異對比**：基於 `svn diff --summarize` 列出任意兩個分支、標籤或版本間的全部差異檔案，支援左右並排比對並一鍵匯出為增量變更包。
  - **多倉庫聚合監控與頂部狀態列助手**：於頂部選單列即時掌握所有工作副本的本機改動、衝突與遠端更新數，支援背景定時靜默檢查並推播 macOS 系統通知，並可於設定中隨時開關狀態列圖示。
  - **完整 SVN 維運工具**：Cleanup（釋放鎖、清理未版本化/忽略檔案、壓縮 `.svn/pristine` 快取）、Relocate（伺服器更換 IP/網域重定位）、鎖定管理（取得鎖 / 強制搶鎖 / 強制解鎖）、Branch/Tag、Switch、Merge（支援查詢可合併版本與 Dry-Run 預演）、`svn:ignore` / `svn:externals` 屬性編輯。
- **企業環境相容與安全憑證管理**：
  - **舊版 HTTPS / TLS 1.0–1.1 相容**：內建 OpenSSL 3 相容組態（預設開啟，現代伺服器仍優先協商 TLS 1.3），開箱直連企業舊版 VisualSVN 等 HTTPS 倉庫，支援一鍵信任自簽/異常憑證；
  - **macOS 鑰匙圈＋一鍵本機程式碼簽章**：憑證預設由 macOS 登入鑰匙圈安全託管（含行程內記憶體快取，另提供「僅本次執行記住、結束即清除」零落碟模式）；針對免 Apple Developer ID 的開源發行版，內建 **「一鍵設定本機程式碼簽章」**（無需 Xcode 或命令列，自動產生 10 年期本機專屬憑證並重新簽章，升級新版一鍵沿用），徹底解決系統鑰匙圈反覆彈窗問題。
- **內建幫助文件、新手操作指引與軟體內自動檢查更新**：首次開啟自動彈出 6 步互動式操作指引，內建可搜尋 8 章節三語幫助中心（`⌘?`）；支援自動靜默或手動檢查 GitHub 最新 Release，視窗顯示更新日誌並一鍵下載安裝包。
- **三語即時切換**：內建 **简体中文 / 繁體中文 / English**，支援跟隨系統或於設定中即時切換，無需重新啟動。

## 介面預覽

| 深色模式（Liquid Glass） | 淺色模式（Liquid Glass） |
| :---: | :---: |
| ![深色模式：工作副本變更、左右 Diff 與 ignore-on-commit](docs/screenshots/changes-diff.png) | ![淺色模式：工作副本變更、左右 Diff 與 ignore-on-commit](docs/screenshots/changes-diff-light.png) |

| 內建衝突合併編輯器（3-Way 標亮＋逐塊合併） | 提交歷史日誌與增量變更包匯出 |
| :---: | :---: |
| ![內建衝突合併編輯器](docs/screenshots/conflict-editor.png) | ![提交歷史日誌與增量變更包匯出](docs/screenshots/log-history.png) |

**遠端倉庫瀏覽器（Repo Browser，自動解碼中文 URL）**

![遠端倉庫瀏覽器](docs/screenshots/repo-browser.png)

## 系統需求

- macOS 14.0 以上（macOS 26/27 自動啟用 Liquid Glass 視覺效果）
- Subversion 命令列工具：`brew install subversion`
- 從原始碼編譯：Xcode 或 macOS Command Line Tools（`xcode-select --install`）

## 下載與安裝

### 方式一：直接下載預編譯版本（推薦，Apple Silicon）

1. 前往 [GitHub Releases](https://github.com/KarlexYan/TrunkSVN/releases/latest) 下載最新 `TrunkSVN-v*-macOS-arm64.zip`。
2. 解壓縮並將 `TrunkSVN.app` 拖入「應用程式（`/Applications`）」。
3. 由於開源版本未使用付費 Apple Developer 憑證公證，首次開啟前請於終端機執行以下指令清除系統下載隔離屬性：

```bash
xattr -cr /Applications/TrunkSVN.app
```

> **提示**：首次啟動後，建議至 **設定 → 帳號與憑證** 點擊一次 **「一鍵配置本機簽名…」**，即可讓 macOS 登入鑰匙圈長期穩定信任 TrunkSVN，後續升級新版本也不再反覆彈出鑰匙圈密碼視窗。

### 方式二：從原始碼編譯（支援 Apple Silicon 與 Intel Mac）

```bash
# 執行核心層冒煙測試（自動建立暫存本機倉庫驗證）
swift run SVNKitSmoke

# 編譯並封裝為 dist/TrunkSVN.app（含圖示、Finder 延伸功能與本機簽章）
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 安裝至「應用程式」
cp -R dist/TrunkSVN.app /Applications/
```

## 後續規劃

- [ ] 本機變更暫存架（類 Git Stash）與 `.patch` / `.diff` 修補檔匯出與套用
- [ ] 外部第三方 Diff / 合併工具直連（Beyond Compare、Kaleidoscope、FileMerge）
- [ ] Homebrew Cask 一鍵安裝

## 授權條款

[GNU GPL v3.0](LICENSE)
