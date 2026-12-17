import MOTUProtocol

/// 制御の中核。入出力を持たない値で、出来事を受けて「次の状態」と「実行してほしいこと」を返す。
///
/// 安全規則（ADR-0003）はすべてここで判定する:
/// - 準備完了（両方の接続、音量・ミュート・互換性がそろい、受信が途絶えていない）でなければ書き込まない
/// - 依頼は直列に 1 件ずつ。確認待ちのあいだは次を送らない。キューは上限つき、古い依頼は捨てる
/// - 送るのは 1 回だけ。確認できなければ再送せず、状態を不明にして読み直す
/// - 接続・再接続・スリープからの復帰では書き込まない
public struct ControllerCore: Equatable, Sendable {
    public struct Transition: Equatable, Sendable {
        public let core: ControllerCore
        public let effects: [ControllerEffect]
    }

    struct LinkState: Equatable, Sendable {
        var connected = false
        var lastFrameAt: Duration?
    }

    struct InFlight: Equatable, Sendable {
        let request: VolumeRequest
        let message: DeviceWriteMessage
        let deadline: Duration
    }

    public let config: ControllerConfig
    private(set) var cap: VolumeCap
    private(set) var now: Duration = .zero
    private(set) var observer = LinkState()
    private(set) var writer = LinkState()
    private(set) var snapshot = DeviceSnapshot()
    private(set) var asleep = false
    private(set) var needsPassword = false
    private(set) var queue: [VolumeRequest] = []
    private(set) var inFlight: InFlight?
    private(set) var upTimes: [Duration] = []
    /// 確認待ちが外部の変化で終わったとき、元の期限まで次を送らない（遅れて届く書き込みと重ねないため）。
    private(set) var holdUntil: Duration?
    private(set) var lastExternalChangeAt: Duration?

    public init(cap: VolumeCap, config: ControllerConfig = ControllerConfig()) {
        self.cap = cap
        self.config = config
    }

    public var status: ControllerStatus {
        ControllerStatus(
            readiness: readiness,
            volume: observer.connected ? snapshot.mainVolume : nil,
            mute: observer.connected ? snapshot.mute : nil,
            cap: cap
        )
    }

    public func handle(_ event: ControllerEvent, now: Duration) -> Transition {
        var next = self
        next.now = max(self.now, now)
        var effects: [ControllerEffect] = []
        // 期限の確認を出来事の前にも行う。沈黙のあとに届いたフレームで接続を生き返らせないため。
        next.checkDeadlines(effects: &effects)
        next.apply(event, effects: &effects)
        next.checkDeadlines(effects: &effects)
        if next.readiness != .ready, next.inFlight != nil || !next.queue.isEmpty {
            next.loseState(effects: &effects)
        }
        next.pump(effects: &effects)
        return Transition(core: next, effects: effects)
    }

    // MARK: - 準備完了の判定

    var readiness: Readiness {
        if asleep { return .notReady(.asleep) }
        if needsPassword { return .notReady(.needsPassword) }
        if !observer.connected { return .notReady(.connecting(.observer)) }
        if !writer.connected { return .notReady(.connecting(.writer)) }
        if isSilent(observer) { return .notReady(.stale(.observer)) }
        if isSilent(writer) { return .notReady(.stale(.writer)) }
        if !snapshot.decodeErrors.isEmpty { return .notReady(.invalidResponse) }
        if let problem = snapshot.compatibilityProblem { return .notReady(.incompatible(problem)) }
        if !snapshot.isComplete { return .notReady(.syncing) }
        return .ready
    }

    // MARK: - 出来事の反映（self は handle の中の作業用コピー）

    private mutating func apply(_ event: ControllerEvent, effects: inout [ControllerEffect]) {
        switch event {
        case .link(let link, let linkEvent):
            applyLink(link, linkEvent, effects: &effects)
        case .request(let request):
            accept(request, effects: &effects)
        case .tick:
            break
        case .willSleep:
            asleep = true
            loseState(effects: &effects)
            observer = LinkState()
            writer = LinkState()
            effects.append(.disconnectAll)
        case .didWake:
            asleep = false
            if !needsPassword { effects.append(.connectAll) }
        case .passwordChanged:
            needsPassword = false
            if !asleep { effects.append(.connectAll) }
        case .capChanged(let newCap):
            cap = newCap
        }
    }

    private mutating func applyLink(_ link: Link, _ event: LinkEvent, effects: inout [ControllerEffect]) {
        // スリープ中は接続を切っている。遅れて届いた出来事は反映しない。
        guard !asleep else { return }
        switch event {
        case .connected:
            if state(of: link).connected {
                // 切断の通知なしに接続し直した。それまでの確認待ちとキューは前提を失う。
                set(link, LinkState())
                if link == .observer { snapshot = DeviceSnapshot() }
                loseState(effects: &effects)
            }
            set(link, LinkState(connected: true, lastFrameAt: now))
            if link == .observer { snapshot = DeviceSnapshot() }
        case .frame(let frame):
            guard state(of: link).connected else { return }
            set(link, LinkState(connected: true, lastFrameAt: now))
            if link == .observer { observe(frame, effects: &effects) }
        case .deviceGone, .disconnected:
            drop(link, effects: &effects)
        case .authFailed:
            needsPassword = true
            loseState(effects: &effects)
            set(link, LinkState())
            if link == .observer { snapshot = DeviceSnapshot() }
        }
    }

    private mutating func observe(_ frame: Frame, effects: inout [ControllerEffect]) {
        let previousVolume = snapshot.mainVolume
        snapshot = snapshot.applying(frame)
        guard snapshot.decodeErrors.isEmpty else {
            drop(.observer, effects: &effects)
            return
        }
        guard frame.index == 0 else { return }
        if frame.id == ParameterID.mainTrim, let previousVolume, let latest = snapshot.mainVolume, latest != previousVolume {
            volumeChanged(to: latest, effects: &effects)
        }
        if frame.id == ParameterID.muteEnable, let flight = inFlight,
           case .mute(_, let target) = flight.message.change, snapshot.mute == target
        {
            finish(flight.request.id, .applied(flight.message.change), effects: &effects)
        }
    }

    /// 監視用で音量の変化を受けた。自分の書き込みの反映か、外部（ノブ・CueMix）の変化かを分ける。
    private mutating func volumeChanged(to latest: MainVolume, effects: inout [ControllerEffect]) {
        if let flight = inFlight, case .mainVolume(_, let target) = flight.message.change {
            if latest == target {
                finish(flight.request.id, .applied(flight.message.change), effects: &effects)
                return
            }
            // 外部の変化と重なった。書き込みは遅れて反映されうるので、元の期限まで次を送らない。
            finish(flight.request.id, .superseded(latest), effects: &effects)
            holdUntil = flight.deadline
            for request in queue {
                effects.append(.finish(request.id, .dropped(.externalChange)))
            }
            queue = []
        }
        lastExternalChangeAt = now
    }

    /// 接続を失った（切断・本体の消失・受信の途絶・解読できない値）。状態を捨て、必要ならつなぎ直す。
    private mutating func drop(_ link: Link, effects: inout [ControllerEffect]) {
        set(link, LinkState())
        if link == .observer { snapshot = DeviceSnapshot() }
        loseState(effects: &effects)
        closeOrReconnect(link, effects: &effects)
    }

    /// 落ちた接続の後始末。スリープ中は disconnectAll で閉じ済み。
    /// パスワード待ちなら閉じて止め、入れ直したときの connectAll で開き直せるようにする。
    private func closeOrReconnect(_ link: Link, effects: inout [ControllerEffect]) {
        guard !asleep else { return }
        effects.append(needsPassword ? .close(link) : .reconnect(link))
    }

    /// 確認待ちを未確認で終え、キューを捨てる。
    /// 確認待ちがあった場合、その書き込みが反映されたかわからないので、監視用の状態も捨てて読み直す。
    private mutating func loseState(effects: inout [ControllerEffect]) {
        if let flight = inFlight {
            finish(flight.request.id, .unconfirmed, effects: &effects)
            if observer.connected {
                set(.observer, LinkState())
                snapshot = DeviceSnapshot()
                closeOrReconnect(.observer, effects: &effects)
            }
        }
        for request in queue {
            effects.append(.finish(request.id, .dropped(.stateLost)))
        }
        queue = []
    }

    // MARK: - 依頼

    private mutating func accept(_ request: VolumeRequest, effects: inout [ControllerEffect]) {
        guard readiness == .ready else {
            effects.append(.finish(request.id, .refused(.notReady)))
            return
        }
        guard holdUntil == nil else {
            effects.append(.finish(request.id, .refused(.externalActivity)))
            return
        }
        guard queue.count < config.queueLimit else {
            effects.append(.finish(request.id, .refused(.queueFull)))
            return
        }
        queue.append(request)
    }

    private mutating func pump(effects: inout [ControllerEffect]) {
        while inFlight == nil, holdUntil == nil, readiness == .ready, !queue.isEmpty {
            let request = queue.removeFirst()
            // 受け付け時刻が未来（時計の取り違え）の依頼も、古い依頼と同じく実行しない。
            if request.receivedAt > now || now - request.receivedAt > config.staleAfter {
                effects.append(.finish(request.id, .dropped(.stale)))
                continue
            }
            start(request, effects: &effects)
        }
    }

    private mutating func start(_ request: VolumeRequest, effects: inout [ControllerEffect]) {
        // 準備完了なら値はそろっている。そろっていなければ送らずに断る（依頼を終えずに残さない）
        guard let volume = snapshot.mainVolume, let mute = snapshot.mute else {
            effects.append(.finish(request.id, .refused(.notReady)))
            return
        }
        switch WritePlanner.plan(request.command, volume: volume, mute: mute, cap: cap) {
        case .failure(let refusal):
            effects.append(.finish(request.id, .refused(.plan(refusal))))
        case .success(let message):
            if case .mainVolume(let from, let target) = message.change, isLouder(target, than: from) {
                if let changedAt = lastExternalChangeAt, now - changedAt < config.externalActivityWindow {
                    effects.append(.finish(request.id, .refused(.externalActivity)))
                    return
                }
                upTimes = upTimes.filter { now - $0 < config.upRateWindow }
                guard upTimes.count < config.upRateLimit else {
                    effects.append(.finish(request.id, .refused(.rateLimited)))
                    return
                }
                upTimes.append(now)
            }
            inFlight = InFlight(request: request, message: message, deadline: now + config.confirmTimeout)
            effects.append(.transmit(message))
        }
    }

    private mutating func finish(_ id: RequestID, _ outcome: RequestOutcome, effects: inout [ControllerEffect]) {
        if inFlight?.request.id == id { inFlight = nil }
        effects.append(.finish(id, outcome))
    }

    // MARK: - 期限

    private mutating func checkDeadlines(effects: inout [ControllerEffect]) {
        if let deadline = inFlight?.deadline, now > deadline {
            loseState(effects: &effects)
        }
        if let hold = holdUntil, now > hold {
            holdUntil = nil
        }
        for link in [Link.observer, .writer] where state(of: link).connected && isSilent(state(of: link)) {
            drop(link, effects: &effects)
        }
    }

    // MARK: - 補助

    private func isSilent(_ linkState: LinkState) -> Bool {
        guard linkState.connected, let last = linkState.lastFrameAt else { return false }
        return now - last > config.livenessTimeout
    }

    private func state(of link: Link) -> LinkState {
        link == .observer ? observer : writer
    }

    private mutating func set(_ link: Link, _ newState: LinkState) {
        switch link {
        case .observer: observer = newState
        case .writer: writer = newState
        }
    }

    private func isLouder(_ target: MainVolume, than current: MainVolume) -> Bool {
        guard let targetRaw = target.raw, let currentRaw = current.raw else { return false }
        return targetRaw < currentRaw
    }
}
