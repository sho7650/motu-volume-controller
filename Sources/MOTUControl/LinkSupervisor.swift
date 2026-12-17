/// 2 本の接続を開く・閉じる・待つを決める。入出力は持たない。
///
/// - 接続を開くたびに世代を進め、古い世代の出来事と待ちは捨てる（閉じた接続の遅れた通知で状態を変えない）
/// - 再接続の間隔は 1→2→4→8→16→30 秒（最大 30 秒）。準備完了が 30 秒続いたら最初に戻す
///   （つながってすぐ落ちる繰り返しを、間隔を延ばして抑えるため）
/// - 開いてから 10 秒以内に機器データが届かなければ切断として扱う
/// - 認証に失敗した接続と、中核が `close` を求めた接続は閉じて止める。開き直すのは `connectAll` だけ
public struct LinkSupervisor: Equatable, Sendable {
    public typealias Generation = UInt64

    public enum Action: Equatable, Sendable {
        case open(Link, Generation)
        case close(Link, Generation)
        /// 指定の時間を待ってから `waitElapsed` を呼ぶ。
        case wait(Link, Generation, Duration)
    }

    public struct Accepted: Equatable, Sendable {
        /// 中核へ渡す出来事。古い世代なら nil。
        public let event: LinkEvent?
        public let actions: [Action]
    }

    enum Phase: Equatable, Sendable {
        case idle
        case waiting
        case open
    }

    struct Slot: Equatable, Sendable {
        var generation: Generation = 0
        var phase = Phase.idle
        var failures = 0
        /// 開いた接続に機器データが届いた。
        var connected = false
    }

    public static let reconnectDelays: [Duration] = [1, 2, 4, 8, 16, 30].map { .seconds($0) }
    public static let handshakeTimeout: Duration = .seconds(10)
    public static let stableAfter: Duration = .seconds(30)

    private(set) var observer = Slot()
    private(set) var writer = Slot()
    private(set) var readySince: Duration?

    public init() {}

    /// 中核の効果のうち、接続に関わるものを実行の手順にする。
    public mutating func apply(_ effect: ControllerEffect) -> [Action] {
        switch effect {
        case .connectAll: connectAll()
        case .disconnectAll: disconnectAll()
        case .reconnect(let link): reconnect(link)
        case .close(let link): park(link)
        case .transmit, .finish: []
        }
    }

    public mutating func waitElapsed(_ link: Link, _ generation: Generation) -> [Action] {
        var slot = self[link]
        guard slot.generation == generation, slot.phase == .waiting else { return [] }
        slot.phase = .open
        slot.connected = false
        self[link] = slot
        return [.open(link, generation)]
    }

    public mutating func accept(_ link: Link, _ generation: Generation, _ event: LinkEvent) -> Accepted {
        var slot = self[link]
        guard slot.generation == generation, slot.phase == .open else {
            return Accepted(event: nil, actions: [])
        }
        switch event {
        case .connected:
            slot.connected = true
        case .authFailed:
            self[link] = slot
            return Accepted(event: event, actions: park(link))
        case .frame, .deviceGone, .disconnected:
            break
        }
        self[link] = slot
        return Accepted(event: event, actions: [])
    }

    /// 開いてから `handshakeTimeout` がたった。機器データがまだなら切断として扱う。
    public mutating func handshakeExpired(_ link: Link, _ generation: Generation) -> Accepted {
        let slot = self[link]
        guard slot.generation == generation, slot.phase == .open, !slot.connected else {
            return Accepted(event: nil, actions: [])
        }
        return Accepted(event: .disconnected, actions: [.close(link, generation)])
    }

    /// 中核の準備完了を伝える（出来事ごと）。30 秒続いたら再接続の間隔を最初に戻す。
    public mutating func noteReadiness(_ ready: Bool, at now: Duration) {
        guard ready else {
            readySince = nil
            return
        }
        guard let since = readySince else {
            readySince = now
            return
        }
        if now - since >= Self.stableAfter {
            observer.failures = 0
            writer.failures = 0
        }
    }

    // MARK: - 効果ごとの手順

    private mutating func connectAll() -> [Action] {
        var actions: [Action] = []
        for link in [Link.observer, .writer] where self[link].phase != .open {
            var slot = self[link]
            slot.generation += 1
            slot.phase = .open
            slot.failures = 0
            slot.connected = false
            self[link] = slot
            actions.append(.open(link, slot.generation))
        }
        return actions
    }

    private mutating func disconnectAll() -> [Action] {
        var actions: [Action] = []
        for link in [Link.observer, .writer] {
            var slot = self[link]
            if slot.phase == .open { actions.append(.close(link, slot.generation)) }
            slot.generation += 1
            slot.phase = .idle
            self[link] = slot
        }
        return actions
    }

    private mutating func reconnect(_ link: Link) -> [Action] {
        var slot = self[link]
        guard slot.phase != .waiting else { return [] }
        var actions: [Action] = []
        if slot.phase == .open { actions.append(.close(link, slot.generation)) }
        let delay = Self.reconnectDelays[min(slot.failures, Self.reconnectDelays.count - 1)]
        slot.generation += 1
        slot.phase = .waiting
        slot.failures += 1
        self[link] = slot
        actions.append(.wait(link, slot.generation, delay))
        return actions
    }

    /// 閉じて止める。待ちがあれば無効にする。
    @discardableResult
    private mutating func park(_ link: Link) -> [Action] {
        var slot = self[link]
        let actions: [Action] = slot.phase == .open ? [.close(link, slot.generation)] : []
        if slot.phase != .idle { slot.generation += 1 }
        slot.phase = .idle
        slot.connected = false
        self[link] = slot
        return actions
    }

    private subscript(link: Link) -> Slot {
        get { link == .observer ? observer : writer }
        set {
            switch link {
            case .observer: observer = newValue
            case .writer: writer = newValue
            }
        }
    }
}
