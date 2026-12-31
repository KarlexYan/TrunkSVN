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
    /// svn 日期形如 2026-12-31T03:12:17.123456Z，去掉小数部分再解析最稳
    static func parse(_ s: String?) -> Date? {
        guard let s, s.count >= 19 else { return nil }
        let base = String(s.prefix(19)) + "Z"
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: base)
    }
}
