import MOTUProtocol
import Testing
@testable import MOTUControl

/// 実機に触れず、イベント列だけで制御の中核を確かめる。
@Suite("制御の中核（状態・キュー・安全規則）")
struct ControllerCoreTests {
    // MARK: - 補助

    private static func ms(_ value: Int) -> Duration { .milliseconds(value) }

    private static func volumeFrame(_ db: Int) -> Frame {
        Frame(id: ParameterID.mainTrim, index: 0, value: [UInt8(-db)])
    }

    private static func muteFrame(_ muted: Bool) -> Frame {
        Frame(id: ParameterID.muteEnable, index: 0, value: [muted ? 1 : 0])
    }

    private static let meterFrame = Frame(id: ParameterID.meters, index: 0, value: [0, 0])

    /// イベントを順に流し、最後の状態と、途中で出た効果をすべて返す。
    private struct Harness {
        var core: ControllerCore
        var effects: [ControllerEffect] = []
        var now: Duration = .zero

        init(cap: VolumeCap = .default) {
            core = ControllerCore(cap: cap)
        }

        @discardableResult
        mutating func send(_ event: ControllerEvent, at time: Duration? = nil) -> [ControllerEffect] {
            if let time { now = time }
            let transition = core.handle(event, now: now)
            core = transition.core
            effects += transition.effects
            return transition.effects
        }

        mutating func request(_ id: UInt64, _ command: VolumeCommand, at time: Duration? = nil) -> [ControllerEffect] {
            if let time { now = time }
            return send(.request(VolumeRequest(id: RequestID(id), command: command, receivedAt: now)))
        }

        /// 両方の接続を認証済みにし、監視用に初期データを流す。
        static func ready(volume: Int = -45, muted: Bool = false, cap: VolumeCap = .default) -> Harness {
            var harness = Harness(cap: cap)
            harness.send(.link(.observer, .connected))
            harness.send(.link(.writer, .connected))
            for frame in [
                Frame(id: ParameterID.apiVersion, index: 0, value: [0, 10]),
                Frame(id: ParameterID.modelID, index: 0, value: Array("UL5L".utf8) + [0]),
                volumeFrame(volume),
                muteFrame(muted),
            ] {
                harness.send(.link(.observer, .frame(frame)))
            }
            harness.effects = []
            return harness
        }
    }

    private static func transmitted(_ effects: [ControllerEffect]) -> [DeviceWriteMessage.Change] {
        effects.compactMap {
            if case .transmit(let message) = $0 { return message.change }
            return nil
        }
    }

    private static func outcomes(_ effects: [ControllerEffect]) -> [RequestID: RequestOutcome] {
        var result: [RequestID: RequestOutcome] = [:]
        for case .finish(let id, let outcome) in effects { result[id] = outcome }
        return result
    }

    // MARK: - 準備ができるまで

    @Test("初期状態は準備中で、依頼は待たせずに断る")
    func initialRefuses() {
        var harness = Harness()
        #expect(harness.core.status.readiness != .ready)
        let effects = harness.request(1, .down)
        #expect(Self.transmitted(effects).isEmpty)
        #expect(Self.outcomes(effects)[RequestID(1)] == .refused(.notReady))
    }

    @Test("監視用・書き込み用の両方が接続し、音量とミュートと互換性がそろうと準備完了")
    func becomesReady() {
        let harness = Harness.ready()
        #expect(harness.core.status.readiness == .ready)
        #expect(harness.core.status.volume == .decibels(-45))
        #expect(harness.core.status.mute == .unmuted)
    }

    @Test("書き込み用の接続がないと準備完了にならない")
    func writerRequired() {
        var harness = Harness()
        harness.send(.link(.observer, .connected))
        harness.send(.link(.observer, .frame(Frame(id: ParameterID.apiVersion, index: 0, value: [0, 10]))))
        harness.send(.link(.observer, .frame(Frame(id: ParameterID.modelID, index: 0, value: Array("UL5L".utf8)))))
        harness.send(.link(.observer, .frame(Self.volumeFrame(-45))))
        harness.send(.link(.observer, .frame(Self.muteFrame(false))))
        #expect(harness.core.status.readiness == .notReady(.connecting(.writer)))
        #expect(harness.core.status.volume == .decibels(-45))
    }

    @Test("型番が違えば読むだけ（書き込まない）")
    func incompatible() {
        var harness = Harness()
        harness.send(.link(.observer, .connected))
        harness.send(.link(.writer, .connected))
        harness.send(.link(.observer, .frame(Frame(id: ParameterID.apiVersion, index: 0, value: [0, 10]))))
        harness.send(.link(.observer, .frame(Frame(id: ParameterID.modelID, index: 0, value: Array("828M".utf8)))))
        harness.send(.link(.observer, .frame(Self.volumeFrame(-45))))
        harness.send(.link(.observer, .frame(Self.muteFrame(false))))
        guard case .notReady(.incompatible) = harness.core.status.readiness else {
            Issue.record("非互換として扱われていない: \(harness.core.status.readiness)")
            return
        }
        #expect(Self.transmitted(harness.request(1, .down)).isEmpty)
    }

    @Test("接続・初期データの受信だけでは何も送らない")
    func noWriteOnConnect() {
        var harness = Harness.ready()
        harness.send(.link(.observer, .disconnected))
        harness.send(.link(.observer, .connected))
        harness.send(.link(.observer, .frame(Self.volumeFrame(-30))))
        #expect(Self.transmitted(harness.effects).isEmpty)
    }

    // MARK: - 書き込みと確認

    @Test("下げる: 1 回だけ送り、監視用に目標値が届いたら完了")
    func downApplied() {
        var harness = Harness.ready()
        let sent = harness.request(1, .down)
        #expect(Self.transmitted(sent) == [.mainVolume(from: .decibels(-45), to: .decibels(-46))])
        #expect(Self.outcomes(sent).isEmpty)

        let done = harness.send(.link(.observer, .frame(Self.volumeFrame(-46))), at: Self.ms(100))
        #expect(Self.outcomes(done)[RequestID(1)] == .applied(.mainVolume(from: .decibels(-45), to: .decibels(-46))))
        #expect(harness.core.status.volume == .decibels(-46))
    }

    @Test("確認待ちのあいだは次の依頼を送らず、完了後に最新の値から計画する")
    func serialized() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        let second = harness.request(2, .down, at: Self.ms(10))
        #expect(Self.transmitted(second).isEmpty)

        let next = harness.send(.link(.observer, .frame(Self.volumeFrame(-46))), at: Self.ms(50))
        #expect(Self.transmitted(next) == [.mainVolume(from: .decibels(-46), to: .decibels(-47))])
    }

    @Test("確認待ちのあいだに別の値が届いたら（ノブ操作など）、その値を正として再送しない")
    func superseded() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        let effects = harness.send(.link(.observer, .frame(Self.volumeFrame(-42))), at: Self.ms(50))
        #expect(Self.outcomes(effects)[RequestID(1)] == .superseded(.decibels(-42)))
        #expect(Self.transmitted(effects).isEmpty)
        #expect(harness.core.status.volume == .decibels(-42))
    }

    @Test("1 秒以内に確認できなければ再送せず、状態を不明にして監視用をつなぎ直す")
    func unconfirmed() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        _ = harness.request(2, .down, at: Self.ms(10))
        harness.send(.link(.observer, .frame(Self.meterFrame)), at: Self.ms(900))
        harness.send(.link(.writer, .frame(Self.meterFrame)), at: Self.ms(900))
        let effects = harness.send(.tick, at: Self.ms(1_001))
        let outcomes = Self.outcomes(effects)
        #expect(outcomes[RequestID(1)] == .unconfirmed)
        #expect(outcomes[RequestID(2)] == .dropped(.stateLost))
        #expect(effects.contains(.reconnect(.observer)))
        #expect(Self.transmitted(effects).isEmpty)
        #expect(harness.core.status.volume == nil)
        #expect(harness.core.status.readiness != .ready)
    }

    @Test("受け付けから 500 ms を過ぎた依頼は実行しない")
    func staleDropped() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        _ = harness.request(2, .down, at: Self.ms(10))
        harness.send(.link(.writer, .frame(Self.meterFrame)), at: Self.ms(600))
        let effects = harness.send(.link(.observer, .frame(Self.volumeFrame(-46))), at: Self.ms(600))
        #expect(Self.outcomes(effects)[RequestID(2)] == .dropped(.stale))
        #expect(Self.transmitted(effects).isEmpty)
    }

    @Test("キューは確認待ちを除いて 3 件まで")
    func queueLimit() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        for id in 2...4 { _ = harness.request(UInt64(id), .down) }
        let overflow = harness.request(5, .down)
        #expect(Self.outcomes(overflow)[RequestID(5)] == .refused(.queueFull))
    }

    // MARK: - 上限とミュート

    @Test("上限を超える上げる依頼は送らずに断る")
    func capRefusal() {
        var harness = Harness.ready(volume: -40)
        let effects = harness.request(1, .up)
        #expect(Self.transmitted(effects).isEmpty)
        #expect(Self.outcomes(effects)[RequestID(1)] == .refused(.plan(.wouldExceedCap(target: .decibels(-39), cap: .default))))
    }

    @Test("上限の変更は次の計画から効く")
    func capChange() throws {
        var harness = Harness.ready(volume: -41)
        harness.send(.capChanged(try VolumeCap(decibels: -45)))
        let effects = harness.request(1, .up)
        #expect(Self.transmitted(effects).isEmpty)
        #expect(harness.core.status.cap.decibels == -45)
    }

    @Test("上げる依頼は 1 秒あたり 10 dB まで")
    func upRateLimit() {
        var harness = Harness.ready(volume: -60)
        var volume = -60
        for id in 1...10 {
            let time = Self.ms(id * 50)
            _ = harness.request(UInt64(id), .up, at: time)
            volume += 1
            harness.send(.link(.writer, .frame(Self.meterFrame)), at: time)
            harness.send(.link(.observer, .frame(Self.volumeFrame(volume))), at: time)
        }
        let eleventh = harness.request(11, .up, at: Self.ms(560))
        #expect(Self.outcomes(eleventh)[RequestID(11)] == .refused(.rateLimited))
        harness.send(.link(.writer, .frame(Self.meterFrame)), at: Self.ms(1_100))
        harness.send(.link(.observer, .frame(Self.meterFrame)), at: Self.ms(1_100))
        let later = harness.request(12, .up, at: Self.ms(1_100))
        #expect(Self.transmitted(later) == [.mainVolume(from: .decibels(-50), to: .decibels(-49))])
    }

    @Test("ミュート中に上げてもミュートの書き込みはしない")
    func upWhileMuted() {
        var harness = Harness.ready(volume: -50, muted: true)
        let effects = harness.request(1, .up)
        #expect(Self.transmitted(effects) == [.mainVolume(from: .decibels(-50), to: .decibels(-49))])
    }

    @Test("ミュート解除: 確認は監視用に届いたミュートの値で行う")
    func unmuteApplied() {
        var harness = Harness.ready(volume: -50, muted: true)
        let sent = harness.request(1, .unmute)
        #expect(Self.transmitted(sent) == [.mute(from: .muted, to: .unmuted)])
        let done = harness.send(.link(.observer, .frame(Self.muteFrame(false))), at: Self.ms(80))
        #expect(Self.outcomes(done)[RequestID(1)] == .applied(.mute(from: .muted, to: .unmuted)))
    }

    // MARK: - 切断・スリープ・認証

    @Test("監視用が途中で切れたら、確認待ちは未確認、キューは破棄し、つなぎ直しを求める")
    func observerDrop() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        _ = harness.request(2, .down)
        let effects = harness.send(.link(.observer, .disconnected), at: Self.ms(20))
        let outcomes = Self.outcomes(effects)
        #expect(outcomes[RequestID(1)] == .unconfirmed)
        #expect(outcomes[RequestID(2)] == .dropped(.stateLost))
        #expect(effects.contains(.reconnect(.observer)))
        #expect(harness.core.status.volume == nil)
    }

    @Test("受信が 3 秒途絶えた接続はつなぎ直し、その間は書き込まない")
    func liveness() {
        var harness = Harness.ready()
        harness.send(.link(.writer, .frame(Self.meterFrame)), at: Self.ms(2_900))
        let effects = harness.send(.tick, at: Self.ms(3_100))
        #expect(effects.contains(.reconnect(.observer)))
        #expect(!effects.contains(.reconnect(.writer)))
        #expect(Self.transmitted(harness.request(1, .down)).isEmpty)
    }

    @Test("本体が消えたら状態を不明にしてつなぎ直す")
    func deviceGone() {
        var harness = Harness.ready()
        let effects = harness.send(.link(.observer, .deviceGone))
        #expect(effects.contains(.reconnect(.observer)))
        #expect(harness.core.status.volume == nil)
    }

    @Test("スリープ前に全部切り、復帰では接続だけして書き込まない")
    func sleepWake() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        let sleep = harness.send(.willSleep, at: Self.ms(10))
        #expect(sleep.contains(.disconnectAll))
        #expect(Self.outcomes(sleep)[RequestID(1)] == .unconfirmed)
        #expect(harness.core.status.readiness == .notReady(.asleep))

        // スリープ中に届いた切断ではつなぎ直さない
        let drop = harness.send(.link(.observer, .disconnected))
        #expect(!drop.contains(.reconnect(.observer)))

        let wake = harness.send(.didWake, at: Self.ms(5_000))
        #expect(wake == [.connectAll])
        #expect(harness.core.status.volume == nil)
    }

    @Test("認証に失敗したら自動ではつなぎ直さず、パスワードの更新を待つ")
    func authFailure() {
        var harness = Harness()
        let failed = harness.send(.link(.observer, .authFailed))
        #expect(failed.isEmpty)
        #expect(harness.core.status.readiness == .notReady(.needsPassword))
        let dropped = harness.send(.link(.writer, .disconnected))
        #expect(!dropped.contains(.reconnect(.writer)))

        let updated = harness.send(.passwordChanged)
        #expect(updated == [.connectAll])
        #expect(harness.core.status.readiness != .notReady(.needsPassword))
    }

    @Test("パスワード待ちで落ちた接続は閉じさせる（入れ直したときに開き直せるように）")
    func dropWhileNeedingPasswordCloses() {
        var harness = Harness.ready()
        harness.send(.link(.observer, .authFailed))
        let dropped = harness.send(.link(.writer, .disconnected))
        #expect(dropped == [.close(.writer)])
        // 受信の途絶でも同じ
        var silent = Harness.ready()
        silent.send(.link(.observer, .authFailed), at: Self.ms(100))
        let stale = silent.send(.tick, at: Self.ms(3_200))
        #expect(stale == [.close(.writer)])
    }

    @Test("解読できない値が届いたら監視用をつなぎ直す")
    func invalidValue() {
        var harness = Harness.ready()
        let effects = harness.send(.link(.observer, .frame(Frame(id: ParameterID.mainTrim, index: 0, value: [101]))))
        #expect(effects.contains(.reconnect(.observer)))
        #expect(harness.core.status.volume == nil)
    }

    @Test("書き込み用の接続の受信内容は状態に使わない")
    func writerFramesIgnored() {
        var harness = Harness.ready()
        harness.send(.link(.writer, .frame(Self.volumeFrame(-10))))
        #expect(harness.core.status.volume == .decibels(-45))
    }

    // MARK: - レビュー指摘（2026-12-15）への回帰テスト

    @Test("M1: 確認待ちに目標と違う値が届いたら、元の期限まで次を送らず、キューを捨て、新しい依頼も断る")
    func supersededHoldsSlot() {
        var harness = Harness.ready(volume: -41, cap: try! VolumeCap(decibels: -30))
        _ = harness.request(1, .up)
        _ = harness.request(2, .up, at: Self.ms(5))
        // ノブがちょうど目標値を通過 → 1 件目は applied と見なされ、2 件目が送られる
        let second = harness.send(.link(.observer, .frame(Self.volumeFrame(-40))), at: Self.ms(20))
        #expect(Self.transmitted(second) == [.mainVolume(from: .decibels(-40), to: .decibels(-39))])
        _ = harness.request(3, .up, at: Self.ms(30))
        // ノブが下がり続けて -45 → 2 件目は superseded。キューは捨て、送らない
        let knob = harness.send(.link(.observer, .frame(Self.volumeFrame(-45))), at: Self.ms(40))
        #expect(Self.outcomes(knob)[RequestID(2)] == .superseded(.decibels(-45)))
        #expect(Self.outcomes(knob)[RequestID(3)] == .dropped(.externalChange))
        #expect(Self.transmitted(knob).isEmpty)
        // 期限（送信から 1 秒）までは新しい依頼を断る
        let during = harness.request(4, .down, at: Self.ms(500))
        #expect(Self.outcomes(during)[RequestID(4)] == .refused(.externalActivity))
        // 期限を過ぎても再接続はしない（結果は報告済み）
        harness.send(.link(.observer, .frame(Self.meterFrame)), at: Self.ms(1_100))
        harness.send(.link(.writer, .frame(Self.meterFrame)), at: Self.ms(1_100))
        let after = harness.send(.tick, at: Self.ms(1_100))
        #expect(!after.contains(.reconnect(.observer)))
    }

    @Test("M1: 待機中にノブが動いたら、1 秒間は上げる依頼を断る（下げるのは受け付ける）")
    func knobActivityBlocksUp() {
        var harness = Harness.ready(volume: -50)
        harness.send(.link(.observer, .frame(Self.volumeFrame(-49))), at: Self.ms(100))
        let up = harness.request(1, .up, at: Self.ms(200))
        #expect(Self.outcomes(up)[RequestID(1)] == .refused(.externalActivity))
        let down = harness.request(2, .down, at: Self.ms(300))
        #expect(Self.transmitted(down) == [.mainVolume(from: .decibels(-49), to: .decibels(-50))])
        harness.send(.link(.observer, .frame(Self.volumeFrame(-50))), at: Self.ms(350))
        harness.send(.link(.writer, .frame(Self.meterFrame)), at: Self.ms(1_200))
        let later = harness.request(3, .up, at: Self.ms(1_200))
        #expect(Self.transmitted(later) == [.mainVolume(from: .decibels(-50), to: .decibels(-49))])
    }

    @Test("M2: 確認待ちに書き込み用が切れたら、監視用の状態も捨ててつなぎ直す")
    func writerDropDuringFlight() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        let effects = harness.send(.link(.writer, .disconnected), at: Self.ms(20))
        #expect(Self.outcomes(effects)[RequestID(1)] == .unconfirmed)
        #expect(effects.contains(.reconnect(.observer)))
        #expect(effects.contains(.reconnect(.writer)))
        harness.send(.link(.writer, .connected), at: Self.ms(100))
        #expect(harness.core.status.readiness != .ready)
        #expect(harness.core.status.volume == nil)
    }

    @Test("M3: 3 秒を超える沈黙のあとに届いたフレームで接続を生き返らせない")
    func silenceThenFrame() {
        var harness = Harness.ready()
        let frame = harness.send(.link(.observer, .frame(Self.meterFrame)), at: Self.ms(10_000))
        #expect(frame.contains(.reconnect(.observer)))
        let effects = harness.request(1, .down, at: Self.ms(10_001))
        #expect(Self.transmitted(effects).isEmpty)
        #expect(Self.outcomes(effects)[RequestID(1)] == .refused(.notReady))
    }

    @Test("M3: 受信が途絶えた接続は tick を待たずに準備完了から外れる")
    func readinessRequiresFreshness() {
        let harness = Harness.ready()
        let later = harness.core.handle(.link(.writer, .frame(Self.meterFrame)), now: Self.ms(3_500)).core
        #expect(later.status.readiness != .ready)
    }

    @Test("M4: 接続中の監視用に重ねて connected が届いたら、確認待ちとキューを捨てる")
    func duplicateConnected() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        _ = harness.request(2, .down)
        let effects = harness.send(.link(.observer, .connected), at: Self.ms(10))
        #expect(Self.outcomes(effects)[RequestID(1)] == .unconfirmed)
        #expect(Self.outcomes(effects)[RequestID(2)] == .dropped(.stateLost))
        // 初期データの音量が届いても、確認とは見なさず、古い依頼も実行しない
        let burst = harness.send(.link(.observer, .frame(Self.volumeFrame(-46))), at: Self.ms(20))
        #expect(Self.transmitted(burst).isEmpty)
    }

    @Test("M4: 準備完了から外れたら（非互換の値など）キューを捨てる")
    func notReadyDropsQueue() {
        var harness = Harness.ready()
        _ = harness.request(1, .down)
        _ = harness.request(2, .down)
        let effects = harness.send(.link(.observer, .frame(Frame(id: ParameterID.apiVersion, index: 0, value: [0, 11]))), at: Self.ms(10))
        #expect(Self.outcomes(effects)[RequestID(1)] == .unconfirmed)
        #expect(Self.outcomes(effects)[RequestID(2)] == .dropped(.stateLost))
    }

    @Test("L5: パスワード待ちのあいだは復帰でも接続しない。スリープ中のパスワード更新でも接続しない")
    func connectGuards() {
        var harness = Harness()
        harness.send(.link(.observer, .authFailed))
        harness.send(.willSleep)
        let wake = harness.send(.didWake)
        #expect(!wake.contains(.connectAll))
        harness.send(.willSleep)
        let changed = harness.send(.passwordChanged)
        #expect(!changed.contains(.connectAll))
        let wakeAgain = harness.send(.didWake)
        #expect(wakeAgain == [.connectAll])
    }

    @Test("L5: スリープ中に届いた接続の出来事は反映しない")
    func ignoreLinkEventsWhileAsleep() {
        var harness = Harness.ready()
        harness.send(.willSleep)
        harness.send(.link(.observer, .connected))
        harness.send(.link(.observer, .frame(Self.volumeFrame(-30))))
        #expect(harness.core.status.volume == nil)
    }

    @Test("L6: 受け付け時刻が未来の依頼は古い依頼として捨てる")
    func futureReceivedAt() {
        var harness = Harness.ready()
        let effects = harness.send(.request(VolumeRequest(id: RequestID(1), command: .down, receivedAt: Self.ms(5_000))))
        #expect(Self.transmitted(effects).isEmpty)
        #expect(Self.outcomes(effects)[RequestID(1)] == .dropped(.stale))
    }

    @Test("L7: 音量が上限を超えているかを状態で示す")
    func exceedsCapStatus() throws {
        var harness = Harness.ready(volume: -35)
        #expect(harness.core.status.exceedsCap)
        harness.send(.capChanged(try VolumeCap(decibels: -30)))
        #expect(!harness.core.status.exceedsCap)
    }
}
