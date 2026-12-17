import Foundation
import Testing

/// PoC の送信経路の制限を確認する。
///
/// 一次防御はコンパイラー: WebSocket タスクは ProxySocket（ProxySender.swift）の private プロパティで、
/// 送信できるのは型で限定した 2 種類（AuthResponseMessage / MainVolumeDownMessage）だけ。
/// MainVolumeDownMessage のイニシャライザーは MOTUProtocol 内部に限定されている。
/// このテストは、その前提がソース上で崩れていないかを二次的に確認する。
@Suite("送信経路ガード")
struct ReadOnlyGuardTests {
    private static let socketFile = "motu-probe/ProxySender.swift"
    /// アプリ側（MOTUTransport）で WebSocket を持つ唯一のファイル。
    private static let appSocketFile = "MOTUTransport/DeviceSocket.swift"
    private static let socketFiles: Set = [socketFile, appSocketFile]
    /// CLI とアプリのあいだの Unix ドメインソケット（設計書 §7.4）。本体とは通信しない。
    private static let localControlTarget = "MOTULocalControl"
    private static let localControlFiles = [
        "MOTULocalControl/LocalControlClient.swift", "MOTULocalControl/LocalControlServer.swift",
        "MOTULocalControl/UnixSocket.swift",
    ]

    /// ソケットのファイル以外で禁止する API（送信・別経路の通信）。
    private static let networkPatterns = [
        #"\bsend\s*\("#, #"\bsendPing\b"#, #"\bwebSocketTask\s*\("#, #"\bdataTask\s*\("#,
        #"\buploadTask\s*\("#, #"\bstreamTask\s*\("#, #"\bNWConnection\b"#, #"\bsocket\s*\("#,
        #"private\s+let\s+task\b"#,
    ]
    /// すべてのファイルで禁止する API。
    private static let globalPatterns = [#"\bwrite\s*\("#, #"\bsendto\s*\("#, #"CreateDeviceMessage"#]

    private struct SourceFile {
        let name: String
        /// Sources 直下のターゲット名（MOTUControl など）。ファイルのすぐ上のフォルダー名ではない。
        let target: String
        /// Sources からの相対パス（例：MOTULocalControl/UnixSocket.swift）。
        let path: String
        let text: String
    }

    private static func sources() throws -> [SourceFile] {
        let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let sourcesDir = testsDir.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let enumerator = try #require(FileManager.default.enumerator(at: sourcesDir, includingPropertiesForKeys: nil))
        var files: [SourceFile] = []
        let base = sourcesDir.standardizedFileURL.pathComponents
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let relative = Array(url.standardizedFileURL.pathComponents.dropFirst(base.count))
            files.append(SourceFile(
                name: url.lastPathComponent,
                target: relative.first ?? "",
                path: relative.joined(separator: "/"),
                text: try String(contentsOf: url, encoding: .utf8)
            ))
        }
        return files
    }

    private static func matches(_ pattern: String, in text: String) throws -> Int {
        let regex = try NSRegularExpression(pattern: pattern)
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    @Test("通信 API はソケットの 2 ファイルと CLI のソケットの外で使われていない")
    func networkOnlyInSocketFile() throws {
        let files = try Self.sources()
        #expect(Self.socketFiles.allSatisfy { path in files.filter { $0.path == path }.count == 1 })
        for file in files {
            for pattern in Self.globalPatterns {
                #expect(try Self.matches(pattern, in: file.text) == 0, "\(file.name) に \(pattern)")
            }
            guard !Self.socketFiles.contains(file.path), file.target != Self.localControlTarget else { continue }
            for pattern in Self.networkPatterns {
                #expect(try Self.matches(pattern, in: file.text) == 0, "\(file.name) に \(pattern)")
            }
        }
    }

    @Test("ProxySocket はタスクを private に持ち、型付きの 2 種類だけを送る")
    func socketSendsOnlyTypedMessages() throws {
        let file = try #require(try Self.sources().first { $0.path == Self.socketFile })
        #expect(file.text.contains("private let task: URLSessionWebSocketTask"))
        #expect(file.text.contains("func respond(_ message: AuthResponseMessage) async throws {"))
        #expect(file.text.contains("func sendVolumeDown(_ message: MainVolumeDownMessage) async throws {"))
        #expect(try Self.matches(#"\bsend\s*\("#, in: file.text) == 2)
        let sendLines = file.text.split(separator: "\n").filter { (try? Self.matches(#"\bsend\s*\("#, in: String($0))) == 1 }
        for line in sendLines {
            #expect(line.trimmingCharacters(in: .whitespaces) == "try await task.send(.data(Data(message.bytes)))")
        }
    }

    @Test("MainVolumeDownMessage を作るのは WritePreflight だけ")
    func volumeDownBuiltOnlyByPreflight() throws {
        for file in try Self.sources() where try Self.matches(#"\bMainVolumeDownMessage\s*\("#, in: file.text) > 0 {
            #expect(file.name == "WritePreflight.swift", "\(file.name) で MainVolumeDownMessage を生成している")
        }
    }

    @Test("DeviceSocket は認証応答と、計画済みの書き込みの 2 種類だけを送る")
    func appSocketSendsOnlyTypedMessages() throws {
        let file = try #require(try Self.sources().first { $0.path == Self.appSocketFile })
        #expect(file.text.contains("private let task: URLSessionWebSocketTask"))
        #expect(file.text.contains("func respond(_ message: AuthResponseMessage) async throws {"))
        #expect(file.text.contains("func transmit(_ message: DeviceWriteMessage) async throws {"))
        #expect(try Self.matches(#"\bsend\s*\("#, in: file.text) == 2)
        #expect(try Self.matches(#"MainVolumeDownMessage"#, in: file.text) == 0)
        let sendLines = file.text.split(separator: "\n").filter { (try? Self.matches(#"\bsend\s*\("#, in: String($0))) == 1 }
        for line in sendLines {
            #expect(line.trimmingCharacters(in: .whitespaces) == "try await task.send(.data(Data(message.bytes)))")
        }
    }

    @Test("AuthResponseMessage を作るのは 2 つの接続の実装だけ")
    func authResponseBuiltOnlyByConnection() throws {
        let allowed: Set = ["ProxyConnection.swift", "ProxyLinkConnector.swift"]
        for file in try Self.sources() where try Self.matches(#"\bAuthResponseMessage\s*\("#, in: file.text) > 0 {
            #expect(allowed.contains(file.name), "\(file.name) で AuthResponseMessage を生成している")
        }
    }

    @Test("DeviceWriteMessage を作るのは WritePlanner だけ")
    func deviceWriteBuiltOnlyByPlanner() throws {
        let files = try Self.sources()
        #expect(files.contains { $0.name == "WritePlanner.swift" })
        for file in files where try Self.matches(#"\bDeviceWriteMessage\s*\("#, in: file.text) > 0 {
            #expect(file.name == "WritePlanner.swift", "\(file.name) で DeviceWriteMessage を生成している")
        }
    }

    @Test("CLI のソケットは Unix ドメインソケットだけで、本体のコードにも通信にも触れない")
    func localControlIsLocalOnly() throws {
        let files = try Self.sources().filter { $0.target == Self.localControlTarget }
        #expect(files.map(\.path).sorted() == Self.localControlFiles)
        let forbidden = [
            #"\bimport\s+MOTU"#, #"\bURLSession"#, #"\bimport\s+Network\b"#, #"\bAF_INET"#, #"\bPF_INET"#,
            #"\bsockaddr_in\b"#, #"\bsockaddr_in6\b"#, #"\bSOCK_DGRAM\b"#, #"\bSOCK_RAW\b"#, #"\bWebSocket"#,
            #"\bCFSocket"#, #"\bCFStream"#, #"\bgetStreamsToHost\b"#, #"\bgetaddrinfo\b"#, #"\bconnectx\b"#,
            #"\bsendmsg\b"#, #"\bposix_spawn"#, #"\bProcess\s*\("#, #"contentsOf:"#,
        ]
        for file in files {
            for pattern in forbidden {
                #expect(try Self.matches(pattern, in: file.text) == 0, "\(file.name) に \(pattern)")
            }
        }
        let opens = files.filter { (try? Self.matches(#"\bsocket\s*\("#, in: $0.text)) ?? 0 > 0 }
        #expect(opens.map(\.name) == ["UnixSocket.swift"])
        let unixSocket = try #require(files.first { $0.name == "UnixSocket.swift" })
        #expect(try Self.matches(#"\bsocket\s*\("#, in: unixSocket.text) == 1)
        #expect(unixSocket.text.contains("socket(AF_UNIX, SOCK_STREAM, 0)"))
    }

    @Test("CLI（motu-vol）はソケットの道具だけを使う")
    func cliUsesOnlyLocalControl() throws {
        let files = try Self.sources().filter { $0.target == "motu-vol" }
        #expect(!files.isEmpty)
        for file in files {
            let imports = try NSRegularExpression(pattern: #"^\s*import\s+(\w+)"#, options: .anchorsMatchLines)
                .matches(in: file.text, range: NSRange(file.text.startIndex..., in: file.text))
                .compactMap { Range($0.range(at: 1), in: file.text).map { String(file.text[$0]) } }
            #expect(Set(imports).isSubset(of: ["Darwin", "Foundation", "MOTULocalControl"]), "\(file.name): \(imports)")
        }
    }

    @Test("MOTUControl（中核）は通信 API を使わない")
    func controlHasNoNetworking() throws {
        let patterns = [#"\bimport\s+Foundation\b"#, #"\bURLSession\b"#, #"\bNetwork\b"#]
        let files = try Self.sources().filter { $0.target == "MOTUControl" }
        #expect(files.contains { $0.name == "ControllerCore.swift" })
        for file in files {
            for pattern in patterns {
                #expect(try Self.matches(pattern, in: file.text) == 0, "\(file.name) に \(pattern)")
            }
        }
    }
}
