import MOTUProtocol
import Testing
@testable import MOTUControl

/// CLI（ソケット）の 1 行の依頼と 1 行の返事（設計書 §7.4）。
@Suite("CLI の依頼と返事")
struct ControlLineTests {
    // MARK: - 依頼

    @Test("決まった形の依頼を受け付ける")
    func accepts() {
        let cases: [(String, ControlLine.Request)] = [
            ("status", .status),
            ("get", .status),
            ("up", .commands([.up])),
            ("up 1", .commands([.up])),
            ("down", .commands([.down])),
            ("down 3", .commands([.down, .down, .down])),
            ("mute", .commands([.mute])),
            ("unmute", .commands([.unmute])),
            ("toggle-mute", .commands([.toggleMute])),
        ]
        for (line, request) in cases {
            #expect(ControlLine.parse(line) == .success(request), "\(line)")
        }
    }

    @Test("上げるのは 1 段だけ、下げるのは 1〜3 段")
    func stepLimits() {
        for line in ["up 2", "up 0", "down 0", "down 4", "down 10", "down -1", "down +1", "down 01", "down 1.0"] {
            #expect(ControlLine.parse(line) == .failure(.invalidSteps), "\(line)")
        }
    }

    @Test("ほかの形は受け付けない")
    func rejectsShape() {
        for line in ["", " ", "UP", "Up 1", "up  1", " up", "up ", "up\t1", "mute 1", "status now", "set -30", "volume up", "down 1 2"] {
            let result = ControlLine.parse(line)
            #expect(result == .failure(.unknownCommand) || result == .failure(.invalidSteps), "\(line)")
            if case .success = result { Issue.record("\(line) を受け付けた") }
        }
    }

    @Test("長すぎる行と ASCII 以外は、中身を見ずに断る")
    func rejectsLongOrNonASCII() {
        #expect(ControlLine.parse(String(repeating: "a", count: ControlLine.maxLength + 1)) == .failure(.tooLong))
        #expect(ControlLine.parse("ｕｐ") == .failure(.unknownCommand))
        #expect(ControlLine.parse("down ３") == .failure(.unknownCommand))
        #expect(ControlLine.parse("up\u{0}") == .failure(.unknownCommand))
    }

    // MARK: - 返事

    private static func status(
        _ readiness: Readiness = .ready, volume: MainVolume? = .decibels(-46), mute: MuteState? = .unmuted
    ) -> ControllerStatus {
        ControllerStatus(readiness: readiness, volume: volume, mute: mute, cap: .default)
    }

    @Test("状態：準備完了なら値を返す")
    func statusReady() {
        #expect(ControlLine.reply(status: Self.status()) == "ok -46 dB muted=false")
        #expect(ControlLine.reply(status: Self.status(volume: .negativeInfinity, mute: .muted)) == "ok -inf dB muted=true")
    }

    @Test("状態：準備完了でなければ値を返さず、理由を返す")
    func statusNotReady() {
        #expect(ControlLine.reply(status: Self.status(.notReady(.needsPassword))) == "error not-ready パスワードが必要")
        #expect(ControlLine.reply(status: nil) == "error not-ready 本体が見つかりません")
    }

    @Test("操作：反映したら、反映した値で返す（状態の知らせが遅れていても）")
    func appliedUsesConfirmedValue() {
        let volume = RequestOutcome.applied(.mainVolume(from: .decibels(-46), to: .decibels(-47)))
        #expect(ControlLine.reply(outcome: volume, status: Self.status()) == "ok -47 dB muted=false")
        let mute = RequestOutcome.applied(.mute(from: .unmuted, to: .muted))
        #expect(ControlLine.reply(outcome: mute, status: Self.status()) == "ok -46 dB muted=true")
    }

    @Test("操作：反映しなかったら、種類と理由を返す")
    func notApplied() {
        let cases: [(RequestOutcome, String)] = [
            (.refused(.notReady), "error refused 準備中のため操作できません"),
            (.refused(.plan(.wouldExceedCap(target: .decibels(-39), cap: .default))), "error refused 上限 -40 dB を超えるため上げられません"),
            (.dropped(.stale), "error dropped 時間がたちすぎたため実行しませんでした"),
            (.superseded(.decibels(-50)), "error superseded ノブなどの操作と重なりました。今の音量は -50 dB です"),
            (.unconfirmed, "error unconfirmed 反映を確かめられませんでした（送り直さず、状態を読み直します）"),
        ]
        for (outcome, text) in cases {
            #expect(ControlLine.reply(outcome: outcome, status: Self.status()) == text)
        }
    }

    @Test("断った依頼には、理由を返す")
    func rejection() {
        #expect(ControlLine.reply(rejection: .unknownCommand) == "error invalid-request 形が違います（status・get・up・down N・mute・unmute・toggle-mute）")
        #expect(ControlLine.reply(rejection: .invalidSteps) == "error invalid-request 段数が違います（上げるのは 1、下げるのは 1〜3）")
        #expect(ControlLine.reply(rejection: .tooLong) == "error invalid-request 長すぎます")
    }

    @Test("返事は 1 行（改行を含まない）")
    func singleLine() {
        let replies = [
            ControlLine.reply(status: Self.status()),
            ControlLine.reply(status: Self.status(.notReady(.incompatible("A\nB")))),
            ControlLine.reply(rejection: .unknownCommand),
        ]
        for reply in replies { #expect(!reply.contains("\n")) }
    }

    @Test("返事から制御文字を除き、長さを切り詰める（本体由来の文字列が混ざるため。M2）")
    func sanitizesReply() {
        let hostile = "X\u{1B}[2J\u{202E}Y\u{7F}" + String(repeating: "z", count: 500)
        let reply = ControlLine.reply(status: Self.status(.notReady(.incompatible(hostile))))
        #expect(!reply.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format })
        #expect(reply.hasPrefix("error not-ready 対応外（X [2J Y "))
        #expect(reply.count <= ControlLine.maxReplyLength)
    }
}
