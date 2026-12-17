import MOTUProtocol

/// メニューバーとメニューに出す文言。入出力は持たない。
///
/// 準備完了でなければ、メニューバーの題に音量を出さない（古い値を今の値と誤解させないため）。
public struct StatusPresentation: Equatable, Sendable {
    public enum Symbol: Equatable, Sendable {
        case speaker
        case muted
        case warning
    }

    public let title: String
    public let symbol: Symbol
    public let volumeLine: String
    public let connectionLine: String
    public let capLine: String
    /// メニューの操作を有効にするか（準備完了のときだけ。判定そのものは中核が行う）。
    public let canOperate: Bool
    /// スライダーの範囲（-99 dB から上限まで）。
    public let sliderRange: ClosedRange<Int>
    /// つまみの位置。準備完了でなければ nil。
    public let sliderPosition: Int?
    /// スライダーの横に出す今の値（上限を超えていても、そのままの値）。
    public let valueLabel: String
    /// ミュートのスイッチの状態。
    public let isMuted: Bool
    /// 音量が上限を超えている（上げる・ミュート解除はできない）。
    public let exceedsCap: Bool

    public init(_ status: ControllerStatus, language: UILanguage = .japanese) {
        let l = language
        let ready = status.readiness == .ready
        canOperate = ready
        let volume = status.volume.map(Self.number)
        title = ready ? volume ?? Self.unknownTitle : Self.unknownTitle
        symbol = !ready ? .warning : status.mute == .muted ? .muted : .speaker
        if let volume, let mute = status.mute {
            volumeLine = l.pick(
                "音量 \(volume) dB・\(mute == .muted ? "ミュート中" : "ミュートなし")",
                "Volume \(volume) dB · \(mute == .muted ? "Muted" : "Not muted")"
            )
        } else {
            volumeLine = l.pick("音量 不明", "Volume unknown")
        }
        connectionLine = l.pick("接続: ", "Connection: ") + Self.describe(status.readiness, language: l)
        sliderRange = VolumeSlider.range(cap: status.cap)
        sliderPosition = ready ? status.volume.map { VolumeSlider.position(of: $0, cap: status.cap) } : nil
        valueLabel = ready ? volume.map { "\($0) dB" } ?? Self.unknownTitle : Self.unknownTitle
        isMuted = status.mute == .muted
        exceedsCap = status.exceedsCap
        capLine = l.pick("上限 \(status.cap.decibels) dB", "Limit \(status.cap.decibels) dB")
            + (status.exceedsCap
                ? l.pick(
                    "（今の音量は上限を超えています。上げる・ミュート解除はできません）",
                    " (the current volume is above the limit; raising and unmuting are blocked)"
                )
                : "")
    }

    private init(title: String, symbol: Symbol, volumeLine: String, connectionLine: String, capLine: String) {
        self.title = title
        self.symbol = symbol
        self.volumeLine = volumeLine
        self.connectionLine = connectionLine
        self.capLine = capLine
        canOperate = false
        sliderRange = VolumeSlider.range(cap: .default)
        sliderPosition = nil
        valueLabel = Self.unknownTitle
        isMuted = false
        exceedsCap = false
    }

    /// Core Audio に本体が見つからず、接続先が決まらない。
    public static let deviceNotFound = deviceNotFound(language: .japanese)

    public static func deviceNotFound(language: UILanguage) -> StatusPresentation {
        StatusPresentation(
            title: unknownTitle, symbol: .warning, volumeLine: language.pick("音量 不明", "Volume unknown"),
            connectionLine: language.pick("接続: 本体が見つかりません", "Connection: Device not found"), capLine: ""
        )
    }

    private static let unknownTitle = "--"

    private static func number(_ volume: MainVolume) -> String {
        switch volume {
        case .decibels(let db): "\(db)"
        case .negativeInfinity: "-∞"
        }
    }

    static func describe(_ readiness: Readiness, language l: UILanguage = .japanese) -> String {
        guard case .notReady(let problem) = readiness else { return l.pick("準備完了", "Ready") }
        return switch problem {
        case .asleep: l.pick("スリープ中", "Asleep")
        case .needsPassword: l.pick("パスワードが必要", "Password required")
        case .connecting: l.pick("接続中", "Connecting")
        case .stale: l.pick("受信が途絶えた", "No data received")
        case .syncing: l.pick("初期値を受信中", "Receiving initial values")
        case .invalidResponse: l.pick("解読できない値を受信", "Received an unreadable value")
        case .incompatible(let detail): l.pick("対応外（\(detail)）", "Unsupported (\(detail))")
        }
    }
}
