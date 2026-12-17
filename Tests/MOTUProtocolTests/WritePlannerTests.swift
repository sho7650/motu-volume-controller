import Testing
@testable import MOTUProtocol

@Suite("書き込みの計画（上限・ミュート規則）")
struct WritePlannerTests {
    private let cap = try! VolumeCap(decibels: -40)

    private func plan(_ command: VolumeCommand, _ volume: MainVolume, _ mute: MuteState = .unmuted)
        -> Result<DeviceWriteMessage, PlanRefusal>
    {
        WritePlanner.plan(command, volume: volume, mute: mute, cap: cap)
    }

    @Test("上限の範囲は -99〜0 dB")
    func capRange() throws {
        #expect(try VolumeCap(decibels: 0).decibels == 0)
        #expect(try VolumeCap(decibels: -99).decibels == -99)
        #expect(throws: VolumeCapError.outOfRange(1)) { try VolumeCap(decibels: 1) }
        #expect(throws: VolumeCapError.outOfRange(-100)) { try VolumeCap(decibels: -100) }
        #expect(VolumeCap.default.decibels == -40)
    }

    @Test("下げる: raw を 1 増やす")
    func down() throws {
        let message = try plan(.down, .decibels(-45)).get()
        #expect(message.change == .mainVolume(from: .decibels(-45), to: .decibels(-46)))
        #expect(message.bytes == [0x13, 0x93, 0x00, 0x00, 0x00, 0x01, 46])
    }

    @Test("下げる: -99 dB の次は -∞、-∞ からは下げられない")
    func downBoundary() throws {
        #expect(try plan(.down, .decibels(-99)).get().change == .mainVolume(from: .decibels(-99), to: .negativeInfinity))
        #expect(plan(.down, .negativeInfinity) == .failure(.alreadyMinimum))
    }

    @Test("下げる: 上限を超えていても下げられる")
    func downAboveCap() throws {
        #expect(try plan(.down, .decibels(-30)).get().change == .mainVolume(from: .decibels(-30), to: .decibels(-31)))
    }

    @Test("上げる: raw を 1 減らす")
    func up() throws {
        let message = try plan(.up, .decibels(-45)).get()
        #expect(message.change == .mainVolume(from: .decibels(-45), to: .decibels(-44)))
        #expect(message.bytes == [0x13, 0x93, 0x00, 0x00, 0x00, 0x01, 44])
    }

    @Test("上げる: 目標が上限ちょうどまでは許し、超えるなら断る")
    func upCap() throws {
        #expect(try plan(.up, .decibels(-41)).get().change == .mainVolume(from: .decibels(-41), to: .decibels(-40)))
        #expect(plan(.up, .decibels(-40)) == .failure(.wouldExceedCap(target: .decibels(-39), cap: cap)))
        #expect(plan(.up, .decibels(-20)) == .failure(.wouldExceedCap(target: .decibels(-19), cap: cap)))
    }

    @Test("上げる: -∞ からは -99 dB")
    func upFromSilence() throws {
        #expect(try plan(.up, .negativeInfinity).get().change == .mainVolume(from: .negativeInfinity, to: .decibels(-99)))
    }

    @Test("上げる: 0 dB 以上には作れない")
    func upAtMaximum() throws {
        let loudCap = try VolumeCap(decibels: 0)
        #expect(WritePlanner.plan(.up, volume: .decibels(0), mute: .unmuted, cap: loudCap) == .failure(.alreadyMaximum))
    }

    @Test("上げる: ミュート中でもミュートは解除しない（音量だけ変える）")
    func upWhileMuted() throws {
        let message = try plan(.up, .decibels(-50), .muted).get()
        #expect(message.change == .mainVolume(from: .decibels(-50), to: .decibels(-49)))
    }

    @Test("ミュート: 1 を書く。すでにミュートなら何もしない")
    func mute() throws {
        let message = try plan(.mute, .decibels(-50)).get()
        #expect(message.change == .mute(from: .unmuted, to: .muted))
        #expect(message.bytes == [0x13, 0x9B, 0x00, 0x00, 0x00, 0x01, 1])
        #expect(plan(.mute, .decibels(-50), .muted) == .failure(.noChange))
    }

    @Test("ミュート解除: 音量が上限以下なら 0 を書く")
    func unmute() throws {
        let message = try plan(.unmute, .decibels(-40), .muted).get()
        #expect(message.change == .mute(from: .muted, to: .unmuted))
        #expect(message.bytes == [0x13, 0x9B, 0x00, 0x00, 0x00, 0x01, 0])
        #expect(plan(.unmute, .decibels(-50), .unmuted) == .failure(.noChange))
    }

    @Test("ミュート解除: 音量が上限を超えていたら断る")
    func unmuteAboveCap() throws {
        #expect(plan(.unmute, .decibels(-39), .muted) == .failure(.volumeAboveCap(current: .decibels(-39), cap: cap)))
    }

    @Test("ミュートの切り替えは現在の状態から決まる")
    func toggle() throws {
        #expect(try plan(.toggleMute, .decibels(-50), .unmuted).get().change == .mute(from: .unmuted, to: .muted))
        #expect(try plan(.toggleMute, .decibels(-50), .muted).get().change == .mute(from: .muted, to: .unmuted))
        #expect(plan(.toggleMute, .decibels(-30), .muted) == .failure(.volumeAboveCap(current: .decibels(-30), cap: cap)))
    }

    @Test("範囲外の現在値では何も作らない")
    func invalidCurrent() {
        #expect(plan(.down, .decibels(5)) == .failure(.invalidCurrent))
        #expect(plan(.up, .decibels(-120)) == .failure(.invalidCurrent))
    }
}
