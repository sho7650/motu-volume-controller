import MOTUProtocol
import Testing
@testable import MOTUControl

/// `motuvol://` の URL を、トークンを確かめてから依頼の並びにする。決まった形以外はすべて拒否する。
@Suite("URL スキームの解釈")
struct ControlURLTests {
    private static let token = ControlToken(hex: "0123456789abcdef0123456789abcdef")!
    private static let t = "token=0123456789abcdef0123456789abcdef"

    private static func parse(_ url: String, token: ControlToken? = token) -> Result<[VolumeCommand], ControlURL.Rejection> {
        ControlURL.commands(from: url, token: token)
    }

    @Test("5 種類の操作")
    func validActions() {
        #expect(Self.parse("motuvol://volume/up?\(Self.t)") == .success([.up]))
        #expect(Self.parse("motuvol://volume/down?\(Self.t)") == .success([.down]))
        #expect(Self.parse("motuvol://mute/on?\(Self.t)") == .success([.mute]))
        #expect(Self.parse("motuvol://mute/off?\(Self.t)") == .success([.unmute]))
        #expect(Self.parse("motuvol://mute/toggle?\(Self.t)") == .success([.toggleMute]))
    }

    @Test("下げるは 1〜3 段、上げるは 1 段だけ")
    func steps() {
        #expect(Self.parse("motuvol://volume/down?steps=3&\(Self.t)") == .success([.down, .down, .down]))
        #expect(Self.parse("motuvol://volume/down?\(Self.t)&steps=2") == .success([.down, .down]))
        #expect(Self.parse("motuvol://volume/up?steps=1&\(Self.t)") == .success([.up]))
        for bad in ["0", "4", "-1", "+1", "01x", "", "１", "99999999999999999999"] {
            #expect(Self.parse("motuvol://volume/down?steps=\(bad)&\(Self.t)") == .failure(.invalidSteps), "\(bad)")
        }
        #expect(Self.parse("motuvol://volume/up?steps=2&\(Self.t)") == .failure(.invalidSteps))
    }

    @Test("トークンがない・違う・未設定なら拒否")
    func tokenRequired() {
        #expect(Self.parse("motuvol://volume/up") == .failure(.missingToken))
        #expect(Self.parse("motuvol://volume/up?steps=1") == .failure(.missingToken))
        #expect(Self.parse("motuvol://volume/up?token=0123456789abcdef0123456789abcdee") == .failure(.wrongToken))
        #expect(Self.parse("motuvol://volume/up?token=0123456789ABCDEF0123456789ABCDEF") == .failure(.wrongToken))
        #expect(Self.parse("motuvol://volume/up?token=0123") == .failure(.wrongToken))
        // 正しいトークンの後ろに余分な文字が付いたもの
        #expect(Self.parse("motuvol://volume/up?token=0123456789abcdef0123456789abcdef0") == .failure(.wrongToken))
        #expect(Self.parse("motuvol://volume/up?\(Self.t)", token: nil) == .failure(.noTokenConfigured))
    }

    @Test("決まった形以外は拒否")
    func strictShape() {
        #expect(Self.parse("http://volume/up?\(Self.t)") == .failure(.notControlURL))
        #expect(Self.parse("motuvolx://volume/up?\(Self.t)") == .failure(.notControlURL))
        #expect(Self.parse("motuvol:volume/up?\(Self.t)") == .failure(.notControlURL))
        #expect(Self.parse("motuvol://volume/set?\(Self.t)") == .failure(.unknownAction))
        #expect(Self.parse("motuvol://volume/up/?\(Self.t)") == .failure(.unknownAction))
        #expect(Self.parse("motuvol://volume/up#x?\(Self.t)") == .failure(.unknownAction))
        #expect(Self.parse("motuvol://volume/up?\(Self.t)#x") == .failure(.invalidQuery))
        #expect(Self.parse("motuvol://volume/up?\(Self.t)&\(Self.t)") == .failure(.invalidQuery))
        #expect(Self.parse("motuvol://volume/up?\(Self.t)&db=0") == .failure(.invalidQuery))
        #expect(Self.parse("motuvol://volume/up?\(Self.t)&") == .failure(.invalidQuery))
        #expect(Self.parse("motuvol://volume/up?steps&\(Self.t)") == .failure(.invalidQuery))
        #expect(Self.parse("motuvol://mute/on?steps=1&\(Self.t)") == .failure(.invalidQuery))
    }

    @Test("スキームの大文字小文字は区別しない（macOS が小文字にすることがある）")
    func schemeCaseInsensitive() {
        #expect(Self.parse("MOTUVOL://volume/up?\(Self.t)") == .success([.up]))
    }

    @Test("設定に貼る URL の例は、そのまま解釈できる")
    func examplesRoundTrip() {
        let examples = ControlURL.examples(token: Self.token)
        #expect(examples.count == 5)
        for example in examples {
            #expect((try? Self.parse(example).get()) != nil, "\(example)")
        }
    }
}

@Suite("URL のトークン")
struct ControlTokenTests {
    @Test("作るたびに違う 32 桁の小文字 16 進（128 ビット）")
    func generate() {
        let tokens = (0..<100).map { _ in ControlToken.generate() }
        #expect(Set(tokens.map(\.urlValue)).count == 100)
        for token in tokens {
            #expect(token.urlValue.count == 32)
            #expect(ControlToken(hex: token.urlValue) == token)
        }
    }

    @Test("文字列化しても値を出さない")
    func redacted() {
        let token = ControlToken.generate()
        #expect("\(token)" == "ControlToken(<redacted>)")
        #expect(!String(reflecting: token).contains(token.urlValue))
        // dump や Mirror（デバッガーの表示）でも出さない
        var dumped = ""
        dump(token, to: &dumped)
        #expect(!dumped.contains(token.urlValue))
        #expect(Mirror(reflecting: token).children.isEmpty)
    }

    @Test("Keychain の値から戻せる。壊れた値は拒否")
    func keychainRoundTrip() {
        let token = ControlToken.generate()
        #expect(ControlToken(keychainData: token.keychainData) == token)
        #expect(ControlToken(keychainData: []) == nil)
        #expect(ControlToken(hex: "0123456789ABCDEF0123456789ABCDEF") == nil)
        #expect(ControlToken(hex: "0123456789abcdef0123456789abcde") == nil)
    }
}
