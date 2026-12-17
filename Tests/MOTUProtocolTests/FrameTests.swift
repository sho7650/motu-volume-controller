import Testing
@testable import MOTUProtocol

@Suite("受信フレームの分解")
struct FrameTests {
    @Test("id と index をビッグエンディアンで読み、残りを値とする")
    func parsesHeaderAndValue() throws {
        let frame = try Frame.parse([0x13, 0x93, 0x00, 0x00, 0x28])
        #expect(frame.id == 5011)
        #expect(frame.index == 0)
        #expect(frame.value == [0x28])
    }

    @Test("値が空のフレームも分解できる")
    func parsesEmptyValue() throws {
        let frame = try Frame.parse([0xFF, 0xFF, 0x00, 0x01])
        #expect(frame.id == 0xFFFF)
        #expect(frame.index == 1)
        #expect(frame.value.isEmpty)
    }

    @Test("4バイト未満はエラー", arguments: [0, 1, 3])
    func rejectsShortFrames(length: Int) {
        let bytes = [UInt8](repeating: 0, count: length)
        #expect(throws: FrameParseError.tooShort(length)) {
            try Frame.parse(bytes)
        }
    }
}
