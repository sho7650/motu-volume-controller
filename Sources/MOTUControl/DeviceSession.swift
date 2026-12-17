import MOTUProtocol

/// 本体への接続を 1 本開く。実装は MOTUTransport（実機）とテストの偽物。
public protocol LinkConnector: Sendable {
    /// 接続を開く。出来事の列は、接続が終わると `.disconnected` を最後に出して終わる。
    func open(_ link: Link) -> LinkConnection
}

public struct LinkConnection: Sendable {
    public let events: AsyncStream<LinkEvent>
    /// 書き込みを 1 回送る。失敗したら接続を閉じる（出来事の列は `.disconnected` で終わる）。再送はしない。
    public let transmit: @Sendable (DeviceWriteMessage) -> Void
    public let close: @Sendable () -> Void

    public init(
        events: AsyncStream<LinkEvent>,
        transmit: @escaping @Sendable (DeviceWriteMessage) -> Void,
        close: @escaping @Sendable () -> Void
    ) {
        self.events = events
        self.transmit = transmit
        self.close = close
    }
}

/// ログ・画面に出す出来事。認証情報は含めない。
public enum SessionNote: Equatable, Sendable {
    case opened(Link)
    case closed(Link)
    case waiting(Link, Duration)
    case outcome(RequestID, RequestOutcome)
    /// 書き込み用の接続に送信を渡した（送信の成否はここでは分からない。失敗すると接続が閉じる）。
    case transmitted(DeviceWriteMessage.Change)
    /// 中核が書き込みを求めたが、書き込み用の接続が開いていない。送らない（中核は期限で確認できずに状態を読み直す）。
    case transmitUnavailable
}

/// 中核（ControllerCore）と接続の管理（LinkSupervisor）を実際の接続・時計につなぐ。
///
/// 判断はすべて中核と接続の管理が行い、ここは決まったことを実行するだけ。
public actor DeviceSession {
    private struct OpenConnection {
        let generation: LinkSupervisor.Generation
        let connection: LinkConnection
        let reader: Task<Void, Never>
        /// 期限までに機器データが届かなければ切断として扱う見張り。
        let handshake: Task<Void, Never>
    }

    private let connector: any LinkConnector
    private let tickInterval: Duration?
    private let sleep: @Sendable (Duration) async -> Void
    private let now: @Sendable () -> Duration
    private let onStatus: @Sendable (ControllerStatus) -> Void
    private let onNote: @Sendable (SessionNote) -> Void

    private var core: ControllerCore
    private var supervisor = LinkSupervisor()
    private var connections: [Link: OpenConnection] = [:]
    private var ticker: Task<Void, Never>?
    /// 接続ごとの再接続の待ち。新しい待ちは古い待ちを置き換える（長く動かしても溜まらない）。
    private var waits: [Link: Task<Void, Never>] = [:]
    private var lastPublished: ControllerStatus?
    private var started = false
    private var stopped = false
    private var lastRequestID: UInt64 = 0
    /// 結果を待っている依頼。中核はすべての依頼を必ず finish で終える。
    private var pending: [RequestID: CheckedContinuation<RequestOutcome, Never>] = [:]

    /// - Parameters:
    ///   - tickInterval: 期限の確認の間隔。nil なら定期の確認をしない（テスト用）。
    ///   - now: 単調増加の時刻。省略時は ContinuousClock の経過時間。
    public init(
        connector: any LinkConnector,
        cap: VolumeCap,
        config: ControllerConfig = ControllerConfig(),
        tickInterval: Duration? = .milliseconds(250),
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: (@Sendable () -> Duration)? = nil,
        onStatus: @escaping @Sendable (ControllerStatus) -> Void = { _ in },
        onNote: @escaping @Sendable (SessionNote) -> Void = { _ in }
    ) {
        self.connector = connector
        self.core = ControllerCore(cap: cap, config: config)
        self.tickInterval = tickInterval
        self.sleep = sleep
        if let now {
            self.now = now
        } else {
            let origin = ContinuousClock.now
            self.now = { ContinuousClock.now - origin }
        }
        self.onStatus = onStatus
        self.onNote = onNote
    }

    deinit {
        // stop を呼ばずに手放されても、接続と定期の処理を残さない
        ticker?.cancel()
        waits.values.forEach { $0.cancel() }
        for open in connections.values {
            open.connection.close()
            open.reader.cancel()
            open.handshake.cancel()
        }
    }

    public var status: ControllerStatus { core.status }

    /// 2 本の接続を開く。接続しても書き込みはしない。2 回目以降と stop のあとは何もしない。
    public func start() {
        guard !started, !stopped else { return }
        started = true
        perform(.connectAll)
        if let tickInterval {
            let sleep = sleep
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    await sleep(tickInterval)
                    guard let self else { return }
                    await self.handle(.tick)
                }
            }
        }
        publishIfChanged()
    }

    /// すべての接続を閉じて終える。再開はしない。
    public func stop() {
        guard !stopped else { return }
        stopped = true
        perform(.disconnectAll)
        // 送った書き込みは反映を確かめられないので unconfirmed、まだ送っていない依頼は stateLost で終える。送り直さない
        let sentID = core.inFlight?.request.id
        for (id, continuation) in pending {
            continuation.resume(returning: id == sentID ? .unconfirmed : .dropped(.stateLost))
        }
        pending = [:]
        ticker?.cancel()
        ticker = nil
        waits.values.forEach { $0.cancel() }
        waits = [:]
    }

    public func willSleep() { handle(.willSleep) }

    public func didWake() { handle(.didWake) }

    /// パスワード（接続の実装が読むハッシュ）を入れ直した。
    public func passwordChanged() { handle(.passwordChanged) }

    public func capChanged(_ cap: VolumeCap) { handle(.capChanged(cap)) }

    /// 依頼を 1 件出し、結果を待つ。判定はすべて中核が行う（準備完了・上限・ミュートの規則・直列・頻度）。
    public func request(_ command: VolumeCommand) async -> RequestOutcome {
        guard started, !stopped else { return .refused(.notReady) }
        lastRequestID += 1
        let id = RequestID(lastRequestID)
        return await withCheckedContinuation { continuation in
            pending[id] = continuation
            handle(.request(VolumeRequest(id: id, command: command, receivedAt: now())))
        }
    }

    // MARK: - 出来事

    private func handle(_ event: ControllerEvent) {
        guard !stopped else { return }
        let time = now()
        let transition = core.handle(event, now: time)
        core = transition.core
        transition.effects.forEach(perform)
        supervisor.noteReadiness(core.status.readiness == .ready, at: time)
        publishIfChanged()
    }

    private func linkEvent(_ link: Link, _ generation: LinkSupervisor.Generation, _ event: LinkEvent) {
        guard !stopped else { return }
        apply(supervisor.accept(link, generation, event), link)
    }

    private func handshakeExpired(_ link: Link, _ generation: LinkSupervisor.Generation) {
        guard !stopped else { return }
        apply(supervisor.handshakeExpired(link, generation), link)
    }

    private func apply(_ accepted: LinkSupervisor.Accepted, _ link: Link) {
        accepted.actions.forEach(execute)
        if let event = accepted.event {
            handle(.link(link, event))
        }
    }

    private func waitElapsed(_ link: Link, _ generation: LinkSupervisor.Generation) {
        guard !stopped else { return }
        supervisor.waitElapsed(link, generation).forEach(execute)
    }

    // MARK: - 実行

    private func perform(_ effect: ControllerEffect) {
        switch effect {
        case .transmit(let message):
            // 開いている書き込み用の接続は、接続の管理の現在の世代のものだけ（閉じると connections から外す）
            guard let writer = connections[.writer] else {
                onNote(.transmitUnavailable)
                return
            }
            writer.connection.transmit(message)
            onNote(.transmitted(message.change))
        case .finish(let id, let outcome):
            onNote(.outcome(id, outcome))
            pending.removeValue(forKey: id)?.resume(returning: outcome)
        case .reconnect, .close, .connectAll, .disconnectAll:
            supervisor.apply(effect).forEach(execute)
        }
    }

    private func execute(_ action: LinkSupervisor.Action) {
        switch action {
        case .open(let link, let generation):
            closeConnection(link)
            let connection = connector.open(link)
            let reader = Task { [weak self] in
                for await event in connection.events {
                    await self?.linkEvent(link, generation, event)
                }
            }
            let sleep = sleep
            let handshake = Task { [weak self] in
                await sleep(LinkSupervisor.handshakeTimeout)
                guard !Task.isCancelled else { return }
                await self?.handshakeExpired(link, generation)
            }
            connections[link] = OpenConnection(
                generation: generation, connection: connection, reader: reader, handshake: handshake
            )
            onNote(.opened(link))
        case .close(let link, let generation):
            guard connections[link]?.generation == generation else { return }
            closeConnection(link)
        case .wait(let link, let generation, let delay):
            onNote(.waiting(link, delay))
            let sleep = sleep
            waits[link]?.cancel()
            waits[link] = Task { [weak self] in
                await sleep(delay)
                guard !Task.isCancelled else { return }
                await self?.waitElapsed(link, generation)
            }
        }
    }

    private func closeConnection(_ link: Link) {
        guard let open = connections.removeValue(forKey: link) else { return }
        open.connection.close()
        open.reader.cancel()
        open.handshake.cancel()
        onNote(.closed(link))
    }

    private func publishIfChanged() {
        let current = core.status
        guard current != lastPublished else { return }
        lastPublished = current
        onStatus(current)
    }
}
