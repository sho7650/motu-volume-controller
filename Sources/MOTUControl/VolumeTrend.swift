import MOTUProtocol

/// 音量が変わった向き。メニューバーのアイコンで ↑↓ を一瞬出すのに使う。
public enum VolumeTrend: Equatable, Sendable {
    case rising
    case falling

    /// 前の値と今の値から向きを決める。変わっていない、またはどちらかが不明なら nil
    /// （起動・つなぎ直しで最初の値を受け取ったときは出さない）。
    public static func between(_ previous: MainVolume?, _ current: MainVolume?) -> VolumeTrend? {
        guard let previous, let current else { return nil }
        let before = level(previous), after = level(current)
        if after > before { return .rising }
        if after < before { return .falling }
        return nil
    }

    /// -∞ は -99 dB より小さい値として扱う。
    private static func level(_ volume: MainVolume) -> Int {
        switch volume {
        case .decibels(let db): db
        case .negativeInfinity: Int.min
        }
    }
}
