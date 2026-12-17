import MOTUProtocol
import Testing
@testable import MOTUControl

/// 操作の結果を、メニューに出す短い知らせにする。
@Suite("操作の結果の知らせ")
struct OutcomeTextTests {
    @Test("反映したら知らせない")
    func appliedIsSilent() {
        #expect(OutcomeText.note(for: .applied(.mute(from: .unmuted, to: .muted))) == nil)
        #expect(OutcomeText.note(for: .applied(.mainVolume(from: .decibels(-50), to: .decibels(-49)))) == nil)
    }

    @Test("上限に関わる断りは上限の値を出す")
    func capRefusals() throws {
        let cap = try VolumeCap(decibels: -40)
        #expect(OutcomeText.note(for: .refused(.plan(.wouldExceedCap(target: .decibels(-39), cap: cap))))
            == "上限 -40 dB を超えるため上げられません")
        #expect(OutcomeText.note(for: .refused(.plan(.volumeAboveCap(current: .decibels(-30), cap: cap))))
            == "今の音量が上限 -40 dB を超えているため、ミュートを解除できません")
    }

    @Test("ほかの結果もすべて知らせる")
    func everyOutcomeHasText() {
        let outcomes: [RequestOutcome] = [
            .superseded(.decibels(-52)),
            .refused(.notReady), .refused(.queueFull), .refused(.rateLimited), .refused(.externalActivity),
            .refused(.plan(.alreadyMinimum)), .refused(.plan(.alreadyMaximum)),
            .refused(.plan(.invalidCurrent)), .refused(.plan(.noChange)),
            .dropped(.stale), .dropped(.stateLost), .dropped(.externalChange),
            .unconfirmed,
        ]
        let notes = outcomes.map { OutcomeText.note(for: $0) }
        #expect(notes.allSatisfy { $0?.isEmpty == false })
        #expect(Set(notes).count == outcomes.count)
        #expect(OutcomeText.note(for: .superseded(.decibels(-52))) == "ノブなどの操作と重なりました。今の音量は -52 dB です")
        #expect(OutcomeText.note(for: .unconfirmed) == "反映を確かめられませんでした（送り直さず、状態を読み直します）")
    }
}
