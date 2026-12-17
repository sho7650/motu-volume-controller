import Darwin
import Foundation

public enum LocalControlError: Error, Equatable, Sendable {
    /// ソケットの場所が、Unix ドメインソケットの上限（104 バイト）を超える。
    case pathTooLong
    /// ソケットを置くフォルダーが自分のものでない、またはほかの利用者が入れる。権限は直さない。
    case unsafeDirectory
    /// ソケットの場所に、ソケットでないもの（またはほかの利用者のソケット）がある。消さない。
    case pathOccupied
    /// ほかのアプリ（別に起動した MOTU Volume など）がすでに待ち受けている。
    case alreadyRunning
    /// 待ち受けているアプリがない（MOTU Volume が起動していない）。
    case notRunning
    /// 返事がないまま切れた、または時間内に返事がなかった。
    case noReply
    case system(String, Int32)
}

/// ソケットの場所。
public enum LocalControlPath {
    public static var defaultSocket: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Library/Application Support"
        return support + "/MOTU Volume/control.sock"
    }
}

/// Unix ドメインソケットの小さな道具。AF_UNIX だけを使い、ネットワークには出ない。
enum UnixSocket {
    static func address(_ path: String) throws(LocalControlError) -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path), !bytes.contains(0) else { throw .pathTooLong }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func open() throws(LocalControlError) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system("socket", errno) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    static func bind(_ fd: Int32, _ address: sockaddr_un) -> Int32 {
        var address = address
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func connect(_ fd: Int32, _ address: sockaddr_un) -> Int32 {
        var address = address
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// 読み書きを待つ上限。相手が黙ったままでも、ここで切り上げる。
    static func setTimeouts(_ fd: Int32, seconds: Int) {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, size)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, size)
    }

    static func sendAll(_ fd: Int32, _ text: String) -> Bool {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let sent = bytes[offset...].withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            if sent < 0, errno == EINTR { continue }
            guard sent > 0 else { return false }
            offset += sent
        }
        return true
    }

    /// 改行まで読む（改行は含めない）。`limit` バイト読んでも改行がない、切れた、時間切れなら nil。
    ///
    /// 期限は接続全体で数える（1 バイトずつ送り続ける相手に引き延ばされないように）。
    static func readLine(_ fd: Int32, limit: Int, within seconds: Int) -> String? {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(seconds) * 1_000_000_000
        var line: [UInt8] = []
        var byte: UInt8 = 0
        while line.count < limit + 1 {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return nil }
            var target = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&target, 1, Int32(max(1, (deadline - now) / 1_000_000)))
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { return nil }
            let count = recv(fd, &byte, 1, 0)
            if count < 0, errno == EINTR { continue }
            guard count == 1 else { return nil }
            if byte == 0x0A { return String(decoding: line, as: UTF8.self) }
            line.append(byte)
        }
        return nil
    }
}
