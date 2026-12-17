import MOTUProtocol

/// URL・CLI の依頼に付けるトークン（128 ビット、32 桁の小文字 16 進）。ログや画面の文字列化では伏せ字にする。
public struct ControlToken: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private static let hexLength = 32
    let hex: String

    public init?(hex: String) {
        let bytes = Array(hex.utf8)
        guard bytes.count == Self.hexLength, bytes.allSatisfy(Self.isLowerHex) else { return nil }
        self.hex = hex
    }

    /// 暗号学的に安全な乱数（Darwin の SystemRandomNumberGenerator）で作る。
    public static func generate() -> ControlToken {
        var generator = SystemRandomNumberGenerator()
        let digits = Array("0123456789abcdef")
        let hex = String((0..<hexLength).map { _ in digits[Int(generator.next(upperBound: UInt8(16)))] })
        return ControlToken(hex: hex)!
    }

    public var description: String { "ControlToken(<redacted>)" }
    public var debugDescription: String { description }
    /// dump やデバッガーでも値を出さない。
    public var customMirror: Mirror { Mirror(self, children: []) }

    /// TourBox・Stream Deck の設定に貼る URL に入れる値。利用者に見せるとき以外に使わない。
    public var urlValue: String { hex }

    public var keychainData: [UInt8] { Array(hex.utf8) }

    public init?(keychainData: [UInt8]) {
        self.init(hex: String(decoding: keychainData, as: UTF8.self))
    }

    /// 長さに関係なく全体を比べる（一致するまでの時間から推測されないように）。
    func matches(_ candidate: String) -> Bool {
        let expected = Array(hex.utf8)
        let given = Array(candidate.utf8)
        var difference = UInt8(expected.count == given.count ? 0 : 1)
        for index in 0..<expected.count {
            difference |= expected[index] ^ (index < given.count ? given[index] : 0)
        }
        return difference == 0
    }

    private static func isLowerHex(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x61...0x66).contains(byte)
    }
}

/// `motuvol://` の URL を依頼の並びにする（設計書 §7.2）。決まった形以外はすべて拒否する。
///
/// - 受け付ける操作は 5 種類だけ。絶対値の指定は作らない
/// - トークンは必須。違えば何もしない
/// - 下げるは 1〜3 段、上げるは 1 段だけ。1 段ごとに別の依頼にし、判定は中核が 1 件ずつ行う
public enum ControlURL {
    public enum Rejection: Error, Equatable, Sendable {
        case notControlURL
        case unknownAction
        case invalidQuery
        case invalidSteps
        case missingToken
        case wrongToken
        /// トークンをまだ作っていない。
        case noTokenConfigured
    }

    public static let scheme = "motuvol"
    private static let prefix = scheme + "://"
    private static let maxDownSteps = 3

    private static let actions: [String: VolumeCommand] = [
        "volume/up": .up, "volume/down": .down,
        "mute/on": .mute, "mute/off": .unmute, "mute/toggle": .toggleMute,
    ]

    public static func commands(from url: String, token expected: ControlToken?) -> Result<[VolumeCommand], Rejection> {
        guard url.count > prefix.count, url.prefix(prefix.count).lowercased() == prefix else {
            return .failure(.notControlURL)
        }
        let rest = url.dropFirst(prefix.count)
        let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard let command = actions[String(parts[0])] else { return .failure(.unknownAction) }
        let query: [String: String]
        switch parseQuery(parts.count > 1 ? String(parts[1]) : nil) {
        case .success(let parsed): query = parsed
        case .failure(let rejection): return .failure(rejection)
        }
        let isVolume = command == .up || command == .down
        if !isVolume, query["steps"] != nil { return .failure(.invalidQuery) }

        guard let given = query["token"] else { return .failure(.missingToken) }
        guard let expected else { return .failure(.noTokenConfigured) }
        guard expected.matches(given) else { return .failure(.wrongToken) }

        guard isVolume else { return .success([command]) }
        let limit = command == .up ? 1 : maxDownSteps
        guard let steps = parseSteps(query["steps"] ?? "1"), (1...limit).contains(steps) else {
            return .failure(.invalidSteps)
        }
        return .success(Array(repeating: command, count: steps))
    }

    /// TourBox・Stream Deck に設定する URL の例（5 種類）。
    public static func examples(token: ControlToken) -> [String] {
        let tail = "token=\(token.urlValue)"
        return [
            "\(prefix)volume/up?steps=1&\(tail)",
            "\(prefix)volume/down?steps=1&\(tail)",
            "\(prefix)mute/on?\(tail)",
            "\(prefix)mute/off?\(tail)",
            "\(prefix)mute/toggle?\(tail)",
        ]
    }

    /// `steps` と `token` だけを、それぞれ 1 回まで受け付ける。
    private static func parseQuery(_ query: String?) -> Result<[String: String], Rejection> {
        guard let query else { return .success([:]) }
        guard !query.contains("#") else { return .failure(.invalidQuery) }
        var result: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            let keyValue = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard keyValue.count == 2 else { return .failure(.invalidQuery) }
            let key = String(keyValue[0])
            guard ["steps", "token"].contains(key), result[key] == nil else { return .failure(.invalidQuery) }
            result[key] = String(keyValue[1])
        }
        return .success(result)
    }

    private static func parseSteps(_ text: String) -> Int? {
        guard !text.isEmpty, text.utf8.count <= 2, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Int(text)
    }
}
