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

/// 左右对比用的行级 diff
public struct DiffRow: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case same, added, removed, changed }
    public var id: Int
    public var kind: Kind
    public var leftNumber: Int?
    public var left: String?
    public var rightNumber: Int?
    public var right: String?
}

public enum LineDiff {
    public static func lines(_ s: String) -> [String] {
        if s.isEmpty { return [] }
        var arr = s.components(separatedBy: "\n")
        if arr.last == "" { arr.removeLast() }
        return arr.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
    }

    public static func rows(old: String, new: String) -> [DiffRow] {
        let a = lines(old), b = lines(new)
        let diff = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        var rows: [DiffRow] = []
        var i = 0, j = 0
        func add(_ k: DiffRow.Kind, _ li: Int?, _ ri: Int?) {
            rows.append(DiffRow(id: rows.count, kind: k,
                                leftNumber: li.map { $0 + 1 }, left: li.map { a[$0] },
                                rightNumber: ri.map { $0 + 1 }, right: ri.map { b[$0] }))
        }
        while i < a.count || j < b.count {
            var rs: [Int] = [], ins: [Int] = []
            while i < a.count, removed.contains(i) { rs.append(i); i += 1 }
            while j < b.count, inserted.contains(j) { ins.append(j); j += 1 }
            if rs.isEmpty && ins.isEmpty {
                if i < a.count && j < b.count { add(.same, i, j) }
                else if i < a.count { add(.removed, i, nil) }
                else if j < b.count { add(.added, nil, j) }
                i += 1; j += 1
                continue
            }
            let paired = min(rs.count, ins.count)
            for k in 0..<paired { add(.changed, rs[k], ins[k]) }
            for k in paired..<rs.count { add(.removed, rs[k], nil) }
            for k in paired..<ins.count { add(.added, nil, ins[k]) }
        }
        return rows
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
