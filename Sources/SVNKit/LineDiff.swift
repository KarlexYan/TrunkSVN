import Foundation

/// 文本解码：UTF-8 优先，其次 GB18030（Windows 中文文件常见），再退到 Latin-1
public enum TextDecoding {
    public struct Decoded: Sendable {
        public var text: String
        public var isBinary: Bool
        public var encoding: String
        public var hasBOM: Bool

        public init(text: String, isBinary: Bool, encoding: String, hasBOM: Bool = false) {
            self.text = text
            self.isBinary = isBinary
            self.encoding = encoding
            self.hasBOM = hasBOM
        }
    }

    public static func decode(_ data: Data) -> Decoded {
        if data.prefix(8000).contains(0) {
            return Decoded(text: "", isBinary: true, encoding: "binary", hasBOM: false)
        }
        var d = data
        let bom = d.starts(with: [0xEF, 0xBB, 0xBF])
        if bom { d = d.dropFirst(3) }
        if let s = String(data: d, encoding: .utf8) {
            return Decoded(text: s, isBinary: false, encoding: "UTF-8", hasBOM: bom)
        }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: d, encoding: gb) {
            return Decoded(text: s, isBinary: false, encoding: "GB18030", hasBOM: false)
        }
        return Decoded(text: String(decoding: d, as: UTF8.self), isBinary: false, encoding: "Latin-1", hasBOM: false)
    }

    /// 按原始编码写回文本（尽量保留 UTF-8 BOM / GB18030，避免保存时破坏编码）
    public static func encode(_ text: String, encoding: String, hasBOM: Bool = false) -> Data {
        if encoding == "GB18030" {
            let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            if let data = text.data(using: gb) { return data }
        }
        var out = Data()
        if hasBOM && encoding == "UTF-8" {
            out.append(contentsOf: [0xEF, 0xBB, 0xBF])
        }
        out.append(Data(text.utf8))
        return out
    }
}

/// 修改行内的词级高亮片段
public struct InlineDiffSpan: Hashable, Sendable {
    public var text: String
    public var isHighlighted: Bool

    public init(text: String, isHighlighted: Bool) {
        self.text = text
        self.isHighlighted = isHighlighted
    }
}

/// 左右对比用的行级 + 词级 diff
public struct DiffRow: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case same, added, removed, changed }
    public var id: Int
    public var kind: Kind
    public var leftNumber: Int?
    public var left: String?
    public var rightNumber: Int?
    public var right: String?
    /// 仅在 `.changed` 行存在：左侧被删除/改动的词级片段
    public var leftSpans: [InlineDiffSpan]?
    /// 仅在 `.changed` 行存在：右侧新增/改动的词级片段
    public var rightSpans: [InlineDiffSpan]?

    public init(
        id: Int,
        kind: Kind,
        leftNumber: Int?,
        left: String?,
        rightNumber: Int?,
        right: String?,
        leftSpans: [InlineDiffSpan]? = nil,
        rightSpans: [InlineDiffSpan]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.leftNumber = leftNumber
        self.left = left
        self.rightNumber = rightNumber
        self.right = right
        self.leftSpans = leftSpans
        self.rightSpans = rightSpans
    }
}

public enum LineDiff {
    public static func lines(_ s: String) -> [String] {
        if s.isEmpty { return [] }
        var arr = s.components(separatedBy: "\n")
        if arr.last == "" { arr.removeLast() }
        return arr.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    }

    /// 归一化单行空白：去除首尾空白并将内部连续空格/Tab 折叠为单空格
    public static func normalizeWhitespace(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var inSpace = false
        var started = false
        for ch in s {
            if ch == " " || ch == "\t" || ch == "\r" {
                if started { inSpace = true }
            } else {
                if inSpace {
                    out.append(" ")
                    inSpace = false
                }
                out.append(ch)
                started = true
            }
        }
        return out
    }

    public static func rows(old: String, new: String, ignoreWhitespace: Bool = false) -> [DiffRow] {
        let a = lines(old), b = lines(new)
        if a.isEmpty && b.isEmpty { return [] }
        // 单侧为空（新增 / 删除整文件）直接 O(N) 构建，跳过 Myers diff
        if a.isEmpty {
            return b.enumerated().map { idx, line in
                DiffRow(id: idx, kind: .added, leftNumber: nil, left: nil, rightNumber: idx + 1, right: line)
            }
        }
        if b.isEmpty {
            return a.enumerated().map { idx, line in
                DiffRow(id: idx, kind: .removed, leftNumber: idx + 1, left: line, rightNumber: nil, right: nil)
            }
        }

        let aCmp = ignoreWhitespace ? a.map(normalizeWhitespace) : a
        let bCmp = ignoreWhitespace ? b.map(normalizeWhitespace) : b

        // 先线性裁剪首尾完全相同的公共行，仅对真正发生变动的中间区间运行 Myers diff（大文件提速 10x~100x）
        var prefixLen = 0
        let minCount = min(aCmp.count, bCmp.count)
        while prefixLen < minCount && aCmp[prefixLen] == bCmp[prefixLen] {
            prefixLen += 1
        }
        var suffixLen = 0
        while suffixLen < (minCount - prefixLen)
            && aCmp[aCmp.count - 1 - suffixLen] == bCmp[bCmp.count - 1 - suffixLen] {
            suffixLen += 1
        }

        var rows: [DiffRow] = []
        rows.reserveCapacity(max(a.count, b.count))

        func add(_ k: DiffRow.Kind, _ li: Int?, _ ri: Int?) {
            var lSpans: [InlineDiffSpan]? = nil
            var rSpans: [InlineDiffSpan]? = nil
            if k == .changed, let li, let ri {
                let inline = inlineDiff(old: a[li], new: b[ri], ignoreWhitespace: ignoreWhitespace)
                lSpans = inline.left
                rSpans = inline.right
            }
            rows.append(DiffRow(
                id: rows.count,
                kind: k,
                leftNumber: li.map { $0 + 1 },
                left: li.map { a[$0] },
                rightNumber: ri.map { $0 + 1 },
                right: ri.map { b[$0] },
                leftSpans: lSpans,
                rightSpans: rSpans
            ))
        }

        for idx in 0..<prefixLen {
            add(.same, idx, idx)
        }

        let aMidEnd = a.count - suffixLen
        let bMidEnd = b.count - suffixLen
        if prefixLen < aMidEnd || prefixLen < bMidEnd {
            let aMid = Array(aCmp[prefixLen..<aMidEnd])
            let bMid = Array(bCmp[prefixLen..<bMidEnd])
            let diff = bMid.difference(from: aMid)
            var removed = Set<Int>(), inserted = Set<Int>()
            for change in diff {
                switch change {
                case .remove(let o, _, _): removed.insert(prefixLen + o)
                case .insert(let o, _, _): inserted.insert(prefixLen + o)
                }
            }
            var i = prefixLen, j = prefixLen
            while i < aMidEnd || j < bMidEnd {
                var rs: [Int] = [], ins: [Int] = []
                while i < aMidEnd, removed.contains(i) { rs.append(i); i += 1 }
                while j < bMidEnd, inserted.contains(j) { ins.append(j); j += 1 }
                if rs.isEmpty && ins.isEmpty {
                    if i < aMidEnd && j < bMidEnd { add(.same, i, j) }
                    else if i < aMidEnd { add(.removed, i, nil) }
                    else if j < bMidEnd { add(.added, nil, j) }
                    i += 1; j += 1
                    continue
                }
                let paired = min(rs.count, ins.count)
                for k in 0..<paired { add(.changed, rs[k], ins[k]) }
                for k in paired..<rs.count { add(.removed, rs[k], nil) }
                for k in paired..<ins.count { add(.added, nil, ins[k]) }
            }
        }

        for k in 0..<suffixLen {
            add(.same, aMidEnd + k, bMidEnd + k)
        }
        return rows
    }

    /// 词级行内 Diff：将标识符/数字/空白分别视作词元，精准定位单行中真正改动的词块
    public static func inlineDiff(old: String, new: String, ignoreWhitespace: Bool = false) -> (left: [InlineDiffSpan]?, right: [InlineDiffSpan]?) {
        let oldExpanded = old.replacingOccurrences(of: "\t", with: "    ")
        let newExpanded = new.replacingOccurrences(of: "\t", with: "    ")
        // 超长压缩行（如 minified JS）跳过行内 diff 避免开销
        guard oldExpanded.count <= 1200, newExpanded.count <= 1200 else { return (nil, nil) }

        let a = tokenize(oldExpanded)
        let b = tokenize(newExpanded)
        guard a.count <= 450, b.count <= 450 else { return (nil, nil) }

        let aCmp = ignoreWhitespace ? a.map { isWhitespaceToken($0) ? " " : $0 } : a
        let bCmp = ignoreWhitespace ? b.map { isWhitespaceToken($0) ? " " : $0 } : b
        let diff = bCmp.difference(from: aCmp)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let o, _, _):
                if !(ignoreWhitespace && isWhitespaceToken(a[o])) { removed.insert(o) }
            case .insert(let o, _, _):
                if !(ignoreWhitespace && isWhitespaceToken(b[o])) { inserted.insert(o) }
            }
        }

        if removed.isEmpty && inserted.isEmpty { return (nil, nil) }

        // 若两行几乎完全不同（非空白相同词元太少且改动占比超过 85%），退回柔和整行底色更清爽
        let nonWsA = a.indices.filter { !isWhitespaceToken(a[$0]) }
        let nonWsB = b.indices.filter { !isWhitespaceToken(b[$0]) }
        let unchangedNonWs = nonWsA.filter { !removed.contains($0) }.count
        let totalNonWs = max(nonWsA.count + nonWsB.count, 1)
        let changedNonWs = nonWsA.filter { removed.contains($0) }.count + nonWsB.filter { inserted.contains($0) }.count
        if unchangedNonWs < 2 && Double(changedNonWs) / Double(totalNonWs) > 0.85 {
            return (nil, nil)
        }

        return (mergeSpans(tokens: a, highlighted: removed), mergeSpans(tokens: b, highlighted: inserted))
    }

    private static func tokenize(_ s: String) -> [String] {
        var tokens: [String] = []
        var cur = ""
        enum Bucket { case none, word, space }
        var bucket: Bucket = .none

        func flush() {
            if !cur.isEmpty {
                tokens.append(cur)
                cur.removeAll(keepingCapacity: true)
            }
            bucket = .none
        }

        for ch in s {
            if ch == " " {
                if bucket != .space { flush(); bucket = .space }
                cur.append(ch)
            } else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_") {
                if bucket != .word { flush(); bucket = .word }
                cur.append(ch)
            } else {
                flush()
                tokens.append(String(ch))
            }
        }
        flush()
        return tokens
    }

    private static func isWhitespaceToken(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func mergeSpans(tokens: [String], highlighted: Set<Int>) -> [InlineDiffSpan] {
        var spans: [InlineDiffSpan] = []
        for (idx, tok) in tokens.enumerated() {
            let hl = highlighted.contains(idx)
            if var last = spans.last, last.isHighlighted == hl {
                last.text += tok
                spans[spans.count - 1] = last
            } else {
                spans.append(InlineDiffSpan(text: tok, isHighlighted: hl))
            }
        }
        return spans
    }

    /// 统计增删行数
    public static func stats(_ rows: [DiffRow]) -> (added: Int, removed: Int) {
        var add = 0, rem = 0
        for r in rows {
            switch r.kind {
            case .added: add += 1
            case .removed: rem += 1
            case .changed: add += 1; rem += 1
            case .same: break
            }
        }
        return (add, rem)
    }
}
