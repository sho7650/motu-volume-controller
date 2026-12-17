import MOTUProtocol

/// メニューのスライダーの規則。スライダーは目標の値を決めるだけで、書き込みは 1 段ずつ中核に依頼する。
///
/// 上限・ミュートの規則・直列・頻度・外部の変化の判定は、すべて中核のまま。ここは目標までの次の 1 段を決め、
/// 断られたら止めるだけ。
public enum VolumeSlider {
    /// 本体の音量の最小値（raw 99）。その下の -∞ は、スライダーでは扱わない。
    public static let minimum = -99

    public static func range(cap: VolumeCap) -> ClosedRange<Int> {
        minimum...cap.decibels
    }

    /// つまみの位置。-∞ は左端、上限を超えた値は右端。
    public static func position(of volume: MainVolume, cap: VolumeCap) -> Int {
        switch volume {
        case .negativeInfinity: minimum
        case .decibels(let db): min(max(db, minimum), cap.decibels)
        }
    }

    /// スライダーの値を 1 dB に丸め、範囲に収める。
    public static func target(_ value: Double, cap: VolumeCap) -> Int {
        let bounds = range(cap: cap)
        guard value.isFinite else { return bounds.lowerBound }
        let rounded = Int(value.rounded())
        return min(max(rounded, bounds.lowerBound), bounds.upperBound)
    }

    /// 今の値から目標へ向かう次の 1 段。着いていれば nil。
    public static func command(from current: MainVolume, to target: Int) -> VolumeCommand? {
        switch current {
        case .negativeInfinity: return .up
        case .decibels(let db):
            if db < target { return .up }
            if db > target { return .down }
            return nil
        }
    }

    /// 目標に着くまで 1 段ずつ依頼する。目標は毎回読み直す（ドラッグ中に変わるため）。
    ///
    /// - Parameters:
    ///   - pauseBeforeUp: 上げる 1 段の前に待つ。中核の頻度の制限（1 秒に 10 段）に当たって止まらないように。
    /// - Returns: 着いたか、目標が取り消されたら nil。止まったときは、止めた結果（断られた・ノブが優先された など）。
    public static func seek(
        from start: MainVolume,
        target: () async -> Int?,
        pauseBeforeUp: () async -> Void,
        request: (VolumeCommand) async -> RequestOutcome,
        isolation: isolated (any Actor)? = #isolation
    ) async -> RequestOutcome? {
        var current = start
        while let goal = await target(), let next = command(from: current, to: goal) {
            if next == .up { await pauseBeforeUp() }
            let outcome = await request(next)
            guard case .applied(.mainVolume(_, let reached)) = outcome else { return outcome }
            current = reached
        }
        return nil
    }
}
