import ServiceManagement

/// ログイン時の起動（SMAppService の mainApp）。利用者がメニューで選んだときだけ登録・解除する。自動では登録しない。
@MainActor
enum LoginItem {
    enum State: Equatable {
        case enabled
        case disabled
        /// 登録したが、システム設定の「ログイン項目」で許可が要る。
        case requiresApproval
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }

    /// - Returns: 失敗したときの短い知らせ。うまくいけば nil。
    static func set(enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            return t(
                "ログイン時の起動を\(enabled ? "設定" : "解除")できませんでした（\(error.localizedDescription)）",
                "Couldn't \(enabled ? "enable" : "disable") launch at login (\(error.localizedDescription))"
            )
        }
        if enabled, state == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return t("システム設定の「ログイン項目」で MOTU Volume を許可してください", "Allow MOTU Volume in System Settings > Login Items")
        }
        return nil
    }
}
