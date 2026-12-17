import Darwin

/// CLI 側。アプリのソケットに 1 行を送り、1 行の返事を受け取る。
public enum LocalControlClient {
    /// 返事の上限。
    static let maxReplyBytes = 1024
    /// 下げる 3 段は、確認待ち（1 段 1 秒まで）を 3 回含むので、少し長めに待つ。
    public static let defaultTimeoutSeconds = 10

    public static func request(
        _ line: String, socketPath: String = LocalControlPath.defaultSocket, timeoutSeconds: Int = defaultTimeoutSeconds
    ) throws(LocalControlError) -> String {
        let address = try UnixSocket.address(socketPath)
        let fd = try UnixSocket.open()
        defer { close(fd) }
        UnixSocket.setTimeouts(fd, seconds: timeoutSeconds)
        guard UnixSocket.connect(fd, address) == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED { throw .notRunning }
            throw .system("connect", errno)
        }
        guard UnixSocket.sendAll(fd, line + "\n"), let reply = UnixSocket.readLine(fd, limit: maxReplyBytes, within: timeoutSeconds) else {
            throw .noReply
        }
        return reply
    }
}
