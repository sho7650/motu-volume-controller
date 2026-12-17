import Testing
@testable import MOTUProtocol

@Suite("Main Out を 1 dB 下げるメッセージ")
struct VolumeDownMessageTests {
    @Test("-45 dB → -46 dB。送信バイトは 13 93 | 00 00 | 00 01 | 2e")
    func minus45() throws {
        let message = try MainVolumeDownMessage(current: .decibels(-45))
        #expect(message.current == .decibels(-45))
        #expect(message.target == .decibels(-46))
        #expect(message.bytes == [0x13, 0x93, 0x00, 0x00, 0x00, 0x01, 0x2E])
    }

    @Test("0 dB → -1 dB")
    func fromZero() throws {
        let message = try MainVolumeDownMessage(current: .decibels(0))
        #expect(message.target == .decibels(-1))
        #expect(message.bytes.last == 0x01)
    }

    @Test("-99 dB → -∞")
    func toNegativeInfinity() throws {
        let message = try MainVolumeDownMessage(current: .decibels(-99))
        #expect(message.target == .negativeInfinity)
        #expect(message.bytes.last == 100)
    }

    @Test("-∞ からはこれ以上下げられない")
    func rejectsNegativeInfinity() {
        #expect(throws: VolumeWriteError.alreadyMinimum) {
            try MainVolumeDownMessage(current: .negativeInfinity)
        }
    }

    @Test("範囲外の現在値は拒否", arguments: [1, 12, -100, -200])
    func rejectsInvalidCurrent(db: Int) {
        #expect(throws: VolumeWriteError.invalidCurrent(db)) {
            try MainVolumeDownMessage(current: .decibels(db))
        }
    }

    @Test("どの現在値でも、送る raw は現在の raw より必ず大きい（= 音量が下がる）")
    func alwaysQuieter() throws {
        for db in -99...0 {
            let current = MainVolume.decibels(db)
            let message = try MainVolumeDownMessage(current: current)
            let targetRaw = try #require(message.bytes.last)
            #expect(targetRaw == (try #require(current.raw)) + 1)
            #expect(try MainVolume.decode([targetRaw]) == message.target)
        }
    }

    @Test("範囲外の dB は raw にしない（大音量側へ丸めない）")
    func rawOutOfRangeIsNil() {
        #expect(MainVolume.decibels(5).raw == nil)
        #expect(MainVolume.decibels(-100).raw == nil)
        #expect(MainVolume.decibels(Int.min).raw == nil)
    }

    @Test("raw との相互変換")
    func rawRoundTrip() throws {
        for raw in UInt8(0)...100 {
            #expect(try MainVolume.decode([raw]).raw == raw)
        }
    }
}
