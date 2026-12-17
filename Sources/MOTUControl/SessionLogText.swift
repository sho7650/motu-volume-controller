import MOTUProtocol

/// セッションの出来事をログの 1 行にする。長時間の検証で、いつ何を書き込んだか（書き込んでいないか）を後から確かめるため。
/// 認証の情報は含まない（出来事に含まれないため）。
extension SessionNote {
    public var logText: String {
        switch self {
        case .opened(let link): "\(link.rawValue): 接続を開く"
        case .closed(let link): "\(link.rawValue): 接続を閉じる"
        case .waiting(let link, let delay): "\(link.rawValue): \(delay.components.seconds) 秒待ってからつなぎ直す"
        case .outcome(let id, .applied(let change)): "依頼 \(id): 反映（\(Self.describe(change))）"
        case .outcome(let id, let outcome): "依頼 \(id): " + (OutcomeText.note(for: outcome) ?? "\(outcome)")
        case .transmitted(let change): "【書き込み】書き込み用の接続に送信を渡した（\(Self.describe(change))）"
        case .transmitUnavailable: "書き込みの求めを受けたが、書き込み用の接続が開いていないので送らない"
        }
    }

    private static func describe(_ change: DeviceWriteMessage.Change) -> String {
        switch change {
        case .mainVolume(let from, let to): "音量 \(from.displayText) → \(to.displayText)"
        case .mute(let from, let to): "ミュート \(word(from)) → \(word(to))"
        }
    }

    private static func word(_ state: MuteState) -> String {
        state == .muted ? "あり" : "なし"
    }
}
