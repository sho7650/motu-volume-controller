import Darwin
import Foundation
import Testing
@testable import MOTULocalControl

/// CLI とアプリのあいだの Unix ドメインソケット（設計書 §7.4）。本体には触れない。
@Suite("CLI のソケット", .serialized, .timeLimit(.minutes(1)))
struct LocalControlTests {
    /// 試験ごとの一時フォルダー。ソケットはその下の `app/control.sock`（app は 0700 で作られる）。
    private final class Sandbox {
        let root: String
        var directory: String { root + "/app" }
        var socket: String { directory + "/control.sock" }

        init() throws {
            var template = Array((FileManager.default.temporaryDirectory.path + "/mvc-XXXXXX").utf8CString)
            let made = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
            root = String(cString: try #require(made))
        }

        deinit { try? FileManager.default.removeItem(atPath: root) }

        func mode(_ path: String) -> mode_t {
            var info = stat()
            lstat(path, &info)
            return info.st_mode & 0o777
        }
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    private static func echoServer(_ sandbox: Sandbox, calls: Calls = Calls(), uid: uid_t = getuid()) -> LocalControlServer {
        LocalControlServer(socketPath: sandbox.socket, allowedUID: uid) { line in
            calls.add(line)
            return "got:\(line)"
        }
    }

    @Test("1 行送ると、1 行の返事が返る")
    func roundTrip() throws {
        let sandbox = try Sandbox()
        let calls = Calls()
        let server = Self.echoServer(sandbox, calls: calls)
        try server.start()
        defer { server.stop() }
        #expect(try LocalControlClient.request("status", socketPath: sandbox.socket) == "got:status")
        #expect(try LocalControlClient.request("down 2", socketPath: sandbox.socket) == "got:down 2")
        #expect(calls.all == ["status", "down 2"])
    }

    @Test("ソケットは 0600、フォルダーは 0700")
    func permissions() throws {
        let sandbox = try Sandbox()
        let server = Self.echoServer(sandbox)
        try server.start()
        defer { server.stop() }
        #expect(sandbox.mode(sandbox.directory) == 0o700)
        #expect(sandbox.mode(sandbox.socket) == 0o600)
    }

    @Test("ほかの利用者が入れるフォルダーなら始めない（権限を勝手に直さない）")
    func unsafeDirectory() throws {
        let sandbox = try Sandbox()
        mkdir(sandbox.directory, 0o755)
        chmod(sandbox.directory, 0o755)
        #expect(throws: LocalControlError.unsafeDirectory) { try Self.echoServer(sandbox).start() }
        #expect(sandbox.mode(sandbox.directory) == 0o755)
    }

    @Test("ソケットの場所にふつうのファイルがあれば、消さずに止める")
    func pathOccupied() throws {
        let sandbox = try Sandbox()
        mkdir(sandbox.directory, 0o700)
        FileManager.default.createFile(atPath: sandbox.socket, contents: Data("keep".utf8))
        #expect(throws: LocalControlError.pathOccupied) { try Self.echoServer(sandbox).start() }
        #expect(FileManager.default.contents(atPath: sandbox.socket) == Data("keep".utf8))
    }

    @Test("前回の残りのソケット（だれも待ち受けていない）は消して始める")
    func staleSocket() throws {
        let sandbox = try Sandbox()
        let first = Self.echoServer(sandbox)
        try first.start()
        first.abandonForTesting()  // 異常終了で消し損ねた状態
        #expect(FileManager.default.fileExists(atPath: sandbox.socket))
        let second = Self.echoServer(sandbox)
        try second.start()
        defer { second.stop() }
        #expect(try LocalControlClient.request("get", socketPath: sandbox.socket) == "got:get")
    }

    @Test("ほかのアプリがすでに待ち受けていれば、横取りしない")
    func alreadyRunning() throws {
        let sandbox = try Sandbox()
        let first = Self.echoServer(sandbox)
        try first.start()
        defer { first.stop() }
        #expect(throws: LocalControlError.alreadyRunning) { try Self.echoServer(sandbox).start() }
        #expect(try LocalControlClient.request("get", socketPath: sandbox.socket) == "got:get")
    }

    @Test("相手の uid が違えば、依頼を読まずに切る")
    func rejectsOtherUser() throws {
        let sandbox = try Sandbox()
        let calls = Calls()
        let server = Self.echoServer(sandbox, calls: calls, uid: getuid() + 1)
        try server.start()
        defer { server.stop() }
        #expect(throws: LocalControlError.noReply) { try LocalControlClient.request("up", socketPath: sandbox.socket) }
        #expect(calls.all.isEmpty)
    }

    @Test("改行のない長い依頼は、渡さずに切る")
    func rejectsLongLine() throws {
        let sandbox = try Sandbox()
        let calls = Calls()
        let server = Self.echoServer(sandbox, calls: calls)
        try server.start()
        defer { server.stop() }
        let long = String(repeating: "a", count: LocalControlServer.maxLineBytes + 1)
        #expect(throws: LocalControlError.noReply) { try LocalControlClient.request(long, socketPath: sandbox.socket) }
        #expect(calls.all.isEmpty)
    }

    @Test("止めるとソケットを消す")
    func stopRemovesSocket() throws {
        let sandbox = try Sandbox()
        let server = Self.echoServer(sandbox)
        try server.start()
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: sandbox.socket))
        #expect(throws: LocalControlError.notRunning) { try LocalControlClient.request("get", socketPath: sandbox.socket) }
    }

    @Test("アプリが起動していなければ、そう分かる")
    func notRunning() throws {
        let sandbox = try Sandbox()
        #expect(throws: LocalControlError.notRunning) { try LocalControlClient.request("get", socketPath: sandbox.socket) }
    }

    @Test("ソケットの場所が長すぎれば始めない")
    func pathTooLong() throws {
        let path = "/tmp/" + String(repeating: "x", count: 120) + "/control.sock"
        let server = LocalControlServer(socketPath: path) { _ in "" }
        #expect(throws: LocalControlError.pathTooLong) { try server.start() }
    }

    @Test("既定の場所は ~/Library/Application Support/MOTU Volume/control.sock")
    func defaultPath() {
        #expect(LocalControlPath.defaultSocket.hasSuffix("/Library/Application Support/MOTU Volume/control.sock"))
    }

    // MARK: - レビューの指摘（S1・シンボリックリンク・同時処理の上限）

    /// 依頼を送らずにつなぎっぱなしにする相手。
    private static func silentConnection(_ path: String) throws -> Int32 {
        let fd = try UnixSocket.open()
        #expect(UnixSocket.connect(fd, try UnixSocket.address(path)) == 0)
        return fd
    }

    @Test("黙ったままの相手がいても、ほかの依頼はすぐ返る（S1）")
    func slowClientDoesNotBlock() throws {
        let sandbox = try Sandbox()
        let server = Self.echoServer(sandbox)
        try server.start()
        defer { server.stop() }
        let silent = try Self.silentConnection(sandbox.socket)
        defer { close(silent) }
        _ = UnixSocket.sendAll(silent, "s")  // 1 バイトだけ送って黙る
        let started = ContinuousClock.now
        #expect(try LocalControlClient.request("get", socketPath: sandbox.socket) == "got:get")
        #expect(ContinuousClock.now - started < .milliseconds(500))
    }

    @Test("少しずつ送り続ける相手も、接続全体の期限で切る（S1）")
    func tricklingClientIsCut() throws {
        let sandbox = try Sandbox()
        let calls = Calls()
        let server = Self.echoServer(sandbox, calls: calls)
        try server.start()
        defer { server.stop() }
        let slow = try Self.silentConnection(sandbox.socket)
        defer { close(slow) }
        let started = ContinuousClock.now
        var cut = false
        for _ in 0..<12 {
            guard UnixSocket.sendAll(slow, "s") else { cut = true; break }
            usleep(300_000)
        }
        var byte: UInt8 = 0
        cut = cut || recv(slow, &byte, 1, MSG_DONTWAIT) == 0
        #expect(cut)
        #expect(ContinuousClock.now - started < .seconds(4))
        #expect(calls.all.isEmpty)
    }

    @Test("同時に処理する数を超えた接続は、返事をせずに切る")
    func inFlightLimit() throws {
        let sandbox = try Sandbox()
        let server = Self.echoServer(sandbox)
        try server.start()
        defer { server.stop() }
        let holders = try (0..<LocalControlServer.maxInFlight).map { _ in try Self.silentConnection(sandbox.socket) }
        defer { holders.forEach { close($0) } }
        usleep(100_000)
        #expect(throws: LocalControlError.noReply) { try LocalControlClient.request("get", socketPath: sandbox.socket) }
        holders.forEach { close($0) }
        usleep(1_300_000)
        #expect(try LocalControlClient.request("get", socketPath: sandbox.socket) == "got:get")
    }

    @Test("フォルダーがシンボリックリンクなら始めない")
    func symlinkDirectory() throws {
        let sandbox = try Sandbox()
        let real = sandbox.root + "/real"
        mkdir(real, 0o700)
        symlink(real, sandbox.directory)
        #expect(throws: LocalControlError.unsafeDirectory) { try Self.echoServer(sandbox).start() }
    }

    @Test("ソケットの場所がシンボリックリンクなら、消さずに止める")
    func symlinkSocket() throws {
        let sandbox = try Sandbox()
        mkdir(sandbox.directory, 0o700)
        let target = sandbox.root + "/target"
        FileManager.default.createFile(atPath: target, contents: Data("keep".utf8))
        symlink(target, sandbox.socket)
        #expect(throws: LocalControlError.pathOccupied) { try Self.echoServer(sandbox).start() }
        #expect(FileManager.default.contents(atPath: target) == Data("keep".utf8))
    }
}
