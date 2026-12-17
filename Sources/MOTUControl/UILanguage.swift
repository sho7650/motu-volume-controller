/// 画面と返事の言語。システムの言語の先頭が日本語なら日本語、それ以外は英語。
///
/// 中核は Foundation を使わない決まりなので、言語は呼ぶ側（アプリ）が `Locale.preferredLanguages` から決めて渡す。
public enum UILanguage: Equatable, Sendable {
    case japanese
    case english

    public static func preferred(_ identifiers: [String]) -> UILanguage {
        identifiers.first?.hasPrefix("ja") == true ? .japanese : .english
    }

    public func pick(_ japanese: String, _ english: String) -> String {
        self == .japanese ? japanese : english
    }
}
