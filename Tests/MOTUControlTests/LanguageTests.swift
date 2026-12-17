import MOTUProtocol
import Testing
@testable import MOTUControl

/// システムの言語に合わせた文言（日本語・英語）。
@Suite("言語")
struct LanguageTests {
    @Test("システムの言語の先頭が日本語なら日本語、それ以外は英語")
    func preferred() {
        #expect(UILanguage.preferred(["ja-JP", "en-US"]) == .japanese)
        #expect(UILanguage.preferred(["ja"]) == .japanese)
        #expect(UILanguage.preferred(["en-JP", "ja-JP"]) == .english)
        #expect(UILanguage.preferred(["fr-FR"]) == .english)
        #expect(UILanguage.preferred([]) == .english)
    }

    private static func status(
        _ readiness: Readiness = .ready, volume: MainVolume? = .decibels(-56), mute: MuteState? = .unmuted
    ) -> ControllerStatus {
        ControllerStatus(readiness: readiness, volume: volume, mute: mute, cap: .default)
    }

    @Test("状態の表示（英語）")
    func presentationEnglish() {
        let view = StatusPresentation(Self.status(), language: .english)
        #expect(view.volumeLine == "Volume -56 dB · Not muted")
        #expect(view.connectionLine == "Connection: Ready")
        #expect(view.capLine == "Limit -40 dB")
        let muted = StatusPresentation(Self.status(mute: .muted), language: .english)
        #expect(muted.volumeLine == "Volume -56 dB · Muted")
        let loud = StatusPresentation(Self.status(volume: .decibels(-30)), language: .english)
        #expect(loud.capLine == "Limit -40 dB (the current volume is above the limit; raising and unmuting are blocked)")
        let waiting = StatusPresentation(Self.status(.notReady(.needsPassword), volume: nil, mute: nil), language: .english)
        #expect(waiting.connectionLine == "Connection: Password required")
        #expect(waiting.volumeLine == "Volume unknown")
        #expect(StatusPresentation.deviceNotFound(language: .english).connectionLine == "Connection: Device not found")
    }

    @Test("準備状態の理由（英語）はすべて訳がある")
    func readinessEnglish() {
        let cases: [(ReadinessProblem, String)] = [
            (.asleep, "Asleep"), (.needsPassword, "Password required"), (.connecting(.writer), "Connecting"),
            (.stale(.observer), "No data received"), (.syncing, "Receiving initial values"),
            (.invalidResponse, "Received an unreadable value"), (.incompatible("X"), "Unsupported (X)"),
        ]
        for (problem, text) in cases {
            #expect(StatusPresentation.describe(.notReady(problem), language: .english) == text)
        }
    }

    @Test("操作の知らせ（英語）")
    func outcomeEnglish() {
        #expect(OutcomeText.note(for: .applied(.mute(from: .unmuted, to: .muted)), language: .english) == nil)
        let cases: [(RequestOutcome, String)] = [
            (.refused(.notReady), "Not ready yet"),
            (.refused(.queueFull), "Too many requests; refused"),
            (.refused(.rateLimited), "Raising too fast; refused"),
            (.refused(.externalActivity), "The volume was just changed elsewhere. Wait a moment and try again"),
            (.refused(.plan(.alreadyMinimum)), "Already at the minimum"),
            (.refused(.plan(.alreadyMaximum)), "Already at the maximum"),
            (.refused(.plan(.invalidCurrent)), "The current value is invalid"),
            (.refused(.plan(.noChange)), "Already in that state"),
            (.refused(.plan(.wouldExceedCap(target: .decibels(-39), cap: .default))), "Can't raise above the limit of -40 dB"),
            (.refused(.plan(.volumeAboveCap(current: .decibels(-30), cap: .default))), "Can't unmute: the volume is above the limit of -40 dB"),
            (.superseded(.decibels(-50)), "Overlapped with another change. The volume is now -50 dB"),
            (.dropped(.stale), "Not run because too much time had passed"),
            (.dropped(.stateLost), "Not run because the connection changed"),
            (.dropped(.externalChange), "Not run because it overlapped with another change"),
            (.unconfirmed, "Couldn't confirm the change (not resent; reading the state again)"),
        ]
        for (outcome, text) in cases {
            #expect(OutcomeText.note(for: outcome, language: .english) == text, "\(outcome)")
        }
    }

    @Test("CLI の返事（英語）。ok・error と種類は言語によらない")
    func controlLineEnglish() {
        #expect(ControlLine.reply(status: Self.status(), language: .english) == "ok -56 dB muted=false")
        #expect(ControlLine.reply(status: nil, language: .english) == "error not-ready Device not found")
        #expect(ControlLine.reply(outcome: .refused(.notReady), status: nil, language: .english) == "error refused Not ready yet")
        #expect(ControlLine.reply(rejection: .invalidSteps, language: .english) == "error invalid-request Wrong number of steps (up: 1, down: 1-3)")
        #expect(ControlLine.reply(rejection: .unknownCommand, language: .english) == "error invalid-request Unknown request (status, get, up, down N, mute, unmute, toggle-mute)")
        #expect(ControlLine.reply(rejection: .tooLong, language: .english) == "error invalid-request Too long")
    }
}
