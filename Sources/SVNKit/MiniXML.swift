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
    /// 快速零分配解析 svn ISO-8601 UTC 时间（形如 2026-12-31T03:12:17.123456Z），避免高频构造 ISO8601DateFormatter
    static func parse(_ s: String?) -> Date? {
        guard let s, s.utf8.count >= 19 else { return nil }
        let bytes = Array(s.utf8.prefix(19))
        // 验证分隔符位置：YYYY-MM-DDTHH:MM:SS
        guard bytes[4] == 45, bytes[7] == 45, (bytes[10] == 84 || bytes[10] == 32), bytes[13] == 58, bytes[16] == 58 else {
            return nil
        }
        func digit(_ idx: Int) -> Int32? {
            let b = bytes[idx]
            guard b >= 48 && b <= 57 else { return nil }
            return Int32(b - 48)
        }
        guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
              let m0 = digit(5), let m1 = digit(6),
              let d0 = digit(8), let d1 = digit(9),
              let h0 = digit(11), let h1 = digit(12),
              let n0 = digit(14), let n1 = digit(15),
              let s0 = digit(17), let s1 = digit(18) else {
            return nil
        }
        var t = tm()
        t.tm_year = (y0 * 1000 + y1 * 100 + y2 * 10 + y3) - 1900
        t.tm_mon = (m0 * 10 + m1) - 1
        t.tm_mday = d0 * 10 + d1
        t.tm_hour = h0 * 10 + h1
        t.tm_min = n0 * 10 + n1
        t.tm_sec = s0 * 10 + s1
        let secs = timegm(&t)
        return Date(timeIntervalSince1970: TimeInterval(secs))
    }
}
