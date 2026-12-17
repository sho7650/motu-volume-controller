import MOTUProtocol
import Testing
@testable import MOTUControl

/// セッションの出来事をログの 1 行にする（長時間の検証で、書き込みの有無を後から確かめるため）。
@Suite("セッションのログ")
struct SessionLogTextTests {
    @Test("書き込みは目印つきで、変化を書く")
    func transmitted() {
        let text = SessionNote.transmitted(.mainVolume(from: .decibels(-48), to: .decibels(-49))).logText
        #expect(text.hasPrefix("【書き込み】"))
        #expect(text.contains("-48 dB → -49 dB"))
        let mute = SessionNote.transmitted(.mute(from: .unmuted, to: .muted)).logText
        #expect(mute.contains("ミュート なし → あり"))
    }

    @Test("接続の出来事")
    func connection() {
        #expect(SessionNote.opened(.observer).logText == "observer: 接続を開く")
        #expect(SessionNote.closed(.writer).logText == "writer: 接続を閉じる")
        #expect(SessionNote.waiting(.writer, .seconds(4)).logText == "writer: 4 秒待ってからつなぎ直す")
        #expect(SessionNote.transmitUnavailable.logText.hasPrefix("書き込みの求めを受けたが"))
    }

    @Test("依頼の結果")
    func outcome() {
        #expect(SessionNote.outcome(RequestID(3), .refused(.notReady)).logText == "依頼 #3: 準備中のため操作できません")
        let applied = SessionNote.outcome(RequestID(4), .applied(.mute(from: .muted, to: .unmuted))).logText
        #expect(applied == "依頼 #4: 反映（ミュート あり → なし）")
    }
}
