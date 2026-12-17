import MOTUProtocol

/// CLI（ソケット）の 1 行の依頼と 1 行の返事（設計書 §7.4）。入出力は持たない。
///
/// 受け付けるのは決まった形だけ。上げるのは 1 段、下げるのは 1〜3 段（URL と同じ）。安全の判定は中核が行う。
public enum ControlLine {
    public enum Request: Equatable, Sendable {
        case status
        case commands([VolumeCommand])
    }

    public enum Rejection: Error, Equatable, Sendable {
        case tooLong
        case unknownCommand
        case invalidSteps
    }

    public static let maxLength = 32
    /// 返事の上限（文字数）。CLI 側の受け取りの上限（1024 バイト）に収める。
    public static let maxReplyLength = 200

    private static let single: [String: VolumeCommand] = [
        "mute": .mute, "unmute": .unmute, "toggle-mute": .toggleMute,
    ]

    public static func parse(_ line: String) -> Result<Request, Rejection> {
        guard line.utf8.count <= maxLength else { return .failure(.tooLong) }
        guard line.utf8.allSatisfy({ (0x21...0x7E).contains($0) || $0 == 0x20 }) else { return .failure(.unknownCommand) }
        let words = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard let name = words.first, words.allSatisfy({ !$0.isEmpty }), words.count <= 2 else {
            return .failure(.unknownCommand)
        }
        let argument = words.count == 2 ? words[1] : nil
        switch name {
        case "status", "get":
            return argument == nil ? .success(.status) : .failure(.unknownCommand)
        case "up", "down":
            let command: VolumeCommand = name == "up" ? .up : .down
            let limit = command == .up ? 1 : 3
            guard let steps = parseSteps(argument ?? "1"), (1...limit).contains(steps) else {
                return .failure(.invalidSteps)
            }
            return .success(.commands(Array(repeating: command, count: steps)))
        default:
            guard let command = single[name], argument == nil else { return .failure(.unknownCommand) }
            return .success(.commands([command]))
        }
    }

    /// 1 桁の数字だけ（先頭の 0・符号・全角は受け付けない）。
    private static func parseSteps(_ text: String) -> Int? {
        guard text.utf8.count == 1, let byte = text.utf8.first, (0x31...0x39).contains(byte) else { return nil }
        return Int(byte - 0x30)
    }

    // MARK: - 返事

    public static func reply(status: ControllerStatus?, language l: UILanguage = .japanese) -> String {
        guard let status else { return "error not-ready " + l.pick("本体が見つかりません", "Device not found") }
        guard status.readiness == .ready, let volume = status.volume, let mute = status.mute else {
            return "error not-ready " + oneLine(StatusPresentation.describe(status.readiness, language: l))
        }
        return values(volume: volume, mute: mute)
    }

    /// 操作の結果。反映したときは、反映した値で返す（状態の知らせより先に届くことがあるため）。
    public static func reply(outcome: RequestOutcome, status: ControllerStatus?, language l: UILanguage = .japanese) -> String {
        switch outcome {
        case .applied(.mainVolume(_, let volume)):
            guard let mute = status?.mute else { return "ok" }
            return values(volume: volume, mute: mute)
        case .applied(.mute(_, let mute)):
            guard let volume = status?.volume else { return "ok" }
            return values(volume: volume, mute: mute)
        case .refused: return failure("refused", outcome, l)
        case .dropped: return failure("dropped", outcome, l)
        case .superseded: return failure("superseded", outcome, l)
        case .unconfirmed: return failure("unconfirmed", outcome, l)
        }
    }

    public static func reply(rejection: Rejection, language l: UILanguage = .japanese) -> String {
        let reason = switch rejection {
        case .tooLong: l.pick("長すぎます", "Too long")
        case .unknownCommand:
            l.pick(
                "形が違います（status・get・up・down N・mute・unmute・toggle-mute）",
                "Unknown request (status, get, up, down N, mute, unmute, toggle-mute)"
            )
        case .invalidSteps: l.pick("段数が違います（上げるのは 1、下げるのは 1〜3）", "Wrong number of steps (up: 1, down: 1-3)")
        }
        return "error invalid-request " + reason
    }

    private static func values(volume: MainVolume, mute: MuteState) -> String {
        let number = switch volume {
        case .decibels(let db): "\(db)"
        case .negativeInfinity: "-inf"
        }
        return "ok \(number) dB muted=\(mute == .muted)"
    }

    private static func failure(_ kind: String, _ outcome: RequestOutcome, _ l: UILanguage) -> String {
        "error \(kind) " + oneLine(OutcomeText.note(for: outcome, language: l) ?? "")
    }

    /// 1 行にして、制御文字（Cc）と書式文字（Cf。双方向の制御を含む）を空白に替え、長さを切り詰める。
    /// 本体が送る文字列（機種名など）が混ざるため、端末の表示を乗っ取られないようにする。
    private static func oneLine(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            default: scalars.append(scalar)
            }
        }
        return String(String(scalars).prefix(maxReplyLength - 32))
    }
}
