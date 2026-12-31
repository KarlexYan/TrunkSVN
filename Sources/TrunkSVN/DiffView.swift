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
}

enum DiffDisplayItem: Identifiable, Sendable {
    case row(DiffRow)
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
    var rows: [DiffRow] = []
    var allItems: [DiffDisplayItem] = []
    var changeOnlyItems: [DiffDisplayItem] = []
    var changeStarts: [Int] = []
    var addedCount: Int = 0
    var removedCount: Int = 0
    var numberWidth: CGFloat = 32
    var isBinary = false
    var note: String?
    var encoding: String = ""
}

/// 线程安全轻量 LRU 缓存：同一工作副本内切换文件对比时零延迟瞬时命中，避免重复 fork `svn cat`
private final class DiffCache: @unchecked Sendable {
    static let shared = DiffCache()

    struct Key: Hashable {
        var request: DiffRequest
        var language: AppLanguage
        var token: Int
        var mtime: TimeInterval?
        var size: UInt64?
    }

    private let lock = NSLock()
    private var storage: [Key: DiffContent] = [:]
    private var order: [Key] = []
    private let capacity = 48

    func makeKey(request: DiffRequest, language: AppLanguage, token: Int) -> Key {
        switch request {
        case .working(let e):
            let attrs = try? FileManager.default.attributesOfItem(atPath: e.path)
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
            let size = (attrs?[.size] as? NSNumber)?.uint64Value
            return Key(request: request, language: language, token: token, mtime: mtime, size: size)
        case .files(let l, _, let r, _):
            let la = try? FileManager.default.attributesOfItem(atPath: l)
            let ra = try? FileManager.default.attributesOfItem(atPath: r)
            let mtime = max(
                (la?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0,
                (ra?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
            )
            let size = ((la?[.size] as? NSNumber)?.uint64Value ?? 0) ^ (((ra?[.size] as? NSNumber)?.uint64Value ?? 0) << 1)
            return Key(request: request, language: language, token: token, mtime: mtime, size: size)
        case .revision, .remotePair:
            // 历史提交与显式版本对比内容不可变，不受 refreshToken 影响
            return Key(request: request, language: language, token: 0, mtime: nil, size: nil)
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
    /// 全部文件 IO、解码与行级 diff 计算都在后台线程完成，不阻塞主线程交互
    nonisolated static func load(_ req: DiffRequest, client c: SVNClient) async throws -> DiffContent {
        switch req {
        case .working(let e):
            let name = URL(fileURLWithPath: e.path).lastPathComponent
            if e.isDirectory {
                let propsNote = e.props == .modified ? L10n.t("，属性已修改", ", properties modified") : ""
                return DiffContent(leftTitle: name, rightTitle: name,
                                   note: L10n.t("文件夹（\(e.effective.label)）\(propsNote)", "Folder (\(e.effective.label))\(propsNote)"))
            }
            var left = Data(), right = Data()
            let hasBase: Bool = {
                switch e.item {
                case .modified, .deleted, .missing, .conflicted, .replaced: return true
                case .normal, .none: return e.props == .modified
                default: return false
                }
            }()
            if hasBase {
                try Task.checkCancellation()
                left = (try? await c.cat(e.path, revision: .base)) ?? Data()
            }
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: e.path) && e.item != .deleted {
                right = (try? Data(contentsOf: URL(fileURLWithPath: e.path))) ?? Data()
            }
            return build(left, right,
                         leftTitle: L10n.t("\(name)（BASE r\(e.revision.map(String.init) ?? "-")）", "\(name) (BASE r\(e.revision.map(String.init) ?? "-"))"),
                         rightTitle: L10n.t("\(name)（工作副本）", "\(name) (Working Copy)"))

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
                    left = (try? await c.cat(root.appendingURLPath(from), pegRevision: fromRev, authURL: root)) ?? Data()
                    leftTitle = L10n.t("\(from.lastURLComponent) r\(fromRev)（复制源）", "\(from.lastURLComponent) r\(fromRev) (Copy Source)")
                } else {
                    leftTitle = L10n.t("（新文件）", "(New File)")
                }
                right = try await c.cat(url, pegRevision: rev, authURL: root)
            case "D":
                left = try await c.cat(url, pegRevision: rev - 1, authURL: root)
            default:
                left = try await c.cat(url, revision: .number(rev - 1), pegRevision: rev, authURL: root)
                right = try await c.cat(url, pegRevision: rev, authURL: root)
            }
            return build(left, right, leftTitle: leftTitle,
                         rightTitle: p.action == "D" ? L10n.t("（已删除）", "(Deleted)") : "\(name) r\(rev)")

        case .files(let l, let lt, let r, let rt):
            let left = (try? Data(contentsOf: URL(fileURLWithPath: l))) ?? Data()
            let right = (try? Data(contentsOf: URL(fileURLWithPath: r))) ?? Data()
            return build(left, right, leftTitle: lt, rightTitle: rt)

        case .remotePair(let oldURL, let oldRev, let newURL, let newRev, let action, let kind):
            let name = newURL.lastURLComponent
            if kind == .dir {
                return DiffContent(leftTitle: "\(name)@\(oldRev.arg)", rightTitle: "\(name)@\(newRev.arg)",
                                   note: L10n.t("文件夹（\(actionLabel(action))）", "Folder (\(actionLabel(action)))"))
            }
            var left = Data(), right = Data()
            if action != "A" {
                left = (try? await c.cat(oldURL, revision: oldRev, pegRevision: nil, authURL: oldURL)) ?? Data()
            }
            if action != "D" {
                right = (try? await c.cat(newURL, revision: newRev, pegRevision: nil, authURL: newURL)) ?? Data()
            }
            return build(left, right,
                         leftTitle: action == "A" ? L10n.t("（不存在）", "(Not Present)") : "\(oldURL.lastURLComponent)@\(oldRev.arg)",
                         rightTitle: action == "D" ? L10n.t("（已删除）", "(Deleted)") : "\(newURL.lastURLComponent)@\(newRev.arg)")
        }
    }

    nonisolated static func build(_ l: Data, _ r: Data, leftTitle: String, rightTitle: String) -> DiffContent {
        let a = TextDecoding.decode(l), b = TextDecoding.decode(r)
        if a.isBinary || b.isBinary {
            return DiffContent(leftTitle: leftTitle, rightTitle: rightTitle, isBinary: true,
                               note: L10n.t("二进制文件：\(Fmt.size(Int64(l.count))) → \(Fmt.size(Int64(r.count)))",
                                            "Binary file: \(Fmt.size(Int64(l.count))) → \(Fmt.size(Int64(r.count)))"))
        }
        let rows = LineDiff.rows(old: a.text, new: b.text)
        let stats = LineDiff.stats(rows)
        var starts: [Int] = []
        for (i, r) in rows.enumerated() where r.kind != .same {
            if i == 0 || rows[i - 1].kind == .same { starts.append(i) }
        }
        let allItems = rows.map { DiffDisplayItem.row($0) }
        let changeOnly = buildChangeOnlyItems(from: rows)
        let maxN = max(rows.last?.leftNumber ?? 0, rows.last?.rightNumber ?? 0, rows.count)
        let numWidth = CGFloat(String(maxN).count) * 7.5 + 12

        return DiffContent(
            leftTitle: leftTitle,
            rightTitle: rightTitle,
            rows: rows,
            allItems: allItems,
            changeOnlyItems: changeOnly,
            changeStarts: starts,
            addedCount: stats.added,
            removedCount: stats.removed,
            numberWidth: numWidth,
            note: rows.isEmpty ? L10n.t("（空文件）", "(Empty file)") : nil,
            encoding: b.encoding == "UTF-8" ? a.encoding : b.encoding
        )
    }

    nonisolated private static func buildChangeOnlyItems(from rows: [DiffRow]) -> [DiffDisplayItem] {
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

/// 左右对比视图：两栏同步滚动、差异着色、折叠相同行、上一处/下一处
struct DiffView: View {
    let request: DiffRequest?
    @Environment(AppModel.self) private var model
    @State private var content: DiffContent?
    @State private var error: String?
    @State private var loading = false
    @AppStorage("diffOnlyChanges") private var onlyChanges = false
    @State private var cursor = -1

    var body: some View {
        VStack(spacing: 0) {
            if let content {
                header(content)
                Divider()
                if let note = content.note, content.rows.isEmpty || content.isBinary {
                    placeholder(note, icon: content.isBinary ? "doc.zipper" : "doc")
                } else {
                    DiffRowsView(
                        items: onlyChanges ? content.changeOnlyItems : content.allItems,
                        numberWidth: content.numberWidth,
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
        .task(id: TaskKey(request: request, token: model.refreshToken, language: model.language)) { await load() }
    }

    private struct TaskKey: Hashable { var request: DiffRequest?; var token: Int; var language: AppLanguage }

    private func header(_ c: DiffContent) -> some View {
        HStack(spacing: 8) {
            Text(c.leftTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(c.rightTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if !c.rows.isEmpty {
                Text("+\(c.addedCount)").foregroundStyle(.green).monospacedDigit()
                Text("-\(c.removedCount)").foregroundStyle(.red).monospacedDigit()
                if !c.encoding.isEmpty && c.encoding != "UTF-8" {
                    Text(c.encoding).font(.caption).padding(.horizontal, 4).background(.quaternary, in: Capsule())
                }
                Toggle(L("仅差异", "Changes Only"), isOn: $onlyChanges).toggleStyle(.checkbox)
                ControlGroup {
                    Button { jump(-1) } label: { Image(systemName: "chevron.up") }.help(L("上一处差异", "Previous Change"))
                    Button { jump(1) } label: { Image(systemName: "chevron.down") }.help(L("下一处差异", "Next Change"))
                }
                .frame(width: 64)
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
        let cacheKey = DiffCache.shared.makeKey(request: request, language: lang, token: token)
        if let cached = DiffCache.shared.get(cacheKey) {
            content = cached
            error = nil
            loading = false
            return
        }
        loading = true
        defer { loading = false }
        do {
            // 真正脱离 @MainActor 在后台执行 svn cat、读盘与行级 diff 计算
            let c = try await Task.detached(priority: .userInitiated) {
                try await DiffLoader.load(request, client: client)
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
    let cursor: Int

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        switch item {
                        case .row(let r): rowView(r).id(r.id)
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
            .onChange(of: cursor) { _, c in
                if c >= 0 { withAnimation { proxy.scrollTo(c, anchor: .center) } }
            }
        }
    }

    private func rowView(_ r: DiffRow) -> some View {
        HStack(alignment: .top, spacing: 0) {
            side(number: r.leftNumber, text: r.left, color: leftColor(r.kind), marker: r.cursorMarker(cursor))
            Divider()
            side(number: r.rightNumber, text: r.right, color: rightColor(r.kind), marker: false)
        }
    }

    private func side(number: Int?, text: String?, color: Color, marker: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(number.map(String.init) ?? "")
                .foregroundStyle(.tertiary)
                .frame(width: numberWidth, alignment: .trailing)
                .padding(.trailing, 6)
                .overlay(alignment: .leading) {
                    if marker { Rectangle().fill(Color.accentColor).frame(width: 3) }
                }
            Text(text.map { $0.isEmpty ? " " : $0.replacingOccurrences(of: "\t", with: "    ") } ?? " ")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 0.5)
        .background(text == nil ? Color.secondary.opacity(0.06) : color)
        .frame(maxWidth: .infinity)
    }

    private func leftColor(_ k: DiffRow.Kind) -> Color {
        switch k {
        case .removed: return .red.opacity(0.18)
        case .changed: return .orange.opacity(0.16)
        default: return .clear
        }
    }

    private func rightColor(_ k: DiffRow.Kind) -> Color {
        switch k {
        case .added: return .green.opacity(0.18)
        case .changed: return .orange.opacity(0.16)
        default: return .clear
        }
    }
}

private extension DiffRow {
    func cursorMarker(_ c: Int) -> Bool { id == c }
}
