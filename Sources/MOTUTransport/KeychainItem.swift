import Foundation
import Security

/// data protection keychain の汎用パスワード 1 件（ADR-0005）。
///
/// - 属性は「このデバイスのみ・ロック解除中のみ」。iCloud には同期しない
/// - アクセスグループは署名の権限の先頭（`<チーム ID>.<バンドル ID>`）。Developer ID の署名とプロファイルが要る
/// - 値はログや画面に出さない。エラーには OSStatus だけを入れる
public struct KeychainItem: Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case status(OSStatus)
        /// 保存されている値が壊れている（読んだ側の形の確認に通らない）。
        case corrupted

        public var description: String {
            switch self {
            case .status(let status):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? ""
                return "Keychain のエラー \(status) \(message)"
            case .corrupted:
                return "Keychain の値が壊れています。設定し直してください"
            }
        }
    }

    private let service: String
    private let account: String
    private let label: String

    /// - Parameters:
    ///   - service: アプリのバンドル ID。
    ///   - account: 本体のシリアル番号（パスワードのハッシュ）または `url-token`。
    ///   - label: キーチェーンアクセスに出る名前。
    public init(service: String, account: String, label: String) {
        self.service = service
        self.account = account
        self.label = label
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// 保存されていなければ nil。`decode` が nil を返したら `.corrupted`。
    public func load<Value>(_ decode: ([UInt8]) -> Value?) throws(Failure) -> Value? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw .status(status) }
        guard let value = decode([UInt8](data)) else { throw .corrupted }
        return value
    }

    /// 保存する（あれば置き換える）。
    public func save(_ bytes: [UInt8]) throws(Failure) {
        let data = Data(bytes)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = label
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw .status(status) }
    }

    public func delete() throws(Failure) {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw .status(status) }
    }
}
