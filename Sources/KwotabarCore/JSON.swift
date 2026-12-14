import Foundation

/// A decoded JSON object. Claude's endpoints are private and undocumented, so everything is read
/// through the tolerant accessors below: every lookup is optional and a wrong type returns nil
/// instead of crashing.
public typealias JSONObject = [String: Any]

public enum JSON {
    /// Decodes data into a JSON value, or nil if it isn't JSON at all.
    public static func value(from data: Data) -> Any? {
        guard !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    public static func object(from data: Data) -> JSONObject? {
        value(from: data) as? JSONObject
    }
}

extension Dictionary where Key == String, Value == Any {
    func obj(_ key: String) -> JSONObject? { self[key] as? JSONObject }

    func objs(_ key: String) -> [JSONObject]? {
        (self[key] as? [Any])?.compactMap { $0 as? JSONObject }
    }

    func str(_ key: String) -> String? {
        guard let s = self[key] as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// A finite number, or nil. Booleans are not numbers; numeric strings are accepted.
    func num(_ key: String) -> Double? {
        guard let v = self[key], !(v is NSNull) else { return nil }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = v as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite {
            return d
        }
        return nil
    }

    func bool(_ key: String) -> Bool? {
        guard let v = self[key], !(v is NSNull) else { return nil }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String {
            switch s.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        }
        return nil
    }

    func date(_ key: String) -> Date? { str(key).flatMap(ISODate.parse) }

    func has(_ key: String) -> Bool {
        guard let v = self[key] else { return false }
        return !(v is NSNull)
    }
}

/// Parses ISO-8601 timestamps as Claude sends them: with or without fractional seconds
/// (any number of digits, e.g. ".69"), with "Z" or "+00:00" offsets.
public enum ISODate {
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func parse(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let t = s.firstIndex(of: "T") else { return nil }
        var fraction = 0.0
        var cleaned = s
        if let dot = s[t...].firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isASCII, s[end].isNumber { end = s.index(after: end) }
            let digits = s[s.index(after: dot)..<end]
            if !digits.isEmpty { fraction = Double("0." + digits) ?? 0 }
            cleaned = String(s[..<dot]) + String(s[end...])
        }
        let base = formatter.date(from: cleaned) ?? formatter.date(from: cleaned + "Z")
        return base?.addingTimeInterval(fraction)
    }
}
