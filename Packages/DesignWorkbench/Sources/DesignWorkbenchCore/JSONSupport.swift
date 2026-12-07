import Foundation

// MARK: - Deterministic JSON encoding

/// Shared JSON helpers. All persisted JSON uses `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]`
/// and a trailing newline so files are byte-stable across runs.
public enum DWJSON {
    public static func prettyEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func compactEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Pretty JSON text with a trailing newline (file format).
    public static func prettyString<T: Encodable>(_ value: T) throws -> String {
        let data = try prettyEncoder().encode(value)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// Pretty JSON data without a trailing newline (HTTP body format).
    public static func prettyData<T: Encodable>(_ value: T) throws -> Data {
        try prettyEncoder().encode(value)
    }

    /// Single-line JSON text (SSE frame format).
    public static func compactString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try compactEncoder().encode(value), as: UTF8.self)
    }

    /// Parses raw JSON into Foundation objects (`[String: Any]`, `[Any]`, `NSNumber`, `String`, `NSNull`).
    public static func parse(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    public static func parse(_ text: String) throws -> Any {
        try parse(Data(text.utf8))
    }

    /// Converts an `Encodable` model into raw Foundation JSON objects for schema validation.
    public static func rawObject<T: Encodable>(_ value: T) throws -> Any {
        try parse(compactEncoder().encode(value))
    }

    /// Decodes a typed model from raw Foundation JSON objects.
    public static func decode<T: Decodable>(_ type: T.Type, fromRaw raw: Any) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed])
        return try JSONDecoder().decode(type, from: data)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

// MARK: - Number formatting

/// Formats a number the way JavaScript template literals do: integral values print without
/// a fractional part (`14`, `1`, `200`) and other values use the shortest round-trip form.
public func cleanNumber(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
    if value == value.rounded(), abs(value) < 1e15 {
        return String(Int64(value))
    }
    return "\(value)"
}

/// JavaScript `Math.round` (ties round toward +Infinity).
public func jsRound(_ x: Double) -> Double {
    let floorValue = x.rounded(.down)
    return (x - floorValue) >= 0.5 ? floorValue + 1 : floorValue
}

/// JavaScript `JSON.stringify(string)`.
public func jsStringLiteral(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\u{08}": out += "\\b"
        case "\u{0C}": out += "\\f"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if scalar.value < 0x20 {
                out += String(format: "\\u%04x", scalar.value)
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    out += "\""
    return out
}

/// JavaScript `String.prototype.trim()` equivalent.
func jsTrim(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// ISO-8601 timestamp with milliseconds (`Date.prototype.toISOString`).
public func isoTimestamp(_ date: Date = Date()) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter.string(from: date)
}

// MARK: - Dynamic JSON value

/// Sendable dynamic JSON value used for payloads whose shape is open-ended.
public enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 {
                try container.encode(Int64(n))
            } else {
                try container.encode(n)
            }
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }

    /// Converts Foundation JSON objects (from `JSONSerialization`) into `JSONValue`.
    public init(raw: Any?) {
        guard let raw, !(raw is NSNull) else {
            self = .null
            return
        }
        if let number = raw as? NSNumber {
            if RawJSON.isBool(number) {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        } else if let s = raw as? String {
            self = .string(s)
        } else if let a = raw as? [Any] {
            self = .array(a.map { JSONValue(raw: $0) })
        } else if let o = raw as? [String: Any] {
            self = .object(o.mapValues { JSONValue(raw: $0) })
        } else {
            self = .null
        }
    }

    public init<T: Encodable>(encoding value: T) throws {
        self = try DWJSON.decode(JSONValue.self, from: DWJSON.compactEncoder().encode(value))
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var numberValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }
}

// MARK: - Raw JSON type predicates (JavaScript `typeof` parity)

enum RawJSON {
    static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    static func record(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func string(_ value: Any?) -> String? {
        value as? String
    }

    /// `typeof value === "number"` (excludes booleans).
    static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, !isBool(n) else { return nil }
        return n.doubleValue
    }

    /// `typeof value === "boolean"`.
    static func bool(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, isBool(n) else { return nil }
        return n.boolValue
    }

    static func array(_ value: Any?) -> [Any]? {
        value as? [Any]
    }

    /// `value !== undefined` for a key lookup (JSON `null` counts as defined).
    static func isDefined(_ dict: [String: Any], _ key: String) -> Bool {
        dict[key] != nil
    }
}
