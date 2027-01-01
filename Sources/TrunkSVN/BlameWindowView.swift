import AppKit
import SVNKit
import SwiftUI

/// 逐行代码追溯窗口（svn blame / Annotate + 时间热力图 + 点击查看提交详情 + 回溯 rN-1）
struct BlameWindowView: View {
    let target: BlameTarget
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    @State private var currentRevision: Int?
    @State private var revisionStack: [Int?] = []
    @State private var result: BlameResult?
    @State private var preparedLines: [PreparedBlameLine] = []
    @State private var displayedLines: [PreparedBlameLine] = []
    @State private var lineByNumber: [Int: BlameLine] = [:]
    @State private var revLineCounts: [Int: Int] = [:]
    @State private var maxCodePixelWidth: CGFloat = 560

    @State private var loading = false
    @State private var error: String?
    @State private var ignoreWhitespace = false
    @State private var showHeatmap = true
    @State private var filterText = ""
    @State private var selectedLineNumber: Int?

    @State private var logCache: [Int: LogEntry] = [:]
    @State private var loadingLogRev: Int?
    @State private var logError: String?

    init(target: BlameTarget) {
        self.target = target
        _currentRevision = State(initialValue: target.revision)
    }

    private var effectivePegRevision: Int? {
        target.pegRevision
    }

    private func rebuildDisplayedLines() {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            displayedLines = preparedLines
            return
        }
        let localLabel = L("本地", "Local")
        displayedLines = preparedLines.filter { item in
            let line = item.line
            if line.text.localizedCaseInsensitiveContains(q) { return true }
            if let a = line.author, a.localizedCaseInsensitiveContains(q) { return true }
            if let r = line.revision {
                if "r\(r)".localizedCaseInsensitiveContains(q) || String(r) == q { return true }
            } else if localLabel.localizedCaseInsensitiveContains(q) {
                return true
            }
            if String(line.lineNumber) == q { return true }
            return false
        }
    }

    private var selectedLine: BlameLine? {
        guard let n = selectedLineNumber else { return nil }
        return lineByNumber[n]
    }

    private var revisionBadgeText: String {
        if let rev = currentRevision { return "r\(rev)" }
        return target.target.contains("://") ? "HEAD" : L("工作副本", "WORKING")
    }

    private var numberColWidth: CGFloat {
        let digits = max(3, String(result?.lines.count ?? 1).count)
        return CGFloat(digits) * 7.8 + 14
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            contentArea
            Divider()
            inspectorBar
        }
        .navigationTitle(L("代码追溯 — \(target.title)", "Annotate / Blame — \(target.title)"))
        .navigationSubtitle(target.target.removingPercentEncoding ?? target.target)
        .frame(minWidth: 920, minHeight: 560)
        .task {
            await reload()
        }
        .onChange(of: ignoreWhitespace) { _, _ in
            Task { await reload() }
        }
        .onChange(of: filterText) { _, _ in
            rebuildDisplayedLines()
        }
        .onChange(of: selectedLineNumber) { _, _ in
            if let rev = selectedLine?.revision {
                Task { await loadCommitDetail(rev: rev) }
            } else {
                logError = nil
            }
        }
    }

    // MARK: - 顶部工具栏

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                if let prev = revisionStack.popLast() {
                    currentRevision = prev
                    Task { await reload() }
                }
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(revisionStack.isEmpty || loading)
            .help(L("返回上一个查看的版本", "Back to Previous Viewed Revision"))

            if !revisionStack.isEmpty || currentRevision != target.revision {
                Button(L("回到初始版本", "Reset")) {
                    revisionStack.removeAll()
                    currentRevision = target.revision
                    Task { await reload() }
                }
                .controlSize(.small)
                .disabled(loading)
            }

            HStack(spacing: 5) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                Text(target.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Text(revisionBadgeText)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(currentRevision != target.revision ? Color.orange.opacity(0.18) : Color.accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(currentRevision != target.revision ? Color.orange : Color.accentColor)

            if let r = result, !r.isBinary {
                Text(L("\(r.lines.count) 行", "\(r.lines.count) lines"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if !r.encoding.isEmpty {
                    Text(r.encoding)
                        .font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption)
                TextField(L("过滤作者 / 版本 / 代码…", "Filter author / rev / code…"), text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .frame(width: 175)
                if !filterText.isEmpty {
                    Button { filterText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator))

            Toggle(L("热力图", "Heatmap"), isOn: $showHeatmap)
                .toggleStyle(.checkbox)
                .font(.caption)
                .help(L("按修改时间冷暖着色（蓝=较早，橙=最近，绿=本地未提交）", "Colorize line age (blue=older, orange=recent, green=local edit)"))

            Toggle(L("忽略空白", "Ignore Space"), isOn: $ignoreWhitespace)
                .toggleStyle(.checkbox)
                .font(.caption)
                .help(L("传递 -x -w 忽略纯缩进/空格改动", "Pass -x -w to ignore whitespace-only edits"))

            Button {
                openWindow(value: LogTarget(target: target.target, title: target.title, wcPath: target.wcPath))
            } label: {
                Label(L("文件日志", "File Log"), systemImage: "clock.arrow.circlepath")
            }
            .controlSize(.small)

            Button { Task { await reload() } } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(loading)
            .keyboardShortcut("r", modifiers: .command)
            .help(L("刷新追溯结果 (⌘R)", "Refresh Blame (⌘R)"))

            if loading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.bar)
    }

    // MARK: - 主列表区

    @ViewBuilder
    private var contentArea: some View {
        if loading && result == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text(L("正在执行 svn blame 追溯逐行历史…", "Running svn blame…"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let err = error {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text(err)
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: 560)
                HStack(spacing: 8) {
                    if let prev = revisionStack.last {
                        Button(L("返回上一版本 (\(prev.map { "r\($0)" } ?? "最新"))", "Back to \(prev.map { "r\($0)" } ?? "Latest")")) {
                            currentRevision = revisionStack.popLast() ?? nil
                            Task { await reload() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button(L("重试", "Retry")) { Task { await reload() } }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let res = result, res.isBinary {
            VStack(spacing: 8) {
                Image(systemName: "doc.zipper").font(.system(size: 36)).foregroundStyle(.secondary)
                Text(L("二进制文件不支持逐行代码追溯", "Binary files do not support line-by-line blame"))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let res = result, res.lines.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.text").font(.system(size: 32)).foregroundStyle(.secondary)
                Text(L("文件为空", "File is empty")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let lines = displayedLines
            let selectedRev = selectedLine?.revision
            VStack(spacing: 0) {
                columnHeader
                Divider()
                if lines.isEmpty {
                    VStack(spacing: 6) {
                        Text(L("没有匹配「\(filterText)」的代码行", "No lines matching \"\(filterText)\""))
                            .foregroundStyle(.secondary)
                        Button(L("清除过滤", "Clear Filter")) { filterText = "" }
                            .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { idx, prepared in
                                let line = prepared.line
                                let sameBlockAsPrev = idx > 0
                                    && lines[idx - 1].line.revision == line.revision
                                    && lines[idx - 1].line.lineNumber == line.lineNumber - 1
                                let isSelected = line.lineNumber == selectedLineNumber
                                let isSameRevision = selectedRev != nil && line.revision == selectedRev
                                BlameCodeRow(
                                    prepared: prepared,
                                    isBlockStart: !sameBlockAsPrev,
                                    isSelected: isSelected,
                                    isSameRevision: isSameRevision,
                                    showHeatmap: showHeatmap,
                                    numberWidth: numberColWidth,
                                    minCodeWidth: maxCodePixelWidth,
                                    colorScheme: colorScheme,
                                    language: model.language
                                )
                                .equatable()
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedLineNumber = line.lineNumber
                                }
                                .contextMenu {
                                    rowContextMenu(for: line)
                                }
                            }
                        }
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: 5)
            Text(L("版本", "Rev"))
                .frame(width: 68, alignment: .trailing)
                .padding(.trailing, 8)
            Text(L("作者", "Author"))
                .frame(width: 96, alignment: .leading)
                .padding(.trailing, 6)
            Text(L("日期", "Date"))
                .frame(width: 78, alignment: .leading)
                .padding(.trailing, 6)
            Divider().frame(height: 14)
            Text(L("行号", "Line"))
                .frame(width: numberColWidth, alignment: .trailing)
                .padding(.trailing, 8)
            Divider().frame(height: 14)
            Text(L("代码内容", "Source Code"))
                .padding(.leading, 8)
            Spacer()
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private func rowContextMenu(for line: BlameLine) -> some View {
        Button(L("复制此行代码", "Copy Line")) { Shell.copy(line.text) }
        if let rev = line.revision {
            Button(L("复制版本号 (r\(rev))", "Copy Revision (r\(rev))")) { Shell.copy("r\(rev)") }
            Divider()
            if rev > 1 {
                Button(L("回溯到此行修改前 (r\(rev - 1))", "Annotate Previous Revision (r\(rev - 1))")) {
                    stepBack(to: rev - 1)
                }
            }
            Button(L("仅显示 r\(rev) 的代码行", "Filter Lines from r\(rev)")) {
                filterText = "r\(rev)"
            }
        }
        if let author = line.author, !author.isEmpty {
            Button(L("仅显示作者「\(author)」", "Filter by Author \"\(author)\"")) {
                filterText = author
            }
        }
        Divider()
        Button(L("查看此文件日志", "Show File Log")) {
            openWindow(value: LogTarget(target: target.target, title: target.title, wcPath: target.wcPath))
        }
    }

    // MARK: - 底部提交详情栏

    @ViewBuilder
    private var inspectorBar: some View {
        if let line = selectedLine {
            if let rev = line.revision {
                let entry = logCache[rev]
                let countInFile = revLineCounts[rev] ?? 1
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("r\(rev)")
                                .font(.system(.callout, design: .monospaced).weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            if let author = entry?.author ?? line.author, !author.isEmpty {
                                Label(author, systemImage: "person")
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                            }
                            if let d = entry?.date ?? line.date {
                                Text(Fmt.date(d))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Text(L("本文件共 \(countInFile) 行", "\(countInFile) line(s) in file"))
                                .font(.caption2)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                            if let paths = entry?.paths, !paths.isEmpty {
                                Text(L("本次提交涉及 \(paths.count) 项", "\(paths.count) path(s) in commit"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if loadingLogRev == rev && entry == nil {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(L("正在加载 r\(rev) 的提交说明…", "Loading commit message for r\(rev)…"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } else if let msg = entry?.message {
                            let clean = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                            ScrollView {
                                Text(clean.isEmpty ? L("（无提交说明）", "(No commit message)") : clean)
                                    .font(.callout)
                                    .foregroundStyle(clean.isEmpty ? .tertiary : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 58)
                        } else if let logError {
                            Text(logError).font(.caption).foregroundStyle(.orange)
                        }
                    }

                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 6) {
                            if rev > 1 {
                                Button {
                                    stepBack(to: rev - 1)
                                } label: {
                                    Label(L("回溯到 r\(rev - 1)", "Annotate r\(rev - 1)"), systemImage: "arrow.counterclockwise")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(loading)
                                .help(L("查看 r\(rev) 修改之前这一行原本是谁写的（类似 IDEA Annotate Previous Revision）",
                                        "Inspect blame just before r\(rev) (Annotate Previous Revision)"))
                            }

                            Button {
                                openWindow(value: LogTarget(target: target.target, title: target.title, wcPath: target.wcPath))
                            } label: {
                                Label(L("查看日志", "Show Log"), systemImage: "clock.arrow.circlepath")
                            }
                            .controlSize(.small)

                            Button {
                                Shell.copy("r\(rev)")
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .controlSize(.small)
                            .help(L("复制版本号 r\(rev)", "Copy Revision r\(rev)"))
                        }
                        Text(L("第 \(line.lineNumber) 行", "Line \(line.lineNumber)"))
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.bar)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "pencil.circle.fill").foregroundStyle(.green)
                    Text(L("第 \(line.lineNumber) 行 — 本地未提交改动", "Line \(line.lineNumber) — Uncommitted Local Edit"))
                        .font(.callout.weight(.medium))
                    Text(L("该行是在工作副本中新增或修改的内容，尚未提交到仓库。", "Added or modified locally in the working copy and not yet committed."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(.bar)
            }
        } else {
            HStack(spacing: 12) {
                if showHeatmap {
                    HStack(spacing: 4) {
                        Text(L("较早", "Older")).font(.caption2).foregroundStyle(.secondary)
                        LinearGradient(
                            colors: [
                                Color(red: 0.26, green: 0.52, blue: 0.88),
                                Color(red: 0.14, green: 0.72, blue: 0.66),
                                Color(red: 0.95, green: 0.50, blue: 0.16),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 72, height: 7)
                        .clipShape(Capsule())
                        Text(L("最近", "Recent")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 12)
                    HStack(spacing: 4) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text(L("本地未提交", "Local Edit")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 12)
                }
                Text(L("点击任意代码行可高亮同版本代码、查看提交说明，并支持一键回溯上一版本（rN-1）",
                       "Click any line to highlight sibling lines, inspect commit message, and step back to rN-1"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.bar)
        }
    }

    // MARK: - 数据与热力图计算

    private func stepBack(to rev: Int) {
        revisionStack.append(currentRevision)
        currentRevision = rev
        selectedLineNumber = nil
        Task { await reload() }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        let c = model.client
        let revParam: Revision? = currentRevision.map { .number($0) }
        do {
            let res = try await c.blame(
                target.target,
                revision: revParam,
                pegRevision: effectivePegRevision,
                ignoreWhitespace: ignoreWhitespace,
                authURL: target.authURL
            )
            result = res
            error = nil
            recomputeMetrics(res)
            if let sel = selectedLineNumber, sel > res.lines.count {
                selectedLineNumber = nil
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func recomputeMetrics(_ res: BlameResult) {
        var counts: [Int: Int] = [:]
        var byNum: [Int: BlameLine] = [:]
        byNum.reserveCapacity(res.lines.count)
        var minT = Double.greatestFiniteMagnitude
        var maxT = -Double.greatestFiniteMagnitude
        var maxCols = 64
        for line in res.lines {
            byNum[line.lineNumber] = line
            if let r = line.revision {
                counts[r, default: 0] += 1
            }
            if let d = line.date {
                let t = d.timeIntervalSince1970
                if t < minT { minT = t }
                if t > maxT { maxT = t }
            }
            let len = line.text.count
            if len > maxCols { maxCols = len }
        }
        let range: (min: TimeInterval, max: TimeInterval)? = minT <= maxT ? (minT, maxT) : nil
        var prepared: [PreparedBlameLine] = []
        prepared.reserveCapacity(res.lines.count)
        for line in res.lines {
            let intensity = Self.computeHeatIntensity(for: line, range: range)
            let color = Self.computeHeatmapColor(isLocal: line.revision == nil, intensity: intensity)
            let dateStr = line.date.map { BlameDateFmt.short.string(from: $0) } ?? ""
            prepared.append(PreparedBlameLine(
                line: line,
                dateString: dateStr,
                heatColor: color,
                heatIntensity: intensity
            ))
        }
        revLineCounts = counts
        lineByNumber = byNum
        preparedLines = prepared
        maxCodePixelWidth = min(max(560, CGFloat(maxCols) * 7.4 + 32), 6400)
        rebuildDisplayedLines()
    }

    private static func computeHeatIntensity(for line: BlameLine, range: (min: TimeInterval, max: TimeInterval)?) -> Double {
        if line.revision == nil { return 1.0 }
        guard let d = line.date, let range else { return 0.5 }
        let span = range.max - range.min
        if span <= 1 { return 0.5 }
        return min(max((d.timeIntervalSince1970 - range.min) / span, 0), 1)
    }

    private static func computeHeatmapColor(isLocal: Bool, intensity t: Double) -> Color {
        if isLocal { return .green }
        if t < 0.5 {
            let p = t * 2.0
            let r = 0.26 + (0.14 - 0.26) * p
            let g = 0.52 + (0.72 - 0.52) * p
            let b = 0.88 + (0.66 - 0.88) * p
            return Color(red: r, green: g, blue: b)
        } else {
            let p = (t - 0.5) * 2.0
            let r = 0.14 + (0.95 - 0.14) * p
            let g = 0.72 + (0.50 - 0.72) * p
            let b = 0.66 + (0.16 - 0.66) * p
            return Color(red: r, green: g, blue: b)
        }
    }

    private func loadCommitDetail(rev: Int) async {
        if logCache[rev] != nil {
            logError = nil
            return
        }
        loadingLogRev = rev
        logError = nil
        defer { if loadingLogRev == rev { loadingLogRev = nil } }
        let c = model.client
        do {
            let logs = try await c.log(
                target.target,
                limit: 1,
                startRevision: rev,
                endRevision: rev,
                verbose: true,
                pegRevision: effectivePegRevision,
                authURL: target.authURL
            )
            if let first = logs.first {
                logCache[rev] = first
            }
        } catch {
            logError = error.localizedDescription
        }
    }
}

private enum BlameDateFmt {
    static let short: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

private struct PreparedBlameLine: Identifiable, Equatable {
    let line: BlameLine
    let dateString: String
    let heatColor: Color
    let heatIntensity: Double
    var id: Int { line.id }
}

private struct BlameCodeRow: View, Equatable {
    let prepared: PreparedBlameLine
    let isBlockStart: Bool
    let isSelected: Bool
    let isSameRevision: Bool
    let showHeatmap: Bool
    let numberWidth: CGFloat
    let minCodeWidth: CGFloat
    let colorScheme: ColorScheme
    /// 刻意参与 Equatable 比较以穿透 `.equatable()`：body 内通过 L() 渲染「本地 / 未提交」文案，勿作为“未使用属性”误删
    let language: AppLanguage

    private var line: BlameLine { prepared.line }
    private var heatColor: Color { prepared.heatColor }
    private var heatIntensity: Double { prepared.heatIntensity }

    private var gutterTint: Color {
        if isSelected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.20)
        }
        if isSameRevision {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.11)
        }
        if showHeatmap {
            let base = colorScheme == .dark ? 0.10 : 0.06
            let extra = colorScheme == .dark ? 0.12 : 0.11
            return heatColor.opacity(base + extra * heatIntensity)
        }
        return Color(nsColor: .controlBackgroundColor).opacity(0.45)
    }

    private var codeBg: Color {
        if isSelected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16)
        }
        if isSameRevision {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.12 : 0.08)
        }
        if line.revision == nil {
            return Color.green.opacity(colorScheme == .dark ? 0.10 : 0.07)
        }
        return .clear
    }

    var body: some View {
        HStack(spacing: 0) {
            // 左侧热力色条
            Rectangle()
                .fill(showHeatmap ? heatColor.opacity(isSelected ? 1.0 : 0.85) : (line.revision == nil ? Color.green.opacity(0.85) : Color.clear))
                .frame(width: 4)

            // 版本 + 作者 + 日期槽位（连续相同版本只在块首清晰显示，保持类似 IDEA Annotate 的干净层次）
            HStack(spacing: 0) {
                Text(line.revision.map { "r\($0)" } ?? L("本地", "Local"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(line.revision == nil ? Color.green : (isSelected || isSameRevision ? Color.accentColor : .secondary))
                    .frame(width: 68, alignment: .trailing)
                    .padding(.trailing, 8)
                    .opacity(isBlockStart || isSelected ? 1.0 : 0.0)

                Text(line.author ?? (line.revision == nil ? L("未提交", "Uncommitted") : ""))
                    .font(.system(size: 11))
                    .foregroundStyle(line.revision == nil ? Color.green : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 96, alignment: .leading)
                    .padding(.trailing, 6)
                    .opacity(isBlockStart || isSelected ? 0.92 : 0.0)

                Text(prepared.dateString)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)
                    .padding(.trailing, 6)
                    .opacity(isBlockStart || isSelected ? 0.85 : 0.0)
            }
            .padding(.leading, 1)
            .frame(maxHeight: .infinity)
            .background(gutterTint)
            .overlay(alignment: .top) {
                if isBlockStart && line.lineNumber > 1 {
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.35)).frame(height: 0.5)
                }
            }

            // 行号槽位
            Text("\(line.lineNumber)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isSelected ? .primary : .tertiary)
                .frame(width: numberWidth, alignment: .trailing)
                .padding(.trailing, 8)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.45)).frame(width: 0.5)
                }
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.45)).frame(width: 0.5)
                }

            // 代码正文
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, 10)
                .padding(.trailing, 16)
                .frame(minWidth: minCodeWidth, maxWidth: .infinity, alignment: .leading)
                .frame(maxHeight: .infinity)
                .background(codeBg)
        }
        .frame(height: 20)
    }
}
