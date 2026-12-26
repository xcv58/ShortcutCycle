import Foundation

enum AppSupportLinks {
    static let feedback: URL = URL(string: "https://github.com/xcv58/ShortcutCycle/issues")!
    static let writeReview: URL = URL(string: "https://apps.apple.com/app/id6758281578?action=write-review")!

    static func automationGuide(language: String) -> URL {
        let url = URL(string: "https://s.jenny.media/#url-scheme")!
        // Let the website choose its default unless the app has an explicit language.
        guard LanguageManager.shared.supportedLanguages.contains(where: { $0.code == language }) else {
            return url
        }
        return url.appending(queryItems: [URLQueryItem(name: "lang", value: language)])
    }
}
