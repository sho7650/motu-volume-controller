import Testing
@testable import MOTUProtocol

private func frame(_ id: UInt16, _ value: [UInt8], index: UInt16 = 0) -> Frame {
    Frame(id: id, index: index, value: value)
}

private let ready = DeviceSnapshot()
    .applying(frame(ParameterID.apiVersion, [0x00, 0x0A]))
    .applying(frame(ParameterID.modelID, Array("UL5L".utf8) + [0]))
    .applying(frame(ParameterID.mainTrim, [45]))
    .applying(frame(ParameterID.muteEnable, [0]))

@Suite("機器状態スナップショット")
struct DeviceSnapshotTests {
    @Test("初期状態は未完了")
    func emptyIsIncomplete() {
        #expect(!DeviceSnapshot().isComplete)
    }

    @Test("4 項目がそろうと完了")
    func readyIsComplete() {
        #expect(ready.isComplete)
        #expect(ready.mainVolume == .decibels(-45))
        #expect(ready.mute == .unmuted)
        #expect(ready.compatibilityProblem == nil)
    }

    @Test("applying は元の値を変更しない")
    func immutable() {
        let base = DeviceSnapshot()
        _ = base.applying(frame(ParameterID.mainTrim, [10]))
        #expect(base.mainVolume == nil)
    }

    @Test("index 0 以外の kMainTrim は無視")
    func ignoresOtherIndex() {
        let snapshot = DeviceSnapshot().applying(frame(ParameterID.mainTrim, [10], index: 1))
        #expect(snapshot.mainVolume == nil)
    }

    @Test("不正な kMainTrim を受けたら値を捨ててエラーを記録")
    func invalidMainTrimClearsValue() {
        let snapshot = ready.applying(frame(ParameterID.mainTrim, [200]))
        #expect(snapshot.mainVolume == nil)
        #expect(!snapshot.isComplete)
        #expect(!snapshot.decodeErrors.isEmpty)
    }

    @Test("API バージョンやモデルが違えば非互換")
    func incompatible() {
        let otherAPI = ready.applying(frame(ParameterID.apiVersion, [0x00, 0x0B]))
        #expect(otherAPI.compatibilityProblem != nil)
        let otherModel = ready.applying(frame(ParameterID.modelID, Array("828".utf8)))
        #expect(otherModel.compatibilityProblem != nil)
    }
}

@Suite("書き込み前チェック")
struct WritePreflightTests {
    @Test("確認時の値と最新値が同じなら 1 dB 下げるメッセージを返す")
    func passes() throws {
        let message = try WritePreflight.check(snapshot: ready, confirmed: .decibels(-45)).get()
        #expect(message.target == .decibels(-46))
    }

    @Test("確認中に値が変わったら中止")
    func volumeChanged() {
        let changed = ready.applying(frame(ParameterID.mainTrim, [44]))
        #expect(WritePreflight.check(snapshot: changed, confirmed: .decibels(-45))
            == .failure(.volumeChanged(confirmed: .decibels(-45), latest: .decibels(-44))))
    }

    @Test("状態が未完了なら中止")
    func incomplete() {
        let partial = DeviceSnapshot().applying(frame(ParameterID.mainTrim, [45]))
        #expect(WritePreflight.check(snapshot: partial, confirmed: .decibels(-45)) == .failure(.incomplete))
    }

    @Test("解読エラーを一度でも受けたら中止")
    func decodeError() {
        let broken = ready
            .applying(frame(ParameterID.mainTrim, [200]))
            .applying(frame(ParameterID.mainTrim, [45]))
        #expect(WritePreflight.check(snapshot: broken, confirmed: .decibels(-45)) == .failure(.invalidResponse))
    }

    @Test("非互換なら中止")
    func incompatible() {
        let other = ready.applying(frame(ParameterID.apiVersion, [0x00, 0x0B]))
        guard case .failure(.incompatible) = WritePreflight.check(snapshot: other, confirmed: .decibels(-45)) else {
            Issue.record("非互換で中止されない")
            return
        }
    }

    @Test("-∞ では下げられないので中止")
    func atMinimum() {
        let minimum = ready.applying(frame(ParameterID.mainTrim, [100]))
        #expect(WritePreflight.check(snapshot: minimum, confirmed: .negativeInfinity)
            == .failure(.cannotDecrease(.alreadyMinimum)))
    }
}
