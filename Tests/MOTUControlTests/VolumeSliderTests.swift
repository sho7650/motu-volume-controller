import MOTUProtocol
import Testing
@testable import MOTUControl

/// メニューのスライダー。目標の値を決めるだけで、書き込みは 1 段ずつ中核に依頼する。
@Suite("音量のスライダー")
struct VolumeSliderTests {
    private static let cap = VolumeCap.default  // -40

    @Test("範囲は -99 dB から上限まで")
    func range() throws {
        #expect(VolumeSlider.range(cap: Self.cap) == -99...(-40))
        #expect(VolumeSlider.range(cap: try VolumeCap(decibels: -20)) == -99...(-20))
    }

    @Test("つまみの位置：-∞ は左端、上限を超えた値は右端")
    func position() {
        #expect(VolumeSlider.position(of: .decibels(-56), cap: Self.cap) == -56)
        #expect(VolumeSlider.position(of: .negativeInfinity, cap: Self.cap) == -99)
        #expect(VolumeSlider.position(of: .decibels(-30), cap: Self.cap) == -40)
    }

    @Test("目標は 1 dB に丸めて、範囲に収める")
    func target() {
        #expect(VolumeSlider.target(-55.6, cap: Self.cap) == -56)
        #expect(VolumeSlider.target(-55.4, cap: Self.cap) == -55)
        #expect(VolumeSlider.target(-10, cap: Self.cap) == -40)
        #expect(VolumeSlider.target(-120, cap: Self.cap) == -99)
    }

    @Test("今の値と目標から、次の 1 段を決める")
    func command() {
        #expect(VolumeSlider.command(from: .decibels(-56), to: -50) == .up)
        #expect(VolumeSlider.command(from: .decibels(-50), to: -56) == .down)
        #expect(VolumeSlider.command(from: .decibels(-50), to: -50) == nil)
        #expect(VolumeSlider.command(from: .negativeInfinity, to: -99) == .up)
    }

    // MARK: - 目標まで近づける

    /// 依頼を受けるたびに 1 段動いたことにする本体の代わり。
    private final class FakeDevice {
        var volume: Int
        var commands: [VolumeCommand] = []
        var pauses = 0
        var refuseAt: Int?
        var onRequest: (Int) -> Void = { _ in }

        init(volume: Int) { self.volume = volume }

        func request(_ command: VolumeCommand) -> RequestOutcome {
            commands.append(command)
            onRequest(commands.count)
            if commands.count == refuseAt { return .refused(.externalActivity) }
            let from = volume
            volume += command == .up ? 1 : -1
            return .applied(.mainVolume(from: .decibels(from), to: .decibels(volume)))
        }
    }

    @Test("下げるときは待たずに 1 段ずつ目標まで下げる")
    func seekDown() async {
        let device = FakeDevice(volume: -50)
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { -53 }, pauseBeforeUp: { device.pauses += 1 },
            request: { device.request($0) }
        )
        #expect(result == nil)
        #expect(device.commands == [.down, .down, .down])
        #expect(device.volume == -53)
        #expect(device.pauses == 0)
    }

    @Test("上げるときは 1 段ごとに間を空ける（中核の頻度の制限に当たらないように）")
    func seekUpPaces() async {
        let device = FakeDevice(volume: -50)
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { -47 }, pauseBeforeUp: { device.pauses += 1 },
            request: { device.request($0) }
        )
        #expect(result == nil)
        #expect(device.commands == [.up, .up, .up])
        #expect(device.pauses == 3)
    }

    @Test("断られたら止め、その結果を返す。残りは依頼しない")
    func seekStopsOnRefusal() async {
        let device = FakeDevice(volume: -50)
        device.refuseAt = 2
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { -45 }, pauseBeforeUp: {}, request: { device.request($0) }
        )
        #expect(result == .refused(.externalActivity))
        #expect(device.commands.count == 2)
    }

    @Test("ノブで目標と違う値になったら止める")
    func seekStopsOnSuperseded() async {
        var count = 0
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { -45 }, pauseBeforeUp: {},
            request: { _ in
                count += 1
                return .superseded(.decibels(-60))
            }
        )
        #expect(result == .superseded(.decibels(-60)))
        #expect(count == 1)
    }

    @Test("途中で目標が変われば、向きを変えて新しい目標へ向かう")
    func seekFollowsTarget() async {
        let device = FakeDevice(volume: -50)
        var goal = -47
        device.onRequest = { count in if count == 2 { goal = -52 } }
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { goal }, pauseBeforeUp: {}, request: { device.request($0) }
        )
        #expect(result == nil)
        #expect(device.commands == [.up, .up, .down, .down, .down, .down])
        #expect(device.volume == -52)
    }

    @Test("目標が取り消されたら止める")
    func seekStopsWhenTargetCleared() async {
        let device = FakeDevice(volume: -50)
        var goal: Int? = -40
        device.onRequest = { count in if count == 1 { goal = nil } }
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { goal }, pauseBeforeUp: {}, request: { device.request($0) }
        )
        #expect(result == nil)
        #expect(device.commands.count == 1)
    }

    @Test("音量以外の確定（ありえない）が返れば、それ以上は依頼しない")
    func seekStopsOnUnexpectedChange() async {
        var count = 0
        let unexpected = RequestOutcome.applied(.mute(from: .unmuted, to: .muted))
        let result = await VolumeSlider.seek(
            from: .decibels(-50), target: { -45 }, pauseBeforeUp: {},
            request: { _ in
                count += 1
                return unexpected
            }
        )
        #expect(result == unexpected)
        #expect(count == 1)
    }
}
