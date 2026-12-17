import Foundation
import MOTUControl

/// システムの言語（先頭が日本語なら日本語、それ以外は英語）。起動時に 1 回決める。
let appLanguage = UILanguage.preferred(Locale.preferredLanguages)

/// 画面の文言を、システムの言語に合わせて選ぶ。
func t(_ japanese: String, _ english: String) -> String {
    appLanguage.pick(japanese, english)
}
