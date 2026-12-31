import Foundation

/// 解析并解决 SVN 文本冲突标记（支持标准 2-way `<<<<<<< / ======= / >>>>>>>` 与 diff3 `|||||||` 格式）
public struct ConflictHunk: Identifiable, Hashable, Sendable {
    public var id: Int { index }
    public var index: Int
    /// 整个冲突块在 NSString (UTF-16) 中的范围（含首尾标记行与末尾换行）
    public var nsRange: NSRange
    /// 起始行号（1-based）
    public var startLine: Int
    public var mineLabel: String
    public var theirsLabel: String
    public var mineText: String
    public var baseText: String?
    public var theirsText: String
    /// 原始换行符（\r\n 或 \n），替换时保留一致
    public var lineEnding: String
}

public enum ConflictResolution: Sendable {
    case mine
    case theirs
    case bothMineFirst
    case bothTheirsFirst
    case base
}

public enum ConflictParser {
    /// 扫描文本中的所有冲突块
    public static func parse(_ text: String) -> [ConflictHunk] {
        let ns = text as NSString
        let len = ns.length
        guard len > 0 else { return [] }

        struct LineSpan {
            let lineNo: Int
            let fullRange: NSRange      // 含行尾换行符
            let content: String         // 不含 \r\n 或 \n
            let ending: String
        }

        var lines: [LineSpan] = []
        var pos = 0
        var lineNo = 1
        while pos < len {
            let r = ns.lineRange(for: NSRange(location: pos, length: 0))
            let raw = ns.substring(with: r)
            let ending: String
            let content: String
            if raw.hasSuffix("\r\n") {
                ending = "\r\n"
                content = String(raw.dropLast(2))
            } else if raw.hasSuffix("\n") {
                ending = "\n"
                content = String(raw.dropLast(1))
            } else {
                ending = ""
                content = raw
            }
            lines.append(LineSpan(lineNo: lineNo, fullRange: r, content: content, ending: ending))
            pos = r.location + r.length
            lineNo += 1
        }

        var hunks: [ConflictHunk] = []
        var i = 0
        while i < lines.count {
            let cur = lines[i]
            guard cur.content.hasPrefix("<<<<<<<") else {
                i += 1
                continue
            }
            let mineLabel = cur.content.dropFirst(7).trimmingCharacters(in: .whitespaces)
            let startIdx = i
            var baseIdx: Int?
            var sepIdx: Int?
            var endIdx: Int?

            var j = i + 1
            while j < lines.count {
                let c = lines[j].content
                if c.hasPrefix("<<<<<<<") {
                    // 遇到未闭合嵌套标记，放弃当前起始点
                    break
                } else if c.hasPrefix("|||||||"), sepIdx == nil, baseIdx == nil {
                    baseIdx = j
                } else if c == "=======" || (c.hasPrefix("=======") && c.dropFirst(7).trimmingCharacters(in: .whitespaces).isEmpty), sepIdx == nil {
                    sepIdx = j
                } else if c.hasPrefix(">>>>>>>"), sepIdx != nil {
                    endIdx = j
                    break
                }
                j += 1
            }

            guard let sIdx = sepIdx, let eIdx = endIdx else {
                i += 1
                continue
            }

            let mineEnd = baseIdx ?? sIdx
            let mineSlice = lines[(startIdx + 1)..<mineEnd]
            let baseSlice = baseIdx.map { lines[($0 + 1)..<sIdx] }
            let theirsSlice = lines[(sIdx + 1)..<eIdx]

            let ending = cur.ending.isEmpty ? "\n" : cur.ending
            let mineText = mineSlice.map { $0.content + $0.ending }.joined()
            let baseText = baseSlice.map { $0.map { $0.content + $0.ending }.joined() }
            let theirsText = theirsSlice.map { $0.content + $0.ending }.joined()
            let theirsLabel = lines[eIdx].content.dropFirst(7).trimmingCharacters(in: .whitespaces)

            let startLoc = lines[startIdx].fullRange.location
            let endLoc = lines[eIdx].fullRange.location + lines[eIdx].fullRange.length
            hunks.append(ConflictHunk(
                index: hunks.count,
                nsRange: NSRange(location: startLoc, length: endLoc - startLoc),
                startLine: lines[startIdx].lineNo,
                mineLabel: mineLabel.isEmpty ? "mine" : mineLabel,
                theirsLabel: theirsLabel.isEmpty ? "theirs" : theirsLabel,
                mineText: mineText,
                baseText: baseText,
                theirsText: theirsText,
                lineEnding: ending
            ))
            i = eIdx + 1
        }
        return hunks
    }

    /// 计算将某个冲突块替换为指定方案后的文本片段
    public static func replacement(for hunk: ConflictHunk, choice: ConflictResolution) -> String {
        switch choice {
        case .mine:
            return hunk.mineText
        case .theirs:
            return hunk.theirsText
        case .bothMineFirst:
            return joinTwo(hunk.mineText, hunk.theirsText, ending: hunk.lineEnding)
        case .bothTheirsFirst:
            return joinTwo(hunk.theirsText, hunk.mineText, ending: hunk.lineEnding)
        case .base:
            return hunk.baseText ?? hunk.mineText
        }
    }

    /// 解决指定下标的单个冲突块，返回更新后的完整文本
    public static func resolve(_ text: String, hunkIndex: Int, choice: ConflictResolution) -> String {
        let hunks = parse(text)
        guard hunkIndex >= 0 && hunkIndex < hunks.count else { return text }
        let hunk = hunks[hunkIndex]
        let ns = NSMutableString(string: text)
        ns.replaceCharacters(in: hunk.nsRange, with: replacement(for: hunk, choice: choice))
        return ns as String
    }

    /// 一次性按同一策略解决全部冲突块
    public static func resolveAll(_ text: String, choice: ConflictResolution) -> String {
        let hunks = parse(text)
        guard !hunks.isEmpty else { return text }
        let ns = NSMutableString(string: text)
        for h in hunks.reversed() {
            ns.replaceCharacters(in: h.nsRange, with: replacement(for: h, choice: choice))
        }
        return ns as String
    }

    private static func joinTwo(_ a: String, _ b: String, ending: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if a.hasSuffix("\n") { return a + b }
        return a + ending + b
    }
}
