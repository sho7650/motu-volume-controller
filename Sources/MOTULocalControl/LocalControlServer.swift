import Darwin
import Foundation

/// アプリ側で CLI の依頼を待ち受ける（設計書 §7.4）。
///
/// - フォルダーは 0700、ソケットは 0600。フォルダーが安全でなければ始めない（権限を勝手に直さない）。
/// - 接続してきた相手の uid を `getpeereid` で確かめ、違えば依頼を読まずに切る。
/// - 1 接続に 1 行の依頼と 1 行の返事。依頼の中身の判定は `handler`（アプリ側）が行う。
public final class LocalControlServer: @unchecked Sendable {
    public typealias Handler = @Sendable (String) async -> String

    /// 1 行の依頼の上限（改行を除く）。
    public static let maxLineBytes = 64
    /// 同時に処理する接続の上限（読む途中を含む）。超えた接続は返事をせずに切る（中核の待ち行列も 3 件まで）。
    static let maxInFlight = 2
    /// 1 行の依頼を読み終えるまでの期限（接続全体）。
    static let ioTimeoutSeconds = 1
    /// fd が尽きたときに、受け付けを休む時間。
    static let acceptBackoff: DispatchTimeInterval = .milliseconds(100)

    private let socketPath: String
    private let allowedUID: uid_t
    private let handler: Handler
    private let queue = DispatchQueue(label: "motu-volume.local-control")
    private let lock = NSLock()
    private var source: DispatchSourceRead?
    private var boundInode: ino_t?
    private var inFlight = 0

    public init(socketPath: String = LocalControlPath.defaultSocket, allowedUID: uid_t = getuid(), handler: @escaping Handler) {
        self.socketPath = socketPath
        self.allowedUID = allowedUID
        self.handler = handler
    }

    deinit { stop() }

    public func start() throws(LocalControlError) {
        let address = try UnixSocket.address(socketPath)
        try Self.prepareDirectory((socketPath as NSString).deletingLastPathComponent)
        try Self.clearStaleSocket(at: socketPath, address: address)
        let fd = try UnixSocket.open()
        guard UnixSocket.bind(fd, address) == 0 else {
            let code = errno
            close(fd)
            throw .system("bind", code)
        }
        guard chmod(socketPath, 0o600) == 0, listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            unlink(socketPath)
            throw .system("listen", code)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var info = stat()
        guard lstat(socketPath, &info) == 0 else {
            let code = errno
            close(fd)
            throw .system("lstat", code)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            acceptPending(fd, source: source)
        }
        source.setCancelHandler { close(fd) }
        lock.withLock {
            self.source = source
            boundInode = info.st_ino
        }
        source.resume()
    }

    /// 待ち受けをやめ、自分が作ったソケットのファイルを消す。
    public func stop() {
        let (source, inode) = lock.withLock {
            defer { self.source = nil; boundInode = nil }
            return (self.source, boundInode)
        }
        source?.cancel()
        var info = stat()
        if let inode, lstat(socketPath, &info) == 0, info.st_ino == inode, (info.st_mode & S_IFMT) == S_IFSOCK {
            unlink(socketPath)
        }
    }

    /// 異常終了でソケットのファイルが残った状態を作る（試験用）。
    func abandonForTesting() {
        let source = lock.withLock {
            defer { self.source = nil; boundInode = nil }
            return self.source
        }
        source?.cancel()
    }

    // MARK: - 始める前の確認

    private static func prepareDirectory(_ directory: String) throws(LocalControlError) {
        if mkdir(directory, 0o700) != 0, errno != EEXIST { throw .system("mkdir", errno) }
        var info = stat()
        guard lstat(directory, &info) == 0 else { throw .system("lstat", errno) }
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw .unsafeDirectory
        }
    }

    /// 前回の残りのソケットだけを消す。待ち受けているアプリがあれば横取りしない。
    private static func clearStaleSocket(at path: String, address: sockaddr_un) throws(LocalControlError) {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw .system("lstat", errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() else { throw .pathOccupied }
        let probe = try UnixSocket.open()
        defer { close(probe) }
        if UnixSocket.connect(probe, address) == 0 { throw .alreadyRunning }
        guard errno == ECONNREFUSED || errno == ENOENT else { throw .system("connect", errno) }
        unlink(path)
    }

    // MARK: - 接続ごと

    /// 受け付けのキューでは読まない（遅い相手に受け付けを止められないように）。uid の確認と枠の予約だけをする。
    private func acceptPending(_ listener: Int32, source: DispatchSourceRead) {
        while true {
            let client = accept(listener, nil, nil)
            guard client >= 0 else {
                if errno == EMFILE || errno == ENFILE {
                    // fd が尽きた。保留中の接続で空回りしないよう、少し休む。
                    source.suspend()
                    queue.asyncAfter(deadline: .now() + Self.acceptBackoff) { source.resume() }
                }
                return
            }
            serve(client)
        }
    }

    private func serve(_ client: Int32) {
        _ = fcntl(client, F_SETFD, FD_CLOEXEC)
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        UnixSocket.setTimeouts(client, seconds: Self.ioTimeoutSeconds)

        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == allowedUID, reserve() else {
            close(client)
            return
        }
        let handler = handler
        DispatchQueue.global().async { [weak self] in
            guard let line = UnixSocket.readLine(client, limit: Self.maxLineBytes, within: Self.ioTimeoutSeconds) else {
                close(client)
                self?.release()
                return
            }
            Task { [weak self] in
                let reply = await handler(line)
                _ = UnixSocket.sendAll(client, reply + "\n")
                close(client)
                self?.release()
            }
        }
    }

    private func reserve() -> Bool {
        lock.withLock {
            guard inFlight < Self.maxInFlight else { return false }
            inFlight += 1
            return true
        }
    }

    private func release() {
        lock.withLock { inFlight -= 1 }
    }
}
