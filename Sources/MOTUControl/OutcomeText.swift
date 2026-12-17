import MOTUProtocol

/// 操作の結果を、メニューに出す短い知らせにする。反映したときは知らせない。
public enum OutcomeText {
    public static func note(for outcome: RequestOutcome, language l: UILanguage = .japanese) -> String? {
        switch outcome {
        case .applied:
            nil
        case .superseded(let volume):
            l.pick(
                "ノブなどの操作と重なりました。今の音量は \(volume.displayText) です",
                "Overlapped with another change. The volume is now \(volume.displayText)"
            )
        case .refused(let refusal):
            describe(refusal, l)
        case .dropped(.stale):
            l.pick("時間がたちすぎたため実行しませんでした", "Not run because too much time had passed")
        case .dropped(.stateLost):
            l.pick("接続の状態が変わったため実行しませんでした", "Not run because the connection changed")
        case .dropped(.externalChange):
            l.pick("ほかの操作と重なったため実行しませんでした", "Not run because it overlapped with another change")
        case .unconfirmed:
            l.pick(
                "反映を確かめられませんでした（送り直さず、状態を読み直します）",
                "Couldn't confirm the change (not resent; reading the state again)"
            )
        }
    }

    private static func describe(_ refusal: Refusal, _ l: UILanguage) -> String {
        switch refusal {
        case .notReady: l.pick("準備中のため操作できません", "Not ready yet")
        case .queueFull: l.pick("操作が多すぎるため断りました", "Too many requests; refused")
        case .rateLimited: l.pick("上げる操作が速すぎるため断りました", "Raising too fast; refused")
        case .externalActivity:
            l.pick(
                "ノブなどの操作の直後です。少し待ってから操作してください",
                "The volume was just changed elsewhere. Wait a moment and try again"
            )
        case .plan(let plan): describe(plan, l)
        }
    }

    private static func describe(_ refusal: PlanRefusal, _ l: UILanguage) -> String {
        switch refusal {
        case .alreadyMinimum: l.pick("これ以上下げられません", "Already at the minimum")
        case .alreadyMaximum: l.pick("これ以上上げられません", "Already at the maximum")
        case .invalidCurrent: l.pick("今の値が不正なため操作できません", "The current value is invalid")
        case .noChange: l.pick("すでにその状態です", "Already in that state")
        case .wouldExceedCap(_, let cap):
            l.pick("上限 \(cap.decibels) dB を超えるため上げられません", "Can't raise above the limit of \(cap.decibels) dB")
        case .volumeAboveCap(_, let cap):
            l.pick(
                "今の音量が上限 \(cap.decibels) dB を超えているため、ミュートを解除できません",
                "Can't unmute: the volume is above the limit of \(cap.decibels) dB"
            )
        }
    }
}
