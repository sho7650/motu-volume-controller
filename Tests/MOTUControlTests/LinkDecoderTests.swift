import MOTUProtocol
import Testing
@testable import MOTUControl

/// 1 本の接続の受信を、中核へ渡す出来事と認証の依頼に分ける。
@Suite("接続の受信の解読")
struct LinkDecoderTests {
    private static func bytes(_ id: UInt16, _ index: UInt16, _ value: [UInt8]) -> [UInt8] {
        [UInt8(id >> 8), UInt8(id & 0xFF), UInt8(index >> 8), UInt8(index & 0xFF)] + value
    }

    private static let pem = "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----\n"
    private static let publicKey = bytes(ParameterID.proxyMessage, 6, Array(pem.utf8))
    private static let authRequest = bytes(ParameterID.proxyMessage, 0, Array("UL5L000000".utf8))
    private static let volume = bytes(ParameterID.mainTrim, 0, [45])
    private static let meter = bytes(ParameterID.meters, 0, [1, 2, 3])

    @Test("最初の機器データで connected を出し、そのフレームも渡す")
    func firstDeviceFrameConnects() {
        var decoder = LinkDecoder(hasPassword: false)
        #expect(decoder.receive(Self.volume) == [
            .event(.connected),
            .event(.frame(Frame(id: ParameterID.mainTrim, index: 0, value: [45]))),
        ])
        #expect(decoder.receive(Self.meter) == [.event(.frame(Frame(id: ParameterID.meters, index: 0, value: [1, 2, 3])))])
    }

    @Test("公開鍵のあとの認証要求に 1 回だけ応答を求める")
    func authenticatesOnce() {
        var decoder = LinkDecoder(hasPassword: true)
        #expect(decoder.receive(Self.publicKey).isEmpty)
        #expect(decoder.receive(Self.authRequest) == [.authenticate(publicKeyPEM: Self.pem)])
        // 2 回目の認証要求はパスワードの不一致とみなし、再試行しない
        #expect(decoder.receive(Self.authRequest) == [.event(.authFailed)])
    }

    @Test("パスワードがないときの認証要求は authFailed")
    func authRequestWithoutPassword() {
        var decoder = LinkDecoder(hasPassword: false)
        #expect(decoder.receive(Self.publicKey).isEmpty)
        #expect(decoder.receive(Self.authRequest) == [.event(.authFailed)])
    }

    @Test("公開鍵より先の認証要求は authFailed（応答を作れない）")
    func authRequestBeforeKey() {
        var decoder = LinkDecoder(hasPassword: true)
        #expect(decoder.receive(Self.authRequest) == [.event(.authFailed)])
    }

    @Test("authFailed のあとは何も渡さない")
    func silentAfterAuthFailure() {
        var decoder = LinkDecoder(hasPassword: false)
        _ = decoder.receive(Self.authRequest)
        #expect(decoder.receive(Self.volume).isEmpty)
        #expect(decoder.receive(Self.publicKey).isEmpty)
    }

    @Test("proxyStatus 0 は deviceGone、それ以外は渡さない")
    func proxyStatus() {
        var decoder = LinkDecoder(hasPassword: false)
        #expect(decoder.receive(Self.bytes(ParameterID.proxyStatus, 0, [2])).isEmpty)
        #expect(decoder.receive(Self.bytes(ParameterID.proxyStatus, 0, [0])) == [.event(.deviceGone)])
        #expect(decoder.receive(Self.bytes(ParameterID.proxyStatus, 0, [])).isEmpty)
    }

    @Test("短すぎるデータは機器の値として扱わない")
    func ignoresTooShort() {
        var decoder = LinkDecoder(hasPassword: false)
        #expect(decoder.receive([0x13, 0x93, 0x00]).isEmpty)
        #expect(decoder.receive([]).isEmpty)
    }

    @Test("ほかのプロキシメッセージは渡さない")
    func ignoresOtherProxyMessages() {
        var decoder = LinkDecoder(hasPassword: true)
        #expect(decoder.receive(Self.bytes(ParameterID.proxyMessage, 2, [1])).isEmpty)
        #expect(decoder.receive(Self.bytes(ParameterID.proxyMessage, 9, [])).isEmpty)
    }
}
