import XCTest
#if canImport(ShortcutCycleCore)
@testable import ShortcutCycleCore
#else
@testable import ShortcutCycle
#endif

final class URLDocumentationTests: XCTestCase {
    func testDocumentedOpenCommandsParse() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let examples = try NSRegularExpression(
            pattern: #"(?m)^open "((?:shortcutcycle|shortcutcycle-dev)://[^"]+)""#
        )

        for name in ["README.md", "URL_SCHEME.md"] {
            let file = repository.appendingPathComponent(name)
            let text = try String(contentsOf: file, encoding: .utf8)
            let matches = examples.matches(in: text, range: NSRange(text.startIndex..., in: text))
            var checked = 0
            for match in matches {
                let range = try XCTUnwrap(Range(match.range(at: 1), in: text))
                let example = String(text[range])
                // The reference also includes one placeholder command template.
                if example.contains("<") { continue }
                let expanded = example.replacingOccurrences(of: "$HOME", with: "/Users/example")
                let url = try XCTUnwrap(URL(string: expanded), "\(name): \(example)")
                XCTAssertNotNil(ShortcutCycleURLParser.parse(url), "\(name): \(example)")
                checked += 1
            }
            XCTAssertGreaterThan(checked, 0, "\(name) contains no executable examples")
        }
    }
}
