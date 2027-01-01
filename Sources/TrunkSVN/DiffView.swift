import AppKit
import SVNKit
import SwiftUI

/// 要对比什么
enum DiffRequest: Hashable, Sendable {
    /// 工作副本文件 vs BASE
    case working(StatusEntry)
    /// 某次提交中的某个路径：rootURL + path，版本 rev
    case revision(rootURL: String, path: ChangedPath, revision: Int)
    /// 两个本地文件（冲突时 mine vs theirs）
    case files(left: String, leftTitle: String, right: String, rightTitle: String)
    /// 两个远程 URL/版本直接对比（跨分支/跨版本）
    case remotePair(oldURL: String, oldRev: Revision, newURL: String, newRev: Revision, action: String, kind: NodeKind)
    /// 冲突雷达更新前预览：本地改动（或 BASE）vs 远程最新 HEAD
    case incomingPreview(entry: StatusEntry, remoteURL: String, compareWithLocal: Bool)
}

/// 预渲染的 Diff 行：在后台线程完成 Tab 展开与词级 AttributedString 构建，主线程滚动/切换 0 分配
struct RenderedDiffRow: Identifiable, Hashable, Sendable {
    var id: Int
    var kind: DiffRow.Kind
    var leftNumber: Int?
    var rightNumber: Int?
    var leftHasContent: Bool
    var rightHasContent: Bool
    var leftPlain: String
    var rightPlain: String
    var leftAttr: AttributedString?
    var rightAttr: AttributedString?
}

enum DiffDisplayItem: Identifiable, Hashable, Sendable {
    case row(RenderedDiffRow)
    case fold(start: Int, count: Int)
    var id: Int {
        switch self {
        case .row(let r): return r.id
        case .fold(let s, _): return -1 - s
        }
    }
}

struct DiffContent: Sendable {
    var leftTitle: String
    var rightTitle: String
    var rowCount: Int = 0
    var allItems: [DiffDisplayItem] = []
    var changeOnlyItems: [DiffDisplayItem] = []
    var changeStarts: [Int] = []
    var addedCount: Int = 0
    var removedCount: Int = 0
    var numberWidth: CGFloat = 32
    /// 单栏最长行的估算像素宽（用于不折行模式下的同步水平滚动）
    var maxLinePixelWidth: CGFloat = 0
    var isBinary = false
    var note: String?
    var encoding: String = ""
}

/// 线程安全轻量 LRU 缓存：同一工作副本内切换文件对比时零延迟瞬时命中，避免重复 fork `svn cat`
final class DiffCache: @unchecked Sendable {
    static let shared = DiffCache()

    struct Key: Hashable, Sendable {
        var request: DiffRequest
        var language: AppLanguage
        var ignoreWhitespace: Bool
        var token: Int
        var mtime: TimeInterval?
        var size: UInt64?
    }

    private let lock = NSLock()
    private var storage: [Key: DiffContent] = [:]
    private var order: [Key] = []
    private var inFlight: Set<Key> = []
    private let capacity = 64

    /// 后台低优先级预热若干本地文件的 Diff 缓存，用户逐个点选文件时 0ms 秒开
    nonisolated func prewarm(entries: [StatusEntry], client: SVNClient, language: AppLanguage, ignoreWhitespace: Bool, token: Int, limit: Int = 5) {
        let targets = entries
            .filter { !$0.isDirectory && ($0.item == .modified || $0.item == .conflicted || $0.item == .deleted || $0.item == .added || $0.item == .replaced) }
            .prefix(limit)
        let list = Array(targets)
        guard !list.isEmpty else { return }
        Task.detached(priority: .utility) {
            for e in list {
                if Task.isCancelled { return }
                let req = DiffRequest.working(e)
                let key = DiffCache.shared.makeKey(request: req, language: language, ignoreWhitespace: ignoreWhitespace, token: token)
                if !DiffCache.shared.beginPrewarmIfNeeded(key) { continue }
                defer { DiffCache.shared.endPrewarm(key) }
                if let built = try? await DiffLoader.load(req, client: client, ignoreWhitespace: ignoreWhitespace) {
                    DiffCache.shared.set(built, for: key)
                }
            }
        }
    }

    private func beginPrewarmIfNeeded(_ key: Key) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if storage[key] != nil || inFlight.contains(key) { return false }
        inFlight.insert(key)
        return true
    }

    private func endPrewarm(_ key: Key) {
        lock.lock()
        inFlight.remove(key)
        lock.unlock()
    }

    func makeKey(request: DiffRequest, language: AppLanguage, ignoreWhitespace: Bool, token: Int) -> Key {
        switch request {
        case .working(let e):
            let attrs = try? FileManager.default.attributesOfItem(atPath: e.path)
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
            let size = (attrs?[.size] as? NSNumber)?.uint64Value
            return Key(request: request, language: language, ignoreWhitespace: ignoreWhitespace, token: token, mtime: mtime, size: size)
        case .incomingPreview(let e, _, _):
            let attrs = try? FileManager.default.attributesOfItem(atPath: e.path)
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
            let size = (attrs?[.size] as? NSNumber)?.uint64Value
            return Key(request: request, language: language, ignoreWhitespace: ignoreWhitespace, token: token, mtime: mtime, size: size)
        case .files(let l, _, let r, _):
            let la = try? FileManager.default.attributesOfItem(atPath: l)
            let ra = try? FileManager.default.attributesOfItem(atPath: r)
            let mtime = max(
                (la?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0,
                (ra?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
            )
            let size = ((la?[.size] as? NSNumber)?.uint64Value ?? 0) ^ (((ra?[.size] as? NSNumber)?.uint64Value ?? 0) << 1)
            return Key(request: request, language: language, ignoreWhitespace: ignoreWhitespace, token: token, mtime: mtime, size: size)
        case .revision, .remotePair:
            return Key(request: request, language: language, ignoreWhitespace: ignoreWhitespace, token: 0, mtime: nil, size: nil)
        }
    }

    func get(_ key: Key) -> DiffContent? {
        lock.lock(); defer { lock.unlock() }
        guard let v = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return v
    }

    func set(_ value: DiffContent, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        storage[key] = value
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }
}

enum DiffLoader {
    /// 全部文件 IO、解码与行/词级 diff 计算都在后台线程完成，不阻塞主线程交互
    nonisolated static func load(_ req: DiffRequest, client c: SVNClient, ignoreWhitespace: Bool = false) async throws -> DiffContent {
        switch req {
        case .working(let e):
            let name = URL(fileURLWithPath: e.path).lastPathComponent
            if e.isDirectory {
                let propsNote = e.props == .modified ? L10n.t("，属性已修改", ", properties modified") : ""
                return DiffContent(leftTitle: name, rightTitle: name,
                                   note: L10n.t("文件夹（\(e.effective.label)）\(propsNote)", "Folder (\(e.effective.label))\(propsNote)"))
            }
            let hasBase: Bool = {
                switch e.item {
                case .modified, .deleted, .missing, .conflicted, .replaced: return true
                case .normal, .none: return e.props == .modified
                default: return false
                }
            }()
            let shouldReadLocal = FileManager.default.fileExists(atPath: e.path) && e.item != .deleted
            try Task.checkCancellation()
            async let leftTask: Data = hasBase ? ((try? await c.cat(e.path, revision: .base)) ?? Data()) : Data()
            let right: Data = shouldReadLocal ? ((try? Data(contentsOf: URL(fileURLWithPath: e.path))) ?? Data()) : Data()
            let left = await leftTask
            try Task.checkCancellation()
            return build(left, right,
                         leftTitle: L10n.t("\(name)（BASE r\(e.revision.map(String.init) ?? "-")）", "\(name) (BASE r\(e.revision.map(String.init) ?? "-"))"),
                         rightTitle: L10n.t("\(name)（工作副本）", "\(name) (Working Copy)"),
                         ignoreWhitespace: ignoreWhitespace)

        case .incomingPreview(let e, let remoteURL, let compareWithLocal):
            let name = URL(fileURLWithPath: e.path).lastPathComponent
            if e.isDirectory {
                let rLabel = e.reposItem?.label ?? L10n.t("属性/子项更新", "Updated")
                return DiffContent(
                    leftTitle: name,
                    rightTitle: "\(name) (HEAD)",
                    note: L10n.t("文件夹远程更新（\(rLabel)）", "Remote folder update (\(rLabel))")
                )
            }
            let leftTitle: String
            let needBaseCat: Bool
            let readLocal: Bool
            if compareWithLocal {
                readLocal = FileManager.default.fileExists(atPath: e.path) && e.item != .deleted
                needBaseCat = false
                leftTitle = L10n.t("\(name)（我的本地改动）", "\(name) (My Local Edit)")
            } else if e.reposItem == .added {
                readLocal = false
                needBaseCat = false
                leftTitle = L10n.t("（本地尚无此文件）", "(Not Yet in Working Copy)")
            } else {
                readLocal = false
                needBaseCat = true
                leftTitle = L10n.t("\(name)（本地 BASE r\(e.revision.map(String.init) ?? "-")）", "\(name) (Local BASE r\(e.revision.map(String.init) ?? "-"))")
            }

            let needRemoteCat = e.reposItem != .deleted
            let rightTitle = needRemoteCat
                ? L10n.t("\(name)（远程 HEAD）", "\(name) (Remote HEAD)")
                : L10n.t("（远程已删除）", "(Deleted on Remote)")

            try Task.checkCancellation()
            // 并发拉取本地 BASE 与远程 HEAD，大幅缩短更新前预览等待时间
            async let leftTask: Data = needBaseCat
                ? ((try? await c.cat(e.path, revision: .base)) ?? Data())
                : (readLocal ? ((try? Data(contentsOf: URL(fileURLWithPath: e.path))) ?? Data()) : Data())
            async let rightTask: Data = needRemoteCat
                ? try await c.cat(remoteURL, revision: .head, pegRevision: nil, authURL: remoteURL)
                : Data()
            let left = await leftTask
            let right = try await rightTask
            return build(left, right, leftTitle: leftTitle, rightTitle: rightTitle, ignoreWhitespace: ignoreWhitespace)

        case .revision(let root, let p, let rev):
            let url = root.appendingURLPath(p.path)
            let name = url.lastURLComponent
            if p.kind == .dir {
                let cp = p.copyFromPath.map { L10n.t("，复制自 \($0)@\(p.copyFromRevision ?? 0)", ", copied from \($0)@\(p.copyFromRevision ?? 0)") } ?? ""
                return DiffContent(leftTitle: name, rightTitle: name,
                                   note: L10n.t("文件夹 \(actionLabel(p.action))\(cp)", "Folder \(actionLabel(p.action))\(cp)"))
            }
            var left = Data(), right = Data()
            var leftTitle = "\(name) r\(rev - 1)"
            switch p.action {
            case "A", "R":
                if let from = p.copyFromPath, let fromRev = p.copyFromRevision {
                    leftTitle = L10n.t("\(from.lastURLComponent) r\(fromRev)（复制源）", "\(from.lastURLComponent) r\(fromRev) (Copy Source)")
                    async let lTask = try? await c.cat(root.appendingURLPath(from), pegRevision: fromRev, authURL: root)
                    async let rTask = c.cat(url, pegRevision: rev, authURL: root)
                    left = await lTask ?? Data()
                    right = try await rTask
                } else {
                    leftTitle = L10n.t("（新文件）", "(New File)")
                    right = try await c.cat(url, pegRevision: rev, authURL: root)
                }
            case "D":
                left = try await c.cat(url, pegRevision: rev - 1, authURL: root)
            default:
                // 并发拉取 r(rev-1) 与 r(rev)，日志差异加载速度翻倍
                async let lTask = c.cat(url, revision: .number(rev - 1), pegRevision: rev, authURL: root)
                async let rTask = c.cat(url, pegRevision: rev, authURL: root)
                left = try await lTask
                right = try await rTask
            }
            return build(left, right, leftTitle: leftTitle,
                         rightTitle: p.action == "D" ? L10n.t("（已删除）", "(Deleted)") : "\(name) r\(rev)",
                         ignoreWhitespace: ignoreWhitespace)

        case .files(let l, let lt, let r, let rt):
            let left = (try? Data(contentsOf: URL(fileURLWithPath: l))) ?? Data()
            let right = (try? Data(contentsOf: URL(fileURLWithPath: r))) ?? Data()
            return build(left, right, leftTitle: lt, rightTitle: rt, ignoreWhitespace: ignoreWhitespace)

        case .remotePair(let oldURL, let oldRev, let newURL, let newRev, let action, let kind):
            let name = newURL.lastURLComponent
            if kind == .dir {
                return DiffContent(leftTitle: "\(name)@\(oldRev.arg)", rightTitle: "\(name)@\(newRev.arg)",
                                   note: L10n.t("文件夹（\(actionLabel(action))）", "Folder (\(actionLabel(action)))"))
            }
            // 并发拉取左右两个远程分支/版本文件内容
            async let lTask: Data = action != "A"
                ? ((try? await c.cat(oldURL, revision: oldRev, pegRevision: nil, authURL: oldURL)) ?? Data())
                : Data()
            async let rTask: Data = action != "D"
                ? ((try? await c.cat(newURL, revision: newRev, pegRevision: nil, authURL: newURL)) ?? Data())
                : Data()
            let (left, right) = await (lTask, rTask)
            return build(left, right,
                         leftTitle: action == "A" ? L10n.t("（不存在）", "(Not Present)") : "\(oldURL.lastURLComponent)@\(oldRev.arg)",
                         rightTitle: action == "D" ? L10n.t("（已删除）", "(Deleted)") : "\(newURL.lastURLComponent)@\(newRev.arg)",
                         ignoreWhitespace: ignoreWhitespace)
        }
    }

    nonisolated static func build(_ l: Data, _ r: Data, leftTitle: String, rightTitle: String, ignoreWhitespace: Bool = false) -> DiffContent {
        let a = TextDecoding.decode(l), b = TextDecoding.decode(r)
        if a.isBinary || b.isBinary {
            return DiffContent(leftTitle: leftTitle, rightTitle: rightTitle, isBinary: true,
                               note: L10n.t("二进制文件：\(Fmt.size(Int64(l.count))) → \(Fmt.size(Int64(r.count)))",
                                            "Binary file: \(Fmt.size(Int64(l.count))) → \(Fmt.size(Int64(r.count)))"))
        }
        let rows = LineDiff.rows(old: a.text, new: b.text, ignoreWhitespace: ignoreWhitespace)
        let stats = LineDiff.stats(rows)
        var starts: [Int] = []
        var maxCols = 0
        var rendered: [RenderedDiffRow] = []
        rendered.reserveCapacity(rows.count)
        for (i, r) in rows.enumerated() {
            if r.kind != .same && (i == 0 || rows[i - 1].kind == .same) { starts.append(i) }
            if let lt = r.left { maxCols = max(maxCols, visualColumnCount(lt)) }
            if let rt = r.right { maxCols = max(maxCols, visualColumnCount(rt)) }
            rendered.append(preRender(r))
        }
        let allItems = rendered.map { DiffDisplayItem.row($0) }
        let changeOnly = buildChangeOnlyItems(from: rendered)
        let maxN = max(rows.last?.leftNumber ?? 0, rows.last?.rightNumber ?? 0, rows.count)
        let numWidth = CGFloat(String(maxN).count) * 7.5 + 12
        let maxPixelW = CGFloat(maxCols) * 7.35 + 24

        return DiffContent(
            leftTitle: leftTitle,
            rightTitle: rightTitle,
            rowCount: rows.count,
            allItems: allItems,
            changeOnlyItems: changeOnly,
            changeStarts: starts,
            addedCount: stats.added,
            removedCount: stats.removed,
            numberWidth: numWidth,
            maxLinePixelWidth: maxPixelW,
            note: rows.isEmpty ? L10n.t("（空文件）", "(Empty file)") : nil,
            encoding: b.encoding == "UTF-8" ? a.encoding : b.encoding
        )
    }

    nonisolated private static func preRender(_ r: DiffRow) -> RenderedDiffRow {
        let lp = r.left.map { $0.isEmpty ? " " : $0.replacingOccurrences(of: "\t", with: "    ") } ?? " "
        let rp = r.right.map { $0.isEmpty ? " " : $0.replacingOccurrences(of: "\t", with: "    ") } ?? " "
        let la = buildAttributed(spans: r.leftSpans, isLeft: true)
        let ra = buildAttributed(spans: r.rightSpans, isLeft: false)
        return RenderedDiffRow(
            id: r.id,
            kind: r.kind,
            leftNumber: r.leftNumber,
            rightNumber: r.rightNumber,
            leftHasContent: r.left != nil,
            rightHasContent: r.right != nil,
            leftPlain: lp,
            rightPlain: rp,
            leftAttr: la,
            rightAttr: ra
        )
    }

    nonisolated private static func buildAttributed(spans: [InlineDiffSpan]?, isLeft: Bool) -> AttributedString? {
        guard let spans, !spans.isEmpty else { return nil }
        var attr = AttributedString()
        let hlColor: Color = isLeft ? Color.red.opacity(0.34) : Color.green.opacity(0.34)
        for span in spans {
            var part = AttributedString(span.text)
            if span.isHighlighted {
                part.backgroundColor = hlColor
            }
            attr.append(part)
        }
        return attr
    }

    nonisolated private static func visualColumnCount(_ s: String) -> Int {
        var cols = 0
        for ch in s {
            if ch == "\t" { cols += 4 }
            else if ch.isASCII { cols += 1 }
            else { cols += 2 }
        }
        return cols
    }

    nonisolated private static func buildChangeOnlyItems(from rows: [RenderedDiffRow]) -> [DiffDisplayItem] {
        guard !rows.isEmpty else { return [] }
        let ctx = 3
        var keep = [Bool](repeating: false, count: rows.count)
        for (i, r) in rows.enumerated() where r.kind != .same {
            for k in max(0, i - ctx)...min(rows.count - 1, i + ctx) { keep[k] = true }
        }
        var res: [DiffDisplayItem] = []
        var i = 0
        while i < rows.count {
            if keep[i] { res.append(.row(rows[i])); i += 1; continue }
            let s = i
            while i < rows.count && !keep[i] { i += 1 }
            res.append(.fold(start: s, count: i - s))
        }
        return res
    }

    nonisolated static func actionLabel(_ a: String) -> String {
        switch a {
        case "A": return L10n.t("新增", "Added")
        case "D": return L10n.t("删除", "Deleted")
        case "R": return L10n.t("替换", "Replaced")
        default: return L10n.t("修改", "Modified")
        }
    }
}

/// 左右对比视图：词级高亮、忽略空白、自动换行/联动水平滚动、折叠相同行、上一处/下一处
struct DiffView: View {
    let request: DiffRequest?
    @Environment(AppModel.self) private var model
    @State private var content: DiffContent?
    @State private var error: String?
    @State private var loading = false
    @AppStorage("diffOnlyChanges") private var onlyChanges = false
    @AppStorage("diffIgnoreWhitespace") private var ignoreWhitespace = false
    @AppStorage("diffWrapLines") private var wrapLines = false
    @State private var cursor = -1

    var body: some View {
        VStack(spacing: 0) {
            if let content {
                header(content)
                Divider()
                if let note = content.note, content.rowCount == 0 || content.isBinary {
                    placeholder(note, icon: content.isBinary ? "doc.zipper" : "doc")
                } else {
                    DiffRowsView(
                        items: onlyChanges ? content.changeOnlyItems : content.allItems,
                        numberWidth: content.numberWidth,
                        maxLinePixelWidth: content.maxLinePixelWidth,
                        wrapLines: wrapLines,
                        cursor: cursor
                    )
                }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                placeholder(error, icon: "exclamationmark.triangle")
            } else {
                placeholder(L("选择一个文件查看差异", "Select a file to view diff"), icon: "doc.text.magnifyingglass")
            }
        }
        .overlay(alignment: .topTrailing) {
            if loading && content != nil {
                ProgressView()
                    .controlSize(.small)
                    .padding(8)
            }
        }
        .task(id: TaskKey(request: request, token: model.refreshToken, language: model.language, ignoreWhitespace: ignoreWhitespace)) {
            await load()
        }
    }

    private struct TaskKey: Hashable {
        var request: DiffRequest?
        var token: Int
        var language: AppLanguage
        var ignoreWhitespace: Bool
    }

    private func header(_ c: DiffContent) -> some View {
        HStack(spacing: 8) {
            Text(c.leftTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(c.rightTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if c.rowCount > 0 {
                Text("+\(c.addedCount)").foregroundStyle(.green).monospacedDigit()
                Text("-\(c.removedCount)").foregroundStyle(.red).monospacedDigit()
                if !c.encoding.isEmpty && c.encoding != "UTF-8" {
                    Text(c.encoding).font(.caption2).padding(.horizontal, 4).background(.quaternary, in: Capsule())
                }
                Toggle(L("仅差异", "Changes"), isOn: $onlyChanges)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help(L("仅显示差异行及前后 3 行上下文", "Show changed hunks only"))
                Toggle(L("忽略空白", "Ignore WS"), isOn: $ignoreWhitespace)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help(L("忽略缩进与连续空格差异", "Ignore indentation and whitespace differences"))
                Toggle(L("换行", "Wrap"), isOn: $wrapLines)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .help(L("开启自动折行；关闭则单行对齐并联动横向滚动", "Toggle line wrapping vs. synchronized horizontal scroll"))
                ControlGroup {
                    Button { jump(-1) } label: { Image(systemName: "chevron.up") }.help(L("上一处差异", "Previous Change"))
                    Button { jump(1) } label: { Image(systemName: "chevron.down") }.help(L("下一处差异", "Next Change"))
                }
                .frame(width: 58)
                .disabled(c.changeStarts.isEmpty)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func jump(_ d: Int) {
        let starts = content?.changeStarts ?? []
        guard !starts.isEmpty else { return }
        if d > 0 { cursor = starts.first { $0 > cursor } ?? starts[0] }
        else { cursor = starts.last { $0 < cursor } ?? starts[starts.count - 1] }
    }

    private func placeholder(_ text: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.tertiary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() async {
        cursor = -1
        guard let request else {
            content = nil
            error = nil
            loading = false
            return
        }
        let client = model.client
        let lang = model.language
        let token = model.refreshToken
        let ignoreWS = ignoreWhitespace
        let cacheKey = DiffCache.shared.makeKey(request: request, language: lang, ignoreWhitespace: ignoreWS, token: token)
        if let cached = DiffCache.shared.get(cacheKey) {
            content = cached
            error = nil
            loading = false
            return
        }
        loading = true
        defer { loading = false }
        do {
            let c = try await Task.detached(priority: .userInitiated) {
                try await DiffLoader.load(request, client: client, ignoreWhitespace: ignoreWS)
            }.value
            if Task.isCancelled { return }
            DiffCache.shared.set(c, for: cacheKey)
            content = c
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            content = nil
            self.error = error.localizedDescription
        }
    }
}

struct DiffRowsView: View {
    let items: [DiffDisplayItem]
    let numberWidth: CGFloat
    let maxLinePixelWidth: CGFloat
    let wrapLines: Bool
    let cursor: Int

    @State private var hOffset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let halfPaneWidth = max(120, (geo.size.width - 1) / 2)
            let visibleCodeWidth = max(80, halfPaneWidth - numberWidth - 10)
            let maxScrollX = wrapLines ? 0 : max(0, maxLinePixelWidth - visibleCodeWidth)
            let clampedX = min(max(0, hOffset), maxScrollX)

            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView([.vertical]) {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { item in
                                switch item {
                                case .row(let r):
                                    DiffRowCell(
                                        row: r,
                                        isCursor: r.id == cursor,
                                        numberWidth: numberWidth,
                                        wrapLines: wrapLines,
                                        xOffset: clampedX,
                                        visibleCodeWidth: visibleCodeWidth
                                    )
                                    .equatable()
                                    .id(r.id)
                                case .fold(_, let n):
                                    Text(L("⋯ \(n) 行相同 ⋯", "⋯ \(n) unchanged lines ⋯"))
                                        .font(.caption).foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity).padding(.vertical, 3)
                                        .background(Color.secondary.opacity(0.08))
                                }
                            }
                        }
                        .textSelection(.enabled)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .overlay {
                        if !wrapLines && maxScrollX > 0 {
                            HorizontalScrollWheelMonitor { dx in
                                let raw = min(max(0, hOffset - dx), maxScrollX)
                                let snapped = (raw * 2).rounded() / 2
                                if snapped != hOffset { hOffset = snapped }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .onChange(of: cursor) { _, c in
                        if c >= 0 { withAnimation { proxy.scrollTo(c, anchor: .center) } }
                    }
                }

                if !wrapLines && maxScrollX > 0 {
                    Divider()
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.left.and.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Slider(
                            value: Binding(
                                get: { min(max(0, hOffset), maxScrollX) },
                                set: { hOffset = $0 }
                            ),
                            in: 0...maxScrollX
                        )
                        .controlSize(.mini)
                        if clampedX > 0 {
                            Button(L("回左端", "Reset")) { hOffset = 0 }
                                .buttonStyle(.plain)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .controlBackgroundColor))
                }
            }
            .onChange(of: maxLinePixelWidth) { _, _ in hOffset = 0 }
            .onChange(of: wrapLines) { _, wrapped in if wrapped { hOffset = 0 } }
        }
    }
}

private struct DiffRowCell: View, Equatable {
    let row: RenderedDiffRow
    let isCursor: Bool
    let numberWidth: CGFloat
    let wrapLines: Bool
    let xOffset: CGFloat
    let visibleCodeWidth: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            side(
                number: row.leftNumber,
                hasContent: row.leftHasContent,
                plain: row.leftPlain,
                attr: row.leftAttr,
                rowColor: leftColor(row.kind),
                marker: isCursor
            )
            Divider()
            side(
                number: row.rightNumber,
                hasContent: row.rightHasContent,
                plain: row.rightPlain,
                attr: row.rightAttr,
                rowColor: rightColor(row.kind),
                marker: false
            )
        }
    }

    private func side(
        number: Int?,
        hasContent: Bool,
        plain: String,
        attr: AttributedString?,
        rowColor: Color,
        marker: Bool
    ) -> some View {
        let bg = !hasContent ? Color.secondary.opacity(0.06) : rowColor
        return HStack(alignment: .top, spacing: 0) {
            // 行号栏永久固定在左侧，横向滚动代码时行号不会移出视野
            Text(number.map(String.init) ?? "")
                .foregroundStyle(.tertiary)
                .frame(width: numberWidth, alignment: .trailing)
                .padding(.trailing, 6)
                .overlay(alignment: .leading) {
                    if marker { Rectangle().fill(Color.accentColor).frame(width: 3) }
                }

            if wrapLines {
                renderedText(plain: plain, attr: attr)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ZStack(alignment: .leading) {
                    renderedText(plain: plain, attr: attr)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: -xOffset)
                }
                .frame(width: visibleCodeWidth, alignment: .leading)
                .clipped()
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1)
        .background(bg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func renderedText(plain: String, attr: AttributedString?) -> Text {
        if let attr { return Text(attr) }
        return Text(plain)
    }

    private func leftColor(_ k: DiffRow.Kind) -> Color {
        switch k {
        case .removed: return .red.opacity(0.18)
        case .changed: return .red.opacity(0.10)
        default: return .clear
        }
    }

    private func rightColor(_ k: DiffRow.Kind) -> Color {
        switch k {
        case .added: return .green.opacity(0.18)
        case .changed: return .green.opacity(0.10)
        default: return .clear
        }
    }
}

/// 仅当鼠标位于 Diff 视图区域内且触发水平滚轮/触控板双指左右滑时，驱动左右两栏同步横向滚动
private struct HorizontalScrollWheelMonitor: NSViewRepresentable {
    var onHorizontalDelta: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onHorizontalDelta: onHorizontalDelta) }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.attach(to: v)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onHorizontalDelta = onHorizontalDelta
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        var onHorizontalDelta: (CGFloat) -> Void
        private weak var view: NSView?
        private var monitor: Any?

        init(onHorizontalDelta: @escaping (CGFloat) -> Void) {
            self.onHorizontalDelta = onHorizontalDelta
        }

        func attach(to view: NSView) {
            self.view = view
            detach()
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let v = self.view, let win = v.window, event.window === win else { return event }
                let loc = v.convert(event.locationInWindow, from: nil)
                guard v.bounds.contains(loc) else { return event }
                let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 14
                let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 14
                if abs(dx) > abs(dy) && abs(dx) > 0.1 {
                    // NSEvent 本地监听器天然在主线程回调，同步更新实现 120Hz 丝滑跟手无积压
                    self.onHorizontalDelta(dx)
                    return nil
                }
                return event
            }
        }

        func detach() {
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
        }

        deinit { detach() }
    }
}
