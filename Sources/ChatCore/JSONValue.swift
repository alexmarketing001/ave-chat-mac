import Foundation

/// 群消息的字段不全由我们定（App、群成员都能写），所以不用严格的 Codable：缺字段、类型不对都不该让整页消息取不出来。
public enum JSONValue: Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(data: Data) throws { self.init(any: try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) }

    init(any: Any) {
        switch any {
        case let n as NSNumber: self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map(JSONValue.init(any:)))
        case let o as [String: Any]: self = .object(o.mapValues(JSONValue.init(any:)))
        default: self = .null
        }
    }

    public subscript(_ key: String) -> JSONValue { if case let .object(o) = self { return o[key] ?? .null }; return .null }
    public var list: [JSONValue] { if case let .array(a) = self { return a }; return [] }
    public var isObject: Bool { if case .object = self { return true }; return false }
    public var isNull: Bool { self == .null }
    /// 字符串或数字都当字符串（账号 ID 有时是数字）；对象、布尔不算
    public var text: String {
        switch self {
        case let .string(s): return s
        case let .number(n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        default: return ""
        }
    }
    public var number: Double? {
        switch self {
        case let .number(n): return n
        case let .string(s): return Double(s)
        default: return nil
        }
    }
    public var int: Int { guard let n = number, n.isFinite, abs(n) < 1e15 else { return 0 }; return Int(n) }
    public var bool: Bool { self == .bool(true) || self == .string("true") }
    /// 卡片里的 { zh, en }：先中文，空的取英文；直接是字符串的原样
    public var zh: String {
        if isObject { return [self["zh"], self["en"]].map(\.text).first { !$0.isEmpty } ?? "" }
        return text
    }
}
