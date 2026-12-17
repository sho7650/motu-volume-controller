import Foundation
import MOTULocalControl

/// Raycast・ターミナル用の CLI。MOTU Volume（メニューバーのアプリ）のソケットに 1 行を送り、返事を表示する。
///
/// 依頼の形と安全の判定はアプリ側で行う。この CLI は本体へ直接つながない。
/// 終了コード：0 = ok、1 = アプリが断った・反映しなかった、2 = 使い方の誤り・アプリにつながらない。
/// 返事の言語はアプリが決める（システムの言語）。ここで出す文言も同じ決め方にする。

let japanese = Locale.preferredLanguages.first?.hasPrefix("ja") == true
func t(_ ja: String, _ en: String) -> String { japanese ? ja : en }

let usage = t(
    """
    使い方: motu-vol <依頼>
      status | get        今の音量とミュート
      up                  1 dB 上げる（上限まで）
      down [1-3]          1〜3 dB 下げる
      mute | unmute | toggle-mute
    """,
    """
    Usage: motu-vol <request>
      status | get        current volume and mute
      up                  raise 1 dB (up to the limit)
      down [1-3]          lower 1-3 dB
      mute | unmute | toggle-mute
    """
)

let arguments = CommandLine.arguments.dropFirst()
guard let first = arguments.first, !["-h", "--help", "help"].contains(first) else {
    print(usage)
    exit(arguments.isEmpty ? 2 : 0)
}

do {
    let reply = try LocalControlClient.request(arguments.joined(separator: " "))
    print(reply)
    exit(reply.hasPrefix("ok") ? 0 : 1)
} catch {
    let message = switch error {
    case .notRunning: t("MOTU Volume が起動していません", "MOTU Volume is not running")
    case .noReply: t("MOTU Volume から返事がありませんでした", "No reply from MOTU Volume")
    case .pathTooLong: t("ソケットの場所が長すぎます", "The socket path is too long")
    case .unsafeDirectory, .pathOccupied, .alreadyRunning: t("ソケットの場所に問題があります", "There is a problem with the socket path")
    case .system(let call, let code): t("\(call) に失敗しました", "\(call) failed") + "（\(String(cString: strerror(code)))）"
    }
    fputs("error \(message)\n", stderr)
    exit(2)
}
