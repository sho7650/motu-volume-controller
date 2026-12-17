import MOTUProtocol
import Testing
@testable import MOTUControl

/// メニューバーとメニューに出す文言。
@Suite("状態の表示")
struct StatusPresentationTests {
    private static func status(
        _ readiness: Readiness = .ready, volume: MainVolume? = .decibels(-56), mute: MuteState? = .unmuted,
        cap: VolumeCap = .default
    ) -> ControllerStatus {
        ControllerStatus(readiness: readiness, volume: volume, mute: mute, cap: cap)
    }

    @Test("準備完了なら音量をそのまま出す")
    func ready() {
        let view = StatusPresentation(Self.status())
        #expect(view.title == "-56")
        #expect(view.symbol == .speaker)
        #expect(view.volumeLine == "音量 -56 dB・ミュートなし")
        #expect(view.connectionLine == "接続: 準備完了")
        #expect(view.capLine == "上限 -40 dB")
        #expect(view.canOperate)
    }

    @Test("ミュート中は記号で分かるようにする")
    func muted() {
        let view = StatusPresentation(Self.status(mute: .muted))
        #expect(view.title == "-56")
        #expect(view.symbol == .muted)
        #expect(view.volumeLine == "音量 -56 dB・ミュート中")
    }

    @Test("-∞ dB")
    func negativeInfinity() {
        let view = StatusPresentation(Self.status(volume: .negativeInfinity))
        #expect(view.title == "-∞")
        #expect(view.volumeLine == "音量 -∞ dB・ミュートなし")
    }

    @Test("準備完了でなければ音量を出さず、理由を出す")
    func notReady() {
        let cases: [(ReadinessProblem, String)] = [
            (.asleep, "スリープ中"),
            (.needsPassword, "パスワードが必要"),
            (.connecting(.observer), "接続中"),
            (.connecting(.writer), "接続中"),
            (.stale(.observer), "受信が途絶えた"),
            (.syncing, "初期値を受信中"),
            (.invalidResponse, "解読できない値を受信"),
            (.incompatible("モデル X"), "対応外（モデル X）"),
        ]
        for (problem, text) in cases {
            let view = StatusPresentation(Self.status(.notReady(problem), volume: nil, mute: nil))
            #expect(view.title == "--", "\(problem)")
            #expect(view.symbol == .warning, "\(problem)")
            #expect(view.volumeLine == "音量 不明", "\(problem)")
            #expect(view.connectionLine == "接続: \(text)", "\(problem)")
            #expect(!view.canOperate, "\(problem)")
        }
    }

    @Test("値はあっても準備完了でなければ、題には出さない（古い値で誤解させない）")
    func notReadyWithValues() {
        let view = StatusPresentation(Self.status(.notReady(.stale(.writer))))
        #expect(view.title == "--")
        #expect(view.volumeLine == "音量 -56 dB・ミュートなし")
    }

    @Test("音量が上限を超えていたら知らせる")
    func exceedsCap() {
        let view = StatusPresentation(Self.status(volume: .decibels(-30)))
        #expect(view.capLine == "上限 -40 dB（今の音量は上限を超えています。上げる・ミュート解除はできません）")
        #expect(view.exceedsCap)
        #expect(!StatusPresentation(Self.status()).exceedsCap)
    }

    @Test("本体が見つからないとき")
    func deviceNotFound() {
        let view = StatusPresentation.deviceNotFound
        #expect(view.title == "--")
        #expect(view.symbol == .warning)
        #expect(view.connectionLine == "接続: 本体が見つかりません")
        #expect(!view.canOperate)
    }

    @Test("スライダーとミュートのスイッチ：範囲は -99 dB から上限まで、位置と値は本体の値")
    func sliderAndSwitch() throws {
        let view = StatusPresentation(Self.status(mute: .muted, cap: try VolumeCap(decibels: -30)))
        #expect(view.sliderRange == -99...(-30))
        #expect(view.sliderPosition == -56)
        #expect(view.valueLabel == "-56 dB")
        #expect(view.isMuted)
    }

    @Test("スライダー：-∞ は左端、上限を超えた値は右端に置き、値はそのまま出す")
    func sliderEdges() {
        let quiet = StatusPresentation(Self.status(volume: .negativeInfinity))
        #expect(quiet.sliderPosition == -99)
        #expect(quiet.valueLabel == "-∞ dB")
        let loud = StatusPresentation(Self.status(volume: .decibels(-30)))
        #expect(loud.sliderPosition == -40)
        #expect(loud.valueLabel == "-30 dB")
        #expect(!loud.isMuted)
    }

    @Test("スライダー：準備完了でなければ位置を持たない")
    func sliderNotReady() {
        let view = StatusPresentation(Self.status(.notReady(.syncing)))
        #expect(view.sliderPosition == nil)
        #expect(view.valueLabel == "--")
        #expect(StatusPresentation.deviceNotFound.sliderPosition == nil)
        #expect(StatusPresentation.deviceNotFound.sliderRange == -99...(-40))
    }
}
