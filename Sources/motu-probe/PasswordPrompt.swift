import Foundation
import MOTUProtocol

/// 端末からパスワードをエコーなしで読み取り、すぐにハッシュ化する。平文は保持しない。
enum PasswordPrompt {
    static func readHash() -> PasswordHash? {
        var buffer = [CChar](repeating: 0, count: 256)
        defer { buffer.withUnsafeMutableBufferPointer { $0.update(repeating: 0) } }
        guard readpassphrase("MOTU Device Password: ", &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else {
            return nil
        }
        let length = buffer.withUnsafeBufferPointer { strlen($0.baseAddress!) }
        guard length < buffer.count - 1 else {
            print("パスワードが長すぎます（\(buffer.count - 2) バイトまで）")
            return nil
        }
        let password = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        guard !password.isEmpty else { return nil }
        return PasswordHash(password: password)
    }
}
