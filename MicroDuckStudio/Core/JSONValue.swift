import Foundation

/// 一个可以装下任意 JSON 的值。Studio 的 `/ws` 与 `/api/*` 字段随版本增加，
/// iOS 端不把字段写死成 struct，而是保留原始 JSON，再用强类型 helper 读取已知字段。
enum JSONValue: Codable, Equatable, Sendable, ExpressibleByStringLiteral,
                 ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
                 ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral,
                 ExpressibleByDictionaryLiteral {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(floatLiteral value: Double) { self = .number(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSONValue)...) {
        var out: [String: JSONValue] = [:]
        for (k, v) in elements { out[k] = v }
        self = .object(out)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Int.self) { self = .number(Double(v)); return }
        if let v = try? c.decode(Double.self) { self = .number(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([JSONValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: JSONValue].self) { self = .object(v); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v):
            if v.isFinite, v.rounded() == v, abs(v) < 9_007_199_254_740_992 {
                try c.encode(Int(v))
            } else {
                try c.encode(v)
            }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    static func parse(_ data: Data) -> JSONValue {
        (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
    }

    static func parse(_ string: String) -> JSONValue {
        guard let data = string.data(using: .utf8) else { return .null }
        return parse(data)
    }

    func encodedData(pretty: Bool = false) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    func encodedString(pretty: Bool = false) -> String {
        String(data: encodedData(pretty: pretty), encoding: .utf8) ?? "null"
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }
    var arrayValue: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
    var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }
    var doubleValue: Double? {
        switch self {
        case .number(let v): return v
        case .string(let v): return Double(v)
        default: return nil
        }
    }
    var intValue: Int? {
        if case .number(let v) = self, v.isFinite { return Int(v) }
        if case .string(let v) = self { return Int(v) }
        return nil
    }
    var boolValue: Bool? {
        switch self {
        case .bool(let v): return v
        case .number(let v): return v != 0
        default: return nil
        }
    }
    /// 页面/后端有时给 true/false，有时给 1/0，有时给 "1"。
    var truthy: Bool {
        switch self {
        case .bool(let v): return v
        case .number(let v): return v != 0
        case .string(let v): return ["1", "true", "yes", "on"].contains(v.lowercased())
        case .array(let v): return !v.isEmpty
        case .object(let v): return !v.isEmpty
        case .null: return false
        }
    }
    var isNull: Bool {
        if case .null = self { return true }
        return false
    }
    var isEmptyValue: Bool {
        switch self {
        case .null: return true
        case .string(let v): return v.isEmpty
        case .array(let v): return v.isEmpty
        case .object(let v): return v.isEmpty
        default: return false
        }
    }

    subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    subscript(index: Int) -> JSONValue? {
        guard let arr = arrayValue, arr.indices.contains(index) else { return nil }
        return arr[index]
    }

    /// 点分路径读取，例如 `raw["pad"]["live"]["buttons"]["a"]`。
    func path(_ keys: String...) -> JSONValue? {
        var cur = self
        for key in keys {
            guard let next = cur[key] else { return nil }
            cur = next
        }
        return cur
    }

    /// 把任意 `Encodable` 值转成 JSONValue（给命令参数用）。
    static func from<T: Encodable>(_ value: T) -> JSONValue {
        guard let data = try? JSONEncoder().encode(value) else { return .null }
        return parse(data)
    }

    var prettyDescription: String { encodedString(pretty: true) }
}

extension Optional where Wrapped == JSONValue {
    var string: String? { self?.stringValue }
    var double: Double? { self?.doubleValue }
    var int: Int? { self?.intValue }
    var bool: Bool? { self?.boolValue }
    var object: [String: JSONValue]? { self?.objectValue }
    var array: [JSONValue]? { self?.arrayValue }
}

extension Dictionary where Key == String, Value == JSONValue {
    func str(_ key: String, default def: String = "—") -> String {
        if let s = self[key]?.stringValue, !s.isEmpty { return s }
        if let n = self[key]?.doubleValue { return Format.number(n) }
        return def
    }

    func num(_ key: String) -> Double? { self[key]?.doubleValue }
    func int(_ key: String) -> Int? { self[key]?.intValue }
    func flag(_ key: String) -> Bool { self[key]?.truthy ?? false }
    func dict(_ key: String) -> [String: JSONValue] { self[key]?.objectValue ?? [:] }
    func list(_ key: String) -> [JSONValue] { self[key]?.arrayValue ?? [] }
    func text(_ key: String) -> String? {
        guard let s = self[key]?.stringValue, !s.isEmpty else { return nil }
        return s
    }
}

enum Format {
    static func number(_ v: Double, digits: Int = 1) -> String {
        if v.isNaN || v.isInfinite { return "—" }
        if v.rounded() == v { return String(Int(v)) }
        return String(format: "%.\(digits)f", v)
    }
    static func fixed(_ v: Double, _ digits: Int = 1, unit: String = "") -> String {
        "\(String(format: "%.\(digits)f", v))\(unit)"
    }
    static func ms(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v < 1000 ? "\(Int(v)) ms" : String(format: "%.1f s", v / 1000)
    }
    static func time(_ epochSeconds: Double?) -> String {
        guard let epochSeconds else { return "—" }
        let d = Date(timeIntervalSince1970: epochSeconds)
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f.string(from: d)
    }
}
