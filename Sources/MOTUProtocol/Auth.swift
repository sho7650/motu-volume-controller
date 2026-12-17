import CryptoKit
import Foundation
import Security

/// MOTUWebSocketProxy の Device Password 認証（CueMix 5 v2.0.4 crypto.js / datastore.js による）。
///
/// 1. プロキシが公開鍵（PEM, SPKI）と AuthRequest を送る
/// 2. クライアントは SHA-256(password) の小文字 16 進文字列を RSA-OAEP(SHA-1) で暗号化
/// 3. `FFFE | 0001 | len(UInt16 BE) | ciphertext` を送る
/// 4. 誤りの場合、プロキシは再度 AuthRequest を送る
public enum AuthError: Error, Equatable, Sendable {
    case invalidPEM
    case invalidDER
    case notRSAKey
    case keyImportFailed
    case encryptionFailed
    case invalidCiphertextLength(Int)
}

/// パスワードのハッシュ。パスワードと同等に扱い、ログや表示に出さない。
/// 値はモジュール内部（暗号化処理）からのみ参照でき、文字列化すると伏せ字になる。
/// 注意: 入力直後の平文 String はメモリ上から確実に消去できない。
public struct PasswordHash: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let hex: String

    public var description: String { "PasswordHash(<redacted>)" }
    public var debugDescription: String { description }
    /// dump やデバッガーでも値を出さない。
    public var customMirror: Mirror { Mirror(self, children: []) }

    public init(password: String) {
        let digest = SHA256.hash(data: Data(password.utf8))
        hex = digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let hexLength = 64

    /// Keychain に保存する値（小文字 16 進の UTF-8）。保存以外に使わない。
    public var keychainData: [UInt8] { Array(hex.utf8) }

    /// Keychain から読んだ値。64 桁の小文字 16 進でなければ nil（壊れた値で認証しない）。
    public init?(keychainData: [UInt8]) {
        let isLowerHex = keychainData.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
        guard keychainData.count == Self.hexLength, isLowerHex else { return nil }
        hex = String(decoding: keychainData, as: UTF8.self)
    }
}

public enum RSAPublicKeyPEM {
    private static let header = "-----BEGIN PUBLIC KEY-----"
    private static let footer = "-----END PUBLIC KEY-----"
    /// rsaEncryption OID 1.2.840.113549.1.1.1
    private static let rsaEncryptionOID: [UInt8] = [0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]

    /// SPKI 形式の PEM から、Security.framework が受け付ける PKCS#1 RSAPublicKey を取り出す。
    public static func pkcs1(fromPEM pem: String) throws(AuthError) -> [UInt8] {
        guard let start = pem.range(of: header), let end = pem.range(of: footer), start.upperBound <= end.lowerBound else {
            throw .invalidPEM
        }
        let body = pem[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
        guard let der = Data(base64Encoded: String(body)) else {
            throw .invalidPEM
        }
        return try pkcs1(fromSPKI: [UInt8](der))
    }

    /// SubjectPublicKeyInfo ::= SEQUENCE { algorithm AlgorithmIdentifier, subjectPublicKey BIT STRING }
    static func pkcs1(fromSPKI der: [UInt8]) throws(AuthError) -> [UInt8] {
        var outer = DERReader(der)
        let spki = try outer.read(tag: 0x30)
        guard outer.isAtEnd else { throw .invalidDER }
        var inner = DERReader(spki)
        let algorithm = try inner.read(tag: 0x30)
        guard algorithm.starts(with: rsaEncryptionOID) else { throw .notRSAKey }
        let bitString = try inner.read(tag: 0x03)
        guard inner.isAtEnd, bitString.first == 0x00, bitString.count > 1 else { throw .invalidDER }
        return Array(bitString.dropFirst())
    }
}

/// 最小限の DER TLV リーダー（SPKI の分解専用）。
struct DERReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool { offset == bytes.count }

    mutating func read(tag expected: UInt8) throws(AuthError) -> [UInt8] {
        guard offset < bytes.count, bytes[offset] == expected else { throw .invalidDER }
        offset += 1
        let length = try readLength()
        guard length <= bytes.count - offset else { throw .invalidDER }
        let content = Array(bytes[offset..<offset + length])
        offset += length
        return content
    }

    private mutating func readLength() throws(AuthError) -> Int {
        guard offset < bytes.count else { throw .invalidDER }
        let first = bytes[offset]
        offset += 1
        guard first & 0x80 != 0 else { return Int(first) }
        let count = Int(first & 0x7F)
        guard (1...3).contains(count), count <= bytes.count - offset else { throw .invalidDER }
        var length = 0
        for _ in 0..<count {
            length = length << 8 | Int(bytes[offset])
            offset += 1
        }
        return length
    }
}

public struct AuthEncryptor {
    private let key: SecKey

    public init(pkcs1PublicKey: [UInt8]) throws(AuthError) {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        guard let key = SecKeyCreateWithData(Data(pkcs1PublicKey) as CFData, attributes as CFDictionary, nil) else {
            throw .keyImportFailed
        }
        self.key = key
    }

    public func encrypt(_ hash: PasswordHash) throws(AuthError) -> [UInt8] {
        guard let ciphertext = SecKeyCreateEncryptedData(
            key, .rsaEncryptionOAEPSHA1, Data(hash.hex.utf8) as CFData, nil
        ) else {
            throw .encryptionFailed
        }
        return [UInt8](ciphertext as Data)
    }
}

/// 認証応答。機器のパラメーターを変更しない唯一の送信メッセージ。
public struct AuthResponseMessage: Sendable {
    static let authResponseSub: UInt16 = 1
    public let bytes: [UInt8]

    public init(ciphertext: [UInt8]) throws(AuthError) {
        guard (1...Int(UInt16.max)).contains(ciphertext.count) else {
            throw .invalidCiphertextLength(ciphertext.count)
        }
        let id = ParameterID.proxyMessage
        let sub = Self.authResponseSub
        let length = UInt16(ciphertext.count)
        bytes = [
            UInt8(id >> 8), UInt8(id & 0xFF),
            UInt8(sub >> 8), UInt8(sub & 0xFF),
            UInt8(length >> 8), UInt8(length & 0xFF),
        ] + ciphertext
    }
}
