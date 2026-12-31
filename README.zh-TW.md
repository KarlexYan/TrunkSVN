# TrunkSVN

<p align="center">
  <a href="README.md">简体中文</a> | <b>繁體中文</b> | <a href="README.en.md">English</a>
</p>

一款免費、輕量、原生的 macOS Subversion（SVN）圖形化用戶端，採用 SwiftUI 開發，原生支援 macOS 26/27 Liquid Glass 設計語言，內建 Finder 右鍵選單與檔案狀態角標延伸功能。

## 核心特色

- **原生輕量與 Liquid Glass**：純 SwiftUI 打造（約 7 MB `.app`），啟動迅速、低記憶體佔用；支援 macOS 26/27 液態玻璃介面與「淺色 / 深色 / 跟隨系統」即時外觀切換。
- **Finder 右鍵選單與狀態角標**：內建沙盒化 `Finder Sync Extension`，於 Finder 直接顯示 7 種 Retina 向量狀態角標（正常、已修改、已新增、已刪除、衝突、已鎖定、未版本控管，並自動向上層父目錄彙總），同時提供頂層「SVN 更新 / SVN 提交…」與完整 `TrunkSVN ▸` 右鍵子選單及工具列入口。
- **完整工作副本操作**：多工作副本管理（支援拖放檔案夾新增）、勾選式提交、歷史提交訊息重用、即時逐行進度視窗、視覺化衝突解決。
- **補足 IDE 外掛短板**：
  - **一鍵匯出增量變更包**：在日誌中多選提交或指定版本區間（`r起 → r止`），按原目錄結構匯出新增/修改檔案，自動產生 `CHANGELOG.txt`（含提交紀錄與需清理的刪除清單）並可同步封裝為 `.zip` 壓縮檔。
  - **遠端倉庫瀏覽器（Repo Browser）**：無需檢出即可瀏覽遠端目錄、麵包屑導覽、指定版本檢視、預覽檔案、建立檔案夾、複製建立分支/標籤、重新命名/移動、刪除、匯出與書籤收藏。
  - **跨分支 / 跨版本差異對比**：基於 `svn diff --summarize` 列出任意兩個分支、標籤或版本間的全部差異檔案，支援左右並排比對並一鍵匯出為增量變更包。
  - **多倉庫聚合監控與選單列助手**：於頂部選單列即時掌握所有工作副本的本機改動、衝突與遠端更新數，支援背景定時靜默檢查並推播 macOS 系統通知。
  - **完整 SVN 維運工具**：Cleanup（釋放鎖、清理未版本化/忽略檔案、壓縮 `.svn/pristine` 快取）、Relocate（伺服器更換 IP/網域重定位）、鎖定管理（取得鎖 / 強制搶鎖 / 強制解鎖）、Branch/Tag、Switch、Merge（支援查詢可合併版本與 Dry-Run 預演）、`svn:ignore` / `svn:externals` 屬性編輯。
- **三語即時切換**：內建 **简体中文 / 繁體中文 / English**，支援跟隨系統或於設定中即時切換，無需重新啟動。
- **macOS 鑰匙圈憑證管理**：帳號密碼依主機安全儲存於 macOS 鑰匙圈，支援設定頁檢視、修改與刪除，並支援信任自簽 HTTPS 憑證。

## 系統需求

- macOS 14.0 以上（macOS 26/27 自動啟用 Liquid Glass 視覺效果）
- Subversion 命令列工具：`brew install subversion`
- 從原始碼編譯：Xcode 或 macOS Command Line Tools（`xcode-select --install`）

## 編譯與安裝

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

- [x] Finder Sync 延伸功能（Finder 圖示狀態角標與右鍵 SVN 選單）
- [x] 淺色 / 深色 / 跟隨系統外觀主題切換
- [x] macOS 26/27 Liquid Glass 視覺適配
- [ ] 外部 Diff / 合併工具整合（VS Code、Beyond Compare、Kaleidoscope、FileMerge）
- [ ] `.patch` / `.diff` 修補檔匯出與套用

## 授權條款

[GNU GPL v3.0](LICENSE)
