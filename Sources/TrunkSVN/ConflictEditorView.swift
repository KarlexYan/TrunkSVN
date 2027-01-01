import AppKit
import SVNKit
import SwiftUI

/// 原生 AppKit 等宽代码编辑器：关闭智能引号/拼写纠正、高亮 SVN 冲突标记块、支持跳转到指定冲突行与撤销
struct CodeConflictTextView: NSViewRepresentable {
    @Binding var text: String
    /// 递增时滚动定位到 jumpRange 处
    var jumpToken: Int
    var jumpRange: NSRange?
    var wrapLines: Bool = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !wrapLines
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor

        let tv = NSTextView()
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.isRichText = false
        tv.importsGraphics = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.textColor = .textColor
        tv.backgroundColor = .textBackgroundColor
        tv.insertionPointColor = .textColor
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.delegate = context.coordinator

        configureWrap(tv, scroll: scroll, wrap: wrapLines)
        tv.string = text
        applyConflictHighlighting(to: tv)

        scroll.documentView = tv
        context.coordinator.textView = tv
        context.coordinator.lastJumpToken = jumpToken
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = context.coordinator.textView else { return }
        context.coordinator.parent = self
        configureWrap(tv, scroll: scroll, wrap: wrapLines)

        if !context.coordinator.isEditing && tv.string != text {
            let selected = tv.selectedRange()
            tv.string = text
            applyConflictHighlighting(to: tv)
            let clamped = min(selected.location, (text as NSString).length)
            tv.setSelectedRange(NSRange(location: clamped, length: 0))
        }

        if context.coordinator.lastJumpToken != jumpToken {
            context.coordinator.lastJumpToken = jumpToken
            if let r = jumpRange, r.location <= (tv.string as NSString).length {
                let safeLen = min(r.length, (tv.string as NSString).length - r.location)
                let safeRange = NSRange(location: r.location, length: safeLen)
                tv.scrollRangeToVisible(safeRange)
                tv.setSelectedRange(NSRange(location: safeRange.location, length: 0))
                tv.showFindIndicator(for: safeRange)
                tv.window?.makeFirstResponder(tv)
            }
        }
    }

    private func configureWrap(_ tv: NSTextView, scroll: NSScrollView, wrap: Bool) {
        scroll.hasHorizontalScroller = !wrap
        tv.isHorizontallyResizable = !wrap
        tv.isVerticallyResizable = true
        tv.autoresizingMask = wrap ? [.width] : []
        if let tc = tv.textContainer {
            if wrap {
                tc.widthTracksTextView = true
                tc.containerSize = NSSize(width: max(200, scroll.contentSize.width - 16), height: .greatestFiniteMagnitude)
            } else {
                tc.widthTracksTextView = false
                tc.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            }
        }
        if !wrap {
            tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            tv.minSize = NSSize(width: max(200, scroll.contentSize.width), height: max(200, scroll.contentSize.height))
        }
    }

    /// 高亮 SVN 冲突标记块（<<<<<<< 蓝色「我的」、======= 琥珀分隔、>>>>>>> 绿色「他人」）
    func applyConflictHighlighting(to tv: NSTextView) {
        guard let storage = tv.textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)
        storage.beginEditing()
        storage.setAttributes([
            .font: font,
            .foregroundColor: NSColor.textColor,
        ], range: full)

        let ns = storage.string as NSString
        var pos = 0
        enum Section { case normal, mine, base, theirs }
        var section: Section = .normal

        let mineMarkerBg = NSColor.systemBlue.withAlphaComponent(0.24)
        let mineBodyBg = NSColor.systemBlue.withAlphaComponent(0.10)
        let baseMarkerBg = NSColor.systemOrange.withAlphaComponent(0.22)
        let baseBodyBg = NSColor.systemOrange.withAlphaComponent(0.08)
        let theirsMarkerBg = NSColor.systemGreen.withAlphaComponent(0.24)
        let theirsBodyBg = NSColor.systemGreen.withAlphaComponent(0.10)

        while pos < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: pos, length: 0))
            let line = ns.substring(with: lineRange)
            if line.hasPrefix("<<<<<<<") {
                section = .mine
                storage.addAttributes([.backgroundColor: mineMarkerBg, .font: boldFont, .foregroundColor: NSColor.systemBlue], range: lineRange)
            } else if line.hasPrefix("|||||||") && section == .mine {
                section = .base
                storage.addAttributes([.backgroundColor: baseMarkerBg, .font: boldFont, .foregroundColor: NSColor.systemOrange], range: lineRange)
            } else if line.hasPrefix("=======") && (section == .mine || section == .base) {
                section = .theirs
                storage.addAttributes([.backgroundColor: baseMarkerBg, .font: boldFont, .foregroundColor: NSColor.systemOrange], range: lineRange)
            } else if line.hasPrefix(">>>>>>>") && section != .normal {
                section = .normal
                storage.addAttributes([.backgroundColor: theirsMarkerBg, .font: boldFont, .foregroundColor: NSColor.systemGreen], range: lineRange)
            } else {
                switch section {
                case .mine: storage.addAttribute(.backgroundColor, value: mineBodyBg, range: lineRange)
                case .base: storage.addAttribute(.backgroundColor, value: baseBodyBg, range: lineRange)
                case .theirs: storage.addAttribute(.backgroundColor, value: theirsBodyBg, range: lineRange)
                case .normal: break
                }
            }
            pos = lineRange.location + lineRange.length
        }
        storage.endEditing()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeConflictTextView
        weak var textView: NSTextView?
        var isEditing = false
        var lastJumpToken = 0
        private var highlightWorkItem: DispatchWorkItem?

        init(_ parent: CodeConflictTextView) {
            self.parent = parent
        }

        deinit { highlightWorkItem?.cancel() }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            isEditing = true
            let current = tv.string
            parent.text = current
            isEditing = false

            highlightWorkItem?.cancel()
            // 小文件实时高亮；大文件（> 20 KB）做 110ms 防抖避免每次击键全篇重刷卡顿
            if current.utf8.count <= 20_480 {
                parent.applyConflictHighlighting(to: tv)
            } else {
                let item = DispatchWorkItem { [weak self] in
                    guard let self, let tv = self.textView else { return }
                    self.parent.applyConflictHighlighting(to: tv)
                }
                highlightWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.11, execute: item)
            }
        }
    }
}

/// 逐块可视化合并视图：把每个冲突块左右展示「我的 vs 他人」，支持一键采用某一方或保留双方
struct ConflictHunkListView: View {
    let hunks: [ConflictHunk]
    let onResolveHunk: (Int, ConflictResolution) -> Void
    let onJumpToHunk: (ConflictHunk) -> Void

    var body: some View {
        if hunks.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.green)
                Text(L("文件中没有未解决的冲突标记", "No remaining conflict markers in file"))
                    .font(.headline)
                Text(L("你可以切换到「内置编辑器」复核代码，或直接点击右下角「保存并标记为已解决」。",
                       "Review the result in the Built-in Editor or click \"Save & Mark Resolved\" below."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(hunks) { hunk in
                        hunkCard(hunk)
                    }
                }
                .padding(12)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func hunkCard(_ hunk: ConflictHunk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L("冲突 #\(hunk.index + 1) · 第 \(hunk.startLine) 行", "Conflict #\(hunk.index + 1) · Line \(hunk.startLine)"))
                    .font(.callout.weight(.semibold))
                Spacer()
                Button(L("采用我的", "Accept Mine")) { onResolveHunk(hunk.index, .mine) }
                    .controlSize(.small)
                    .tint(.blue)
                Button(L("采用他人", "Accept Theirs")) { onResolveHunk(hunk.index, .theirs) }
                    .controlSize(.small)
                    .tint(.green)
                Menu(L("保留双方", "Keep Both")) {
                    Button(L("先我的、后他人", "Mine then Theirs")) { onResolveHunk(hunk.index, .bothMineFirst) }
                    Button(L("先他人、后我的", "Theirs then Mine")) { onResolveHunk(hunk.index, .bothTheirsFirst) }
                    if hunk.baseText != nil {
                        Divider()
                        Button(L("还原为此块基础版本", "Revert Hunk to Base")) { onResolveHunk(hunk.index, .base) }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                Button {
                    onJumpToHunk(hunk)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .controlSize(.small)
                .help(L("在内置编辑器中定位并手动编辑", "Jump to hunk in Built-in Editor"))
            }

            HStack(alignment: .top, spacing: 8) {
                hunkSideBox(
                    title: L("我的版本 (\(hunk.mineLabel))", "Mine (\(hunk.mineLabel))"),
                    text: hunk.mineText,
                    accent: .blue
                )
                hunkSideBox(
                    title: L("他人版本 (\(hunk.theirsLabel))", "Theirs (\(hunk.theirsLabel))"),
                    text: hunk.theirsText,
                    accent: .green
                )
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
    }

    private func hunkSideBox(title: String, text: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(accent)
            ScrollView(.horizontal) {
                Text(text.isEmpty ? L("（空 / 已删除）", "(empty / deleted)") : text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(text.isEmpty ? .tertiary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
            .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(accent.opacity(0.25)))
        }
        .frame(maxWidth: .infinity)
    }
}

/// 外部编辑器菜单按钮：支持一键用偏好编辑器打开，或从已安装的 IDEA / VS Code / Cursor / Xcode 等切换
struct ExternalEditorMenuButton: View {
    let filePath: String
    @Environment(AppModel.self) private var model
    @State private var editors: [(name: String, path: String)] = []

    private var preferredName: String {
        if model.preferredEditorPath.isEmpty {
            return L("系统默认应用", "Default App")
        }
        return URL(fileURLWithPath: model.preferredEditorPath).deletingPathExtension().lastPathComponent
    }

    var body: some View {
        HStack(spacing: 1) {
            Button {
                Shell.open(filePath, withApplication: model.preferredEditorPath)
            } label: {
                Label(L("外部编辑 (\(preferredName))", "External (\(preferredName))"), systemImage: "arrow.up.forward.app")
            }
            .controlSize(.small)

            Menu {
                Button {
                    model.preferredEditorPath = ""
                    Shell.open(filePath, withApplication: nil)
                } label: {
                    HStack {
                        Text(L("系统默认应用", "System Default App"))
                        if model.preferredEditorPath.isEmpty { Image(systemName: "checkmark") }
                    }
                }
                if !editors.isEmpty {
                    Divider()
                    ForEach(editors, id: \.path) { ed in
                        Button {
                            model.preferredEditorPath = ed.path
                            Shell.open(filePath, withApplication: ed.path)
                        } label: {
                            HStack {
                                Text(ed.name)
                                if model.preferredEditorPath == ed.path { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                Divider()
                Button(L("选择其他应用…", "Choose Other App…")) {
                    if let picked = Shell.chooseApplication(title: L("选择外部代码编辑器", "Choose External Code Editor")) {
                        model.preferredEditorPath = picked
                        Shell.open(filePath, withApplication: picked)
                    }
                }
                Button(L("在 Finder 中显示", "Reveal in Finder")) {
                    Shell.revealInFinder(filePath)
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22)
            .help(L("选择外部编辑器", "Choose External Editor"))
        }
        .onAppear { editors = Shell.installedEditors() }
    }
}
