import AppKit
import MOTUProtocol

/// Device Password の入力。入力はすぐにハッシュにし、平文は保持しない。
@MainActor
enum PasswordDialog {
    static func ask() -> PasswordHash? {
        let alert = NSAlert()
        alert.messageText = t("MOTU の Device Password", "MOTU Device Password")
        alert.informativeText = t(
            """
            CueMix で設定した本体のパスワードを入力してください。
            入力はすぐにハッシュにして、この Mac の Keychain（ロック解除中のみ・同期なし）に保存します。パスワードそのものは保存しません。
            """,
            """
            Enter the device password set in CueMix.
            It is hashed immediately and stored in this Mac's Keychain (only while unlocked, not synced). The password itself is not stored.
            """
        )
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: t("保存", "Save"))
        alert.addButton(withTitle: t("キャンセル", "Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate()
        defer { field.stringValue = "" }
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return PasswordHash(password: field.stringValue)
    }
}
