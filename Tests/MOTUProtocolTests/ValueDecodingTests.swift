import Testing
@testable import MOTUProtocol

@Suite("Main Out 音量（kMainTrim）の解読")
struct MainVolumeTests {
    @Test("raw 0 は 0 dB")
    func zeroIsZeroDB() throws {
        #expect(try MainVolume.decode([0]) == .decibels(0))
    }

    @Test("raw N は -N dB", arguments: [(1, -1), (30, -30), (40, -40), (99, -99)])
    func rawIsNegativeDB(raw: Int, db: Int) throws {
        #expect(try MainVolume.decode([UInt8(raw)]) == .decibels(db))
    }

    @Test("raw 100 は -∞")
    func hundredIsNegativeInfinity() throws {
        #expect(try MainVolume.decode([100]) == .negativeInfinity)
    }

    @Test("101 以上は範囲外として拒否", arguments: [101, 128, 255])
    func rejectsOutOfRange(raw: Int) {
        #expect(throws: ValueDecodeError.outOfRange(raw)) {
            try MainVolume.decode([UInt8(raw)])
        }
    }

    @Test("長さが 1 バイト以外は拒否", arguments: [0, 2, 4])
    func rejectsWrongLength(length: Int) {
        #expect(throws: ValueDecodeError.wrongLength(expected: 1, actual: length)) {
            try MainVolume.decode([UInt8](repeating: 0x28, count: length))
        }
    }

    @Test("表示文字列")
    func displayText() {
        #expect(MainVolume.decibels(-32).displayText == "-32 dB")
        #expect(MainVolume.decibels(0).displayText == "0 dB")
        #expect(MainVolume.negativeInfinity.displayText == "-∞ dB")
    }
}

@Suite("Mute（kMuteEnable）の解読")
struct MuteStateTests {
    @Test("0 は unmuted、1 は muted")
    func decodesBinary() throws {
        #expect(try MuteState.decode([0]) == .unmuted)
        #expect(try MuteState.decode([1]) == .muted)
    }

    @Test("0/1 以外は拒否", arguments: [2, 255])
    func rejectsOtherValues(raw: Int) {
        #expect(throws: ValueDecodeError.outOfRange(raw)) {
            try MuteState.decode([UInt8(raw)])
        }
    }

    @Test("長さ不正は拒否")
    func rejectsWrongLength() {
        #expect(throws: ValueDecodeError.wrongLength(expected: 1, actual: 0)) {
            try MuteState.decode([])
        }
    }
}

@Suite("その他の値")
struct MiscValueTests {
    @Test("Monitor Group ビットマスク（Int16 BE）をビット番号の集合にする")
    func monitorGroupBits() throws {
        // 0x00C0 = bit 6, 7（Main 1-2）
        #expect(try MonitorGroup.decode([0x00, 0xC0]).bits == [6, 7])
        #expect(try MonitorGroup.decode([0x03, 0xC0]).bits == [6, 7, 8, 9])
    }

    @Test("Monitor Group の長さ不正は拒否")
    func monitorGroupWrongLength() {
        #expect(throws: ValueDecodeError.wrongLength(expected: 2, actual: 1)) {
            try MonitorGroup.decode([0xC0])
        }
    }

    @Test("Int16 BE")
    func int16() throws {
        #expect(try decodeUInt16([0x00, 0x0A]) == 10)
    }

    @Test("NUL 終端の文字列")
    func nulTerminatedString() {
        #expect(decodeString([0x55, 0x4C, 0x00, 0x41]) == "UL")
        #expect(decodeString([0x55, 0x4C]) == "UL")
    }
}

@Suite("プロキシメッセージの解読")
struct ProxyMessageTests {
    @Test("0xFFFE sub 0 は認証要求")
    func authRequest() throws {
        let frame = Frame(id: 0xFFFE, index: 0, value: Array("UL5TEST001".utf8))
        #expect(try ProxyMessage.decode(frame) == .authRequest(serial: "UL5TEST001"))
    }

    @Test("0xFFFE sub 2 はパスワード有効状態")
    func passwordStatus() throws {
        #expect(try ProxyMessage.decode(Frame(id: 0xFFFE, index: 2, value: [1])) == .passwordEnabled(true))
        #expect(try ProxyMessage.decode(Frame(id: 0xFFFE, index: 2, value: [0])) == .passwordEnabled(false))
    }

    @Test("0xFFFE sub 6 は公開鍵（中身は保持しない）")
    func publicKey() throws {
        #expect(try ProxyMessage.decode(Frame(id: 0xFFFE, index: 6, value: [1, 2, 3])) == .publicKey(byteCount: 3))
    }

    @Test("未知の sub はそのまま報告")
    func unknownSub() throws {
        #expect(try ProxyMessage.decode(Frame(id: 0xFFFE, index: 9, value: [1, 2])) == .other(sub: 9, byteCount: 2))
    }

    @Test("0xFFFF はプロキシ状態。0 はデバイス消失")
    func proxyStatus() throws {
        #expect(try ProxyStatus.decode(Frame(id: 0xFFFF, index: 0, value: [0])) == .deviceGone)
        #expect(try ProxyStatus.decode(Frame(id: 0xFFFF, index: 0, value: [1])) == .deviceAvailable(raw: 1))
    }

    @Test("0xFFFE 以外は ProxyMessage として拒否")
    func rejectsNonProxyFrame() {
        #expect(throws: ValueDecodeError.unexpectedID(5011)) {
            try ProxyMessage.decode(Frame(id: 5011, index: 0, value: [0]))
        }
    }
}
