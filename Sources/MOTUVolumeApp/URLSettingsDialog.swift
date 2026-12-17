import AppKit
import MOTUControl

/// URL のトークンの表示・作り直し・コピー（設計書 §7.2・§7.3）。メニューから開くときだけ前面に出す。
@MainActor
enum URLSettingsDialog {
    enum Choice {
        case close
        case regenerate
    }

    /// クリップボード履歴のアプリに残さないよう求める印（nspasteboard.org の慣例）。
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func show(token: ControlToken?) -> Choice {
        NSApp.activate()
        guard let token else { return askCreate() }
        let examples = ControlURL.examples(token: token)
        let alert = NSAlert()
        alert.messageText = t("TourBox・Stream Deck に設定する URL", "URLs for TourBox and Stream Deck")
        let list = examples.joined(separator: "\n")
        alert.informativeText = t(
            """
            ボタンごとに、次のどれか 1 行を設定してください。
            上げる操作は 1 回 1 dB で、上限を超えません。

            \(list)

            Stream Deck では「システム」→「Website」を使ってください（「開く」はファイル用で、URL を渡しません）。「バックグラウンドで GET リクエストを送る」に当たる設定はオフにしてください。
            トークンを知っていれば、この Mac のほかのアプリからも音量を操作できます（上限まで）。漏れたと思ったら作り直してください。
            """,
            """
            Assign one of these lines to each button.
            Raising goes up 1 dB per press and never exceeds the limit.

            \(list)

            On Stream Deck, use System > Website ("Open" is for files and does not pass the URL). Keep the background GET request option off.
            Anyone who knows the token can control the volume from other apps on this Mac (up to the limit). Regenerate it if you think it has leaked.
            """
        )
        alert.addButton(withTitle: t("すべての URL をコピー", "Copy All URLs"))
        alert.addButton(withTitle: t("トークンを作り直す…", "Regenerate Token…"))
        alert.addButton(withTitle: t("閉じる", "Close"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            copy(examples.joined(separator: "\n"))
            return .close
        case .alertSecondButtonReturn:
            return confirmRegenerate() ? .regenerate : .close
        default:
            return .close
        }
    }

    private static func askCreate() -> Choice {
        let alert = NSAlert()
        alert.messageText = t("URL のトークンがありません", "No URL token yet")
        alert.informativeText = t(
            "TourBox・Stream Deck から操作するには、トークンを作って URL に入れます。トークンはこの Mac の Keychain に保存します。",
            "To control the volume from TourBox or Stream Deck, create a token and include it in the URLs. The token is stored in this Mac's Keychain."
        )
        alert.addButton(withTitle: t("トークンを作る", "Create Token"))
        alert.addButton(withTitle: t("閉じる", "Close"))
        return alert.runModal() == .alertFirstButtonReturn ? .regenerate : .close
    }

    private static func confirmRegenerate() -> Bool {
        let alert = NSAlert()
        alert.messageText = t("トークンを作り直しますか？", "Regenerate the token?")
        alert.informativeText = t(
            "作り直すと、TourBox・Stream Deck に設定した今の URL は使えなくなります。新しい URL を設定し直してください。",
            "The URLs currently set on TourBox and Stream Deck will stop working. Set the new URLs again."
        )
        alert.addButton(withTitle: t("作り直す", "Regenerate"))
        alert.addButton(withTitle: t("キャンセル", "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, concealedType], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: concealedType)
    }
}
