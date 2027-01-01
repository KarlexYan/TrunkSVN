# TrunkSVN

<p align="center">
  <a href="README.md">简体中文</a> | <b>繁體中文</b> | <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/KarlexYan/TrunkSVN/releases/latest"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/KarlexYan/TrunkSVN?include_prereleases&style=flat-square&color=0a84ff"></a>
  <a href="https://github.com/KarlexYan/TrunkSVN/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/KarlexYan/TrunkSVN/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14%2B%20%7C%20Liquid%20Glass%2026%2F27-007aff?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/SwiftUI-Zero%20Dependencies-f05138?style=flat-square&logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/License-GPL%20v3-34c759?style=flat-square"></a>
</p>

<p align="center">
  一款免費、開源、純原生的高效能 macOS Subversion（SVN）圖形化用戶端。<br>
  零第三方相依套件、約 12 MB 原生 SwiftUI 應用程式，原生支援 macOS 26/27 Liquid Glass 液態玻璃設計語言，內建 Finder 延伸功能、更新前衝突雷達、內建三方衝突合併器、逐行程式碼追溯熱力圖與「完整 / 精簡」雙模式切換。
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/zh-Hant/changes-diff.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/zh-Hant/changes-diff-light.png">
    <img alt="TrunkSVN 工作副本變更、多任務分組與詞級左右 Diff" src="docs/screenshots/zh-Hant/changes-diff.png" width="100%">
  </picture>
</p>

## 為什麼選擇 TrunkSVN？

macOS 上的 SVN 工具往往年久失修、昂貴臃腫，或對企業內部舊版 HTTPS、中文路徑與日常上線痛點水土不服。**TrunkSVN** 專為現代 macOS 與真實企業團隊協作打造：

- **純原生高效能架構（零第三方相依）**：約 12 MB 原生 SwiftUI + AppKit，啟動迅速且極低記憶體佔用；持久化工作副本狀態快取（切換專案 0ms 瞬切）、O(1) 衍生索引與快取壓縮目錄樹、雙端並行 Diff 拉取（日誌與跨分支對比 2 倍提速）、背景預熱＋64 項預先繪製 LRU Diff 快取、全背景 I/O 與 XML 解析，面對大型企業專案依然流暢跟手。
- **原生 Liquid Glass 與雙工作模式（`⇧⌘L`）**：原生支援 macOS 26/27 懸浮液態玻璃側邊欄與置中膠囊工具列，支援淺色 / 深色 / 跟隨系統即時切換；一鍵於 **「完整模式」** 與 **「精簡模式（IDEA 伴侶）」** 間無損切換，重度 IDE 開發者也能享有零干擾的清爽體驗。
- **本機優先與零遙測隱私承諾**：所有操作直接透過本機 `svn` CLI 連線至你的私有伺服器，**零數據統計、零第三方中轉**；內建企業舊版 TLS 1.0–1.1 相容與一鍵本機程式碼簽章，徹底告別開源版鑰匙圈反覆彈窗。

## 核心亮點

### 1. 日常工作副本效率全面升級
- **平鋪 / 壓縮目錄樹雙檢視**：一鍵將深層單鏈空目錄自動壓縮為單行（如 `src/main/java/com/acme/commerce/service`），支援目錄級**三態勾選框**（全選 / 半選 / 不選）及右鍵檔案夾批次還原、更新、忽略。
- **詞級標亮並排 Diff**：修改行以深紅 / 深綠精準標示真正變動的詞塊，支援 **僅差異**、**忽略空白**（屏蔽純縮排雜訊）與 **自動換行 / 固定行號同步水平捲動**，支援 `上一處 / 下一處` 快速跳轉。
- **多任務自訂變更清單與 `ignore-on-commit`**：同時開發多項需求或熱修時，右鍵已版本控管檔案即可「建立分組並移入…」，每個分組內建三態勾選框與一鍵 **「僅勾本組」**；內建 `ignore-on-commit` 摺疊分組收納本機私有組態（永不自動勾選、不計入紅點、不將 Finder 父目錄標紅）。底層 100% 採用原生 `svn changelist`，與 IntelliJ IDEA 與命令列無縫互通。
- **批次勾選右鍵與快捷提交**：勾選多個檔案後右鍵自動合併批次生效並標示件數；提供 `feat:` / `fix:` / `refactor:` / `docs:` / `chore:` 快捷前綴膠囊與最近 25 筆歷史提交訊息重用；提交時自動 Add 未版本控管項目、Delete 遺失項目，並提供即時逐行輸出與可取消進度視窗。

### 2. 更新前與提交前雙重防線
- **更新前「衝突雷達」（Conflict Radar）**：點擊側邊欄或頂部藍色 `↓N` 徽章（或工具列天線圖示），更新前先掃描遠端改動，將「本機與遠端同時修改」的高危衝突檔案置頂標橘，直接預覽 **「我的本機改動 vs 遠端 HEAD」** 詞級 Diff，並支援一鍵 **「僅拉取安全項（略過衝突）」**。
- **提交前「防呆安檢」（Pre-Commit Guard）**：提交前毫秒級自動掃描勾選檔案，精準攔截殘留衝突標記（`<<<<<<<`）、疑似金鑰或本機私有組態（`.env`、`*.key`、`local.properties` 等）、超大檔案（門檻可自訂）與除錯列印語句（`System.out.println`、`console.log`、`debugger` 等），支援一鍵移入 `ignore-on-commit` 或略過風險項僅提交安全檔案。
- **內建 3-Way 衝突合併編輯器＋外部 IDE 聯動**：內建原生等寬程式碼編輯器（標亮 `<<<<<<< / ||||||| / ======= / >>>>>>>` 衝突區塊、跳轉下一處、復原/重做、UTF-8 / GB18030 原編碼無損儲存）與 **「逐塊合併」** 面板（每塊一鍵採用我的 / 採用他人 / 保留雙方），並自動偵測且一鍵喚起 IntelliJ IDEA / VS Code / Cursor / Xcode 等外部編輯器。

### 3. 補足 IDE 外掛短板的團隊利器
- **逐行程式碼追溯（`svn blame` / Annotate + 熱力圖）**：支援從變更清單、日誌變更檔案以及**遠端倉庫瀏覽器（免檢出直接追溯遠端檔案）**一鍵開啟；左側依修改時間冷暖熱力圖著色（藍→青→橘，綠標本機未提交行），點擊任意行標亮同版本程式碼並顯示完整提交訊息，支援「忽略空白（`-x -w`）」與一鍵 **「回溯到 `rN-1`」** 穿透格式化/重構提交追查原作者。
- **一鍵匯出增量變更包**：於日誌中多選提交或指定版本區間（`r起 → r止`），按原目錄結構匯出所有新增/修改檔案，自動產生含刪除清單的 `CHANGELOG.txt` 並一鍵封裝 `.zip`，發補丁上線必備。
- **遠端倉庫瀏覽器（`⌘B`）與跨分支對比**：免檢出瀏覽遠端目錄、歷史版本時光機、預覽檔案、遠端建立檔案夾/建立分支/標籤/重新命名/刪除/匯出、**自訂書籤別名**，網址列與麵包屑自動解碼中文 URL；支援基於 `svn diff --summarize` 跨分支/跨版本列出全部差異並一鍵匯出增量包。
- **Finder 右鍵選單與即時狀態角標**：內建沙盒化 `Finder Sync Extension`，繪製 7 種 Retina 向量角標（正常、修改、新增、刪除、衝突、鎖定、未版本化，自動向上彙總父目錄），提供自適應系統深淺色的 2x Retina 選單圖示、頂層「SVN 更新 / SVN 提交…」與上下文感知的 `TrunkSVN ▸` 子選單（自動隨完整/精簡模式與三語即時切換）。
- **多倉庫監控與維運工具箱**：頂部狀態列彙總監控所有工作副本的本機改動、衝突與遠端更新（支援背景定時靜默檢查與 macOS 通知，亦可隨時關閉）；內建 Cleanup（釋放鎖、壓縮 `.svn/pristine`）、Relocate、Lock / Steal / Break、Branch / Tag、Switch、Merge（可合併版本查詢＋Dry-Run 預演）與 `svn:ignore` / `svn:externals` 屬性編輯。

### 4. 企業相容、本機簽章與新手友善
- **企業舊版 HTTPS / TLS 1.0–1.1 開箱直連**：內建 OpenSSL 3 相容組態（預設開啟，現代伺服器仍優先協商 TLS 1.3），無需手動調整系統即可連線企業舊版 VisualSVN，支援一鍵信任內網自簽憑證。
- **macOS 鑰匙圈＋一鍵本機程式碼簽章**：憑證由 macOS 登入鑰匙圈安全託管（另提供零落碟的「僅本次執行記住」模式）；針對免付費開發者憑證的開源發行版，內建 **「一鍵設定本機簽章」**（無需 Xcode 或命令列，自動產生 10 年期本機憑證並重新簽章，升級新版頂部橫幅一鍵沿用），徹底解決鑰匙圈反覆彈窗。
- **6 步互動式新手指引＋9 章節幫助中心（`⌘?`）＋軟體內自動更新**：首次啟動自動引導上手，內建可全文搜尋的三語幫助手冊（含 **Git → SVN 概念對照表** 與 **常見問題排錯 FAQ**），並內建 GitHub Releases 自動檢查更新。

## 完整模式 vs 精簡模式（`⇧⌘L` 即時切換）

> 如果你平時主要在 IntelliJ IDEA 內操作程式碼，只想搭配一個清爽的 macOS 伴侶工具補足 Finder 延伸功能、遠端倉庫瀏覽與基礎提交更新，按 `⇧⌘L` 即可秒切 **精簡模式**：

| 功能模組 | 完整模式（Full） | 精簡模式（Lite · IDEA 伴侶） |
| :--- | :---: | :---: |
| 更新 / 提交 / 還原 / 新增 / 刪除 / 日誌 / Cleanup / Relocate / 屬性 / 匯出 | ✅ | ✅ |
| Finder 狀態角標與右鍵選單（隨模式自動精簡） | ✅ | ✅ |
| 遠端倉庫瀏覽器（中文 URL 自動解碼＋自訂別名書籤） | ✅ | ✅ |
| 平鋪 / 壓縮目錄樹、詞級並排 Diff、`ignore-on-commit` | ✅ | ✅ |
| 外部編輯器解衝突、三語即時切換、外觀切換、自動檢查更新 | ✅ | ✅ |
| 更新前衝突雷達、提交前防呆安檢、多任務自訂變更清單 | ✅ | 隱藏 |
| 逐行 Blame 熱力圖、增量變更包、跨分支對比、內建 3-Way 編輯器 | ✅ | 隱藏 |
| Branch / Tag / Switch / Merge、鎖定管理、頂部狀態列背景監控 | ✅ | 隱藏 |

## 介面預覽

| 深色模式（多任務變更清單＋詞級 Diff＋`ignore-on-commit`） | 淺色模式（壓縮目錄樹＋三態檔案夾勾選＋詞級 Diff） |
| :---: | :---: |
| ![深色模式：工作副本變更、多任務分組與詞級 Diff](docs/screenshots/zh-Hant/changes-diff.png) | ![淺色模式：壓縮目錄樹與詞級 Diff](docs/screenshots/zh-Hant/changes-diff-light.png) |

| 更新前衝突雷達（預計衝突預警＋本機 vs HEAD Diff＋僅拉取安全項） | 內建 3-Way 衝突合併編輯器（衝突區塊標亮＋逐塊合併） |
| :---: | :---: |
| ![更新前衝突雷達](docs/screenshots/zh-Hant/conflict-radar.png) | ![內建 3-Way 衝突合併編輯器](docs/screenshots/zh-Hant/conflict-editor.png) |

| 逐行程式碼追溯（Blame / Annotate＋時間熱力圖＋回溯 `rN-1`） | 提交歷史日誌與一鍵匯出增量變更包 |
| :---: | :---: |
| ![逐行程式碼追溯與熱力圖](docs/screenshots/zh-Hant/blame-heatmap.png) | ![提交歷史日誌與增量變更包匯出](docs/screenshots/zh-Hant/log-history.png) |

**遠端倉庫瀏覽器（中文路徑自動解碼＋自訂書籤別名）**

![遠端倉庫瀏覽器](docs/screenshots/zh-Hant/repo-browser.png)

## 常用快捷鍵

| 快捷鍵 | 功能 | 快捷鍵 | 功能 |
| :---: | :--- | :---: | :--- |
| `⌘ U` | SVN 更新目前工作副本 | `⌘ ↩` | 提交已勾選的改動 |
| `⌘ R` | 重新整理目前狀態 | `⇧ ⌘ L` | 完整模式 / 精簡模式即時切換 |
| `⌘ N` | 檢出遠端倉庫（Checkout） | `⌘ O` | 開啟本機工作副本 |
| `⌘ B` | 開啟遠端倉庫瀏覽器 | `⌘ 0` | 顯示 / 回到主視窗 |
| `⌘ ,` | 開啟偏好設定 | `⌘ ?` | 開啟內建幫助文件（含 FAQ） |

## 系統需求

- **macOS 14.0（Sonoma）及以上**（macOS 26/27 自動啟用原生 Liquid Glass 視覺效果）
- **Subversion CLI**：`brew install subversion`
- **從原始碼編譯**：Xcode 或 macOS Command Line Tools（`xcode-select --install`）

## 下載與安裝

### 方式一：直接下載預編譯版本（推薦，Apple Silicon）

1. 前往 [GitHub Releases](https://github.com/KarlexYan/TrunkSVN/releases/latest) 下載最新 `TrunkSVN-v*-macOS-arm64.zip`。
2. 解壓縮並將 `TrunkSVN.app` 拖入「應用程式（`/Applications`）」。
3. 由於免費開源版本未使用付費 Apple Developer 憑證公證，首次開啟前請於終端機執行一次以下指令清除系統下載隔離屬性：

```bash
xattr -cr /Applications/TrunkSVN.app
```

> **省心提示**：首次啟動後，建議至 **設定（`⌘,`）→ 帳號與憑證** 點擊一次 **「一鍵設定本機簽章…」**，讓 macOS 登入鑰匙圈長期穩定信任 TrunkSVN，後續升級新版不再反覆彈出鑰匙圈密碼視窗。

### 方式二：從原始碼編譯（支援 Apple Silicon 與 Intel Mac）

```bash
git clone https://github.com/KarlexYan/TrunkSVN.git
cd TrunkSVN

# 1. 執行核心層冒煙測試（自動建立暫存本機 svnadmin 倉庫驗證 16 組場景）
swift run SVNKitSmoke

# 2. 編譯並封裝為 dist/TrunkSVN.app（含應用程式圖示、Finder 延伸功能與本機簽章）
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 3. 安裝至「應用程式」
cp -R dist/TrunkSVN.app /Applications/
```

## 專案架構

```text
TrunkSVN/
├── Sources/
│   ├── SVNKit/              # 獨立 SwiftPM 核心引擎：svn CLI 封裝、XML 解析、Keychain、詞級 Diff、壓縮樹、防呆安檢、增量匯出、三語 L10n
│   ├── TrunkSVN/            # 原生 SwiftUI + AppKit macOS 介面（完整/精簡雙模式、Liquid Glass、衝突雷達、衝突編輯器、Blame 熱力圖、幫助中心）
│   ├── TrunkSVNFinderSync/  # 沙盒化 Finder Sync 延伸功能（Retina 向量角標、自適應深淺色右鍵選單）
│   └── SVNKitSmoke/         # 基於暫存本機 svnadmin 倉庫的 16 組端對端冒煙測試
└── scripts/                 # build_app.sh（圖示產生、封裝與簽章）& release.sh（一鍵發版）
```

## 後續規劃

- [ ] 本機變更暫存架（類 Git Stash）與 `.patch` / `.diff` 修補檔匯出與套用
- [ ] 外部第三方 Diff / 合併工具直連（Beyond Compare、Kaleidoscope、FileMerge）
- [ ] Homebrew Cask 一鍵安裝

## 參與貢獻與安全隱私

- 歡迎提交 Issue 與 Pull Request！開發規範與提交流程請參閱 [CONTRIBUTING.md](CONTRIBUTING.md)。
- 本機優先架構與安全漏洞回報機制請參閱 [SECURITY.md](SECURITY.md)。

## 授權條款

[GNU GPL v3.0](LICENSE)
