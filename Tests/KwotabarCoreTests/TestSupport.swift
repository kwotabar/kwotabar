import Foundation
import XCTest
@testable import KwotabarCore

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"),
                                "missing fixture \(name)")
        return try Data(contentsOf: url)
    }

    static func object(_ name: String) throws -> JSONObject {
        try XCTUnwrap(JSON.object(from: try data(name)))
    }

    static func usage(_ name: String) throws -> UsageParseResult {
        try XCTUnwrap(UsageParser.parse(try data(name)))
    }
}

func date(_ iso: String) -> Date {
    guard let d = ISODate.parse(iso) else { fatalError("bad date \(iso)") }
    return d
}

let pacific: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    return c
}()

let usEnglish = Locale(identifier: "en_US")

/// Date formatters put a narrow no-break space before AM/PM; compare with plain spaces.
func plain(_ s: String) -> String {
    s.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
}
