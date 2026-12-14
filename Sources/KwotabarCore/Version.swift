import Foundation

public enum AppVersion {
    /// True when `candidate` ("v1.2", "1.10.0") is a later version than `current` ("1.2").
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate), b = parts(current)
        guard !a.isEmpty else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func parts(_ s: String) -> [Int] {
        let trimmed = s.trimmingCharacters(in: .whitespaces).drop { $0 == "v" || $0 == "V" }
        return trimmed.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }

    /// "1.2" from a release tag such as "v1.2".
    public static func clean(_ tag: String) -> String {
        String(tag.trimmingCharacters(in: .whitespaces).drop { $0 == "v" || $0 == "V" })
    }
}
