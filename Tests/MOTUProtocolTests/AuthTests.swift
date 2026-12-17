import Foundation
import Security
import Testing
@testable import MOTUProtocol

@Suite("Device Password 認証")
struct AuthTests {
    @Test("パスワードハッシュは SHA-256 の小文字 16 進文字列")
    func passwordHash() {
        #expect(PasswordHash(password: "abc").hex
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("文字列化しても値を出さない")
    func redacted() {
        let hash = PasswordHash(password: "abc")
        #expect("\(hash)" == "PasswordHash(<redacted>)")
        #expect(String(reflecting: hash) == "PasswordHash(<redacted>)")
        #expect(!"\(hash)".contains(hash.hex))
        var dumped = ""
        dump(hash, to: &dumped)
        #expect(!dumped.contains(hash.hex))
        #expect(Mirror(reflecting: hash).children.isEmpty)
    }

    @Test("Keychain に保存する値から同じハッシュに戻せる")
    func keychainRoundTrip() throws {
        let hash = PasswordHash(password: "abc")
        let restored = try #require(PasswordHash(keychainData: hash.keychainData))
        #expect(restored.hex == hash.hex)
    }

    @Test("Keychain から読んだ値が 64 桁の小文字 16 進でなければ拒否")
    func rejectsInvalidKeychainData() {
        let valid = PasswordHash(password: "abc").keychainData
        #expect(PasswordHash(keychainData: []) == nil)
        #expect(PasswordHash(keychainData: Array(valid.dropLast())) == nil)
        #expect(PasswordHash(keychainData: valid + [0x30]) == nil)
        #expect(PasswordHash(keychainData: Array(String(decoding: valid, as: UTF8.self).uppercased().utf8)) == nil)
        #expect(PasswordHash(keychainData: Array(repeating: 0x67, count: 64)) == nil)  // "g"
    }

    @Test("PEM（SPKI）から RSA PKCS#1 を取り出す")
    func spkiToPKCS1() throws {
        let pkcs1 = try RSAPublicKeyPEM.pkcs1(fromPEM: KeyFixtures.spkiPEM)
        #expect(Data(pkcs1) == Data(base64Encoded: KeyFixtures.pkcs1Base64))
    }

    @Test("PEM の前後に余分な空白・改行があっても読める")
    func toleratesWhitespace() throws {
        let pem = "\n  " + KeyFixtures.spkiPEM + "\n\0"
        let pkcs1 = try RSAPublicKeyPEM.pkcs1(fromPEM: pem)
        #expect(Data(pkcs1) == Data(base64Encoded: KeyFixtures.pkcs1Base64))
    }

    @Test("ヘッダーがない・壊れた PEM は拒否")
    func rejectsInvalidPEM() {
        #expect(throws: AuthError.self) { try RSAPublicKeyPEM.pkcs1(fromPEM: "garbage") }
        #expect(throws: AuthError.self) {
            try RSAPublicKeyPEM.pkcs1(fromPEM: "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----")
        }
    }

    @Test("暗号化した値を対応する秘密鍵で復号するとハッシュ文字列に戻る")
    func encryptRoundTrip() throws {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
        ]
        let privateKey = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, nil))
        let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
        let pkcs1 = try #require(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data

        let hash = PasswordHash(password: "correct horse")
        let ciphertext = try AuthEncryptor(pkcs1PublicKey: [UInt8](pkcs1)).encrypt(hash)

        let plain = try #require(SecKeyCreateDecryptedData(
            privateKey, .rsaEncryptionOAEPSHA1, Data(ciphertext) as CFData, nil)) as Data
        #expect(String(decoding: plain, as: UTF8.self) == hash.hex)
    }

    @Test("認証応答フレームは FFFE | 0001 | 長さ | 暗号文")
    func authResponseFrame() throws {
        let message = try AuthResponseMessage(ciphertext: [0xAA, 0xBB, 0xCC])
        #expect(message.bytes == [0xFF, 0xFE, 0x00, 0x01, 0x00, 0x03, 0xAA, 0xBB, 0xCC])
    }

    @Test("空・過大な暗号文は拒否")
    func rejectsBadCiphertextLength() {
        #expect(throws: AuthError.invalidCiphertextLength(0)) { try AuthResponseMessage(ciphertext: []) }
        #expect(throws: AuthError.invalidCiphertextLength(70_000)) {
            try AuthResponseMessage(ciphertext: [UInt8](repeating: 0, count: 70_000))
        }
    }

    @Test("AuthRequest の serial は先頭 10 バイト")
    func authRequestSerialIsTenBytes() throws {
        let frame = Frame(id: 0xFFFE, index: 0, value: Array("UL5TEST001".utf8) + [0x00, 0x7F])
        #expect(try ProxyMessage.decode(frame) == .authRequest(serial: "UL5TEST001"))
    }

    @Test("PublicKey は PEM 文字列として取り出せる")
    func publicKeyText() {
        let frame = Frame(id: 0xFFFE, index: 6, value: Array("PEM".utf8))
        #expect(ProxyMessage.publicKeyText(frame) == "PEM")
        #expect(ProxyMessage.publicKeyText(Frame(id: 5011, index: 6, value: [1])) == nil)
    }
}
