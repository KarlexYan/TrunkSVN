import Foundation

/// 极简 XML DOM：svn --xml 输出体量不大，直接建树再取值最省事
public final class XNode {
    public let name: String
    public var attributes: [String: String]
    public var children: [XNode] = []
    public var text: String = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    public subscript(attr: String) -> String? { attributes[attr] }

    public func child(_ name: String) -> XNode? { children.first { $0.name == name } }
    public func all(_ name: String) -> [XNode] { children.filter { $0.name == name } }
    public func childText(_ name: String) -> String? { child(name)?.text }

    /// 按路径取子节点，如 "wc-status/commit"
    public func path(_ p: String) -> XNode? {
        var cur: XNode? = self
        for part in p.split(separator: "/") { cur = cur?.child(String(part)) }
        return cur
    }

    public static func parse(_ data: Data) throws -> XNode {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw SVNError.parseFailed(parser.parserError?.localizedDescription ?? L10n.t("XML 解析失败", "Failed to parse XML"))
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var stack: [XNode] = []
        var root: XNode?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let n = XNode(name: elementName, attributes: attributeDict)
            stack.last?.children.append(n)
            if root == nil { root = n }
            stack.append(n)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }
    }
}

enum SVNDate {
    /// 快速零分配解析 svn --xml 输出的 ISO-8601 UTC 时间（形如 `2026-12-31T03:12:17.123456Z`），避免高频构造 ISO8601DateFormatter。
    /// 注意：按 svn XML 约定固定作为 UTC 解析并截断到秒级（忽略小数秒，不处理非 UTC 时区偏移）。
    static func parse(_ s: String?) -> Date? {
        guard let s, s.utf8.count >= 19 else { return nil }
        let bytes = Array(s.utf8.prefix(19))
        // 验证 YYYY-MM-DDTHH:MM:SS（兼容空格分隔日期与时间）
        guard bytes[4] == UInt8(ascii: "-"),
              bytes[7] == UInt8(ascii: "-"),
              bytes[10] == UInt8(ascii: "T") || bytes[10] == UInt8(ascii: " "),
              bytes[13] == UInt8(ascii: ":"),
              bytes[16] == UInt8(ascii: ":") else {
            return nil
        }
        func parseInt(_ start: Int, count: Int) -> Int32? {
            var value: Int32 = 0
            for i in start..<(start + count) {
                let b = bytes[i]
                guard b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") else { return nil }
                value = value * 10 + Int32(b - UInt8(ascii: "0"))
            }
            return value
        }
        guard let year = parseInt(0, count: 4),
              let month = parseInt(5, count: 2),
              let day = parseInt(8, count: 2),
              let hour = parseInt(11, count: 2),
              let minute = parseInt(14, count: 2),
              let second = parseInt(17, count: 2) else {
            return nil
        }
        var t = tm()
        t.tm_year = year - 1900
        t.tm_mon = month - 1
        t.tm_mday = day
        t.tm_hour = hour
        t.tm_min = minute
        t.tm_sec = second
        let secs = timegm(&t)
        return Date(timeIntervalSince1970: TimeInterval(secs))
    }
}
