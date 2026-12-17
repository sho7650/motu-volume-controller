import MOTUProtocol
import Testing
@testable import MOTUControl

/// 音量が変わった向き（メニューバーのアイコンで ↑↓ を一瞬出すため）。ノブ・URL・CLI・メニューのどれで変わっても同じ。
@Suite("音量の変化の向き")
struct VolumeTrendTests {
    @Test("上がった・下がった")
    func direction() {
        #expect(VolumeTrend.between(.decibels(-50), .decibels(-49)) == .rising)
        #expect(VolumeTrend.between(.decibels(-50), .decibels(-56)) == .falling)
        #expect(VolumeTrend.between(.negativeInfinity, .decibels(-99)) == .rising)
        #expect(VolumeTrend.between(.decibels(-99), .negativeInfinity) == .falling)
    }

    @Test("変わっていない・どちらかが不明なら出さない（起動・つなぎ直しの最初の値では出さない）")
    func none() {
        #expect(VolumeTrend.between(.decibels(-50), .decibels(-50)) == nil)
        #expect(VolumeTrend.between(nil, .decibels(-50)) == nil)
        #expect(VolumeTrend.between(.decibels(-50), nil) == nil)
        #expect(VolumeTrend.between(.negativeInfinity, .negativeInfinity) == nil)
    }
}
