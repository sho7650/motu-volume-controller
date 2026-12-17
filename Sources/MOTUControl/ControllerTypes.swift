import MOTUProtocol

/// 本体への 2 本の接続。音量の状態の正は observer が受け取った値だけ。
public enum Link: String, Equatable, Sendable {
    case observer
    case writer
}

/// 接続の層（Transport）から中核へ渡す出来事。
public enum LinkEvent: Equatable, Sendable {
    /// 認証を終え、機器データの受信を始めた。
    case connected
    case frame(Frame)
    /// プロキシが本体の消失を知らせた（proxyStatus の値 0）。
    case deviceGone
    case disconnected
    case authFailed
}

public struct RequestID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt64

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public var description: String { "#\(rawValue)" }
}

/// 外部（URL・CLI・メニュー・ショートカット）からの依頼 1 件。1 件で 1 段階だけ操作する。
public struct VolumeRequest: Equatable, Sendable {
    public let id: RequestID
    public let command: VolumeCommand
    /// 単調増加の時刻（起動からの経過など）。
    public let receivedAt: Duration

    public init(id: RequestID, command: VolumeCommand, receivedAt: Duration) {
        self.id = id
        self.command = command
        self.receivedAt = receivedAt
    }
}

public enum ControllerEvent: Equatable, Sendable {
    case link(Link, LinkEvent)
    case request(VolumeRequest)
    /// 期限の確認のため、実行側が定期的に送る（例: 250 ms ごと）。
    case tick
    case willSleep
    case didWake
    case passwordChanged
    case capChanged(VolumeCap)
}

public enum ReadinessProblem: Equatable, Sendable {
    case asleep
    case needsPassword
    case connecting(Link)
    /// 受信が途絶えている（受信の途絶の判定より前に、準備完了から外す）。
    case stale(Link)
    case syncing
    case invalidResponse
    case incompatible(String)
}

public enum Readiness: Equatable, Sendable {
    case ready
    case notReady(ReadinessProblem)
}

public enum Refusal: Equatable, Sendable {
    case notReady
    case queueFull
    case rateLimited
    /// ノブなど外部からの変化を検出した直後。上げる依頼と、確認待ちが外部の変化で終わった直後の依頼を断る。
    case externalActivity
    case plan(PlanRefusal)
}

public enum DropReason: Equatable, Sendable {
    /// 受け付けから時間がたちすぎた。古い依頼は実行しない。
    case stale
    /// 状態が不明になった（切断・確認できない書き込み・スリープ）。
    case stateLost
    /// 確認待ちの書き込みが外部の変化と重なった。後続の依頼は前提が崩れたので実行しない。
    case externalChange
}

public enum RequestOutcome: Equatable, Sendable {
    case applied(DeviceWriteMessage.Change)
    /// 確認待ちのあいだに目標と違う値が届いた（ノブ操作など）。その値を正とし、再送しない。
    case superseded(MainVolume)
    case refused(Refusal)
    case dropped(DropReason)
    /// 期限内に反映を確かめられなかった。再送しない。
    case unconfirmed
}

/// 中核が実行側に求めること。中核は入出力を持たず、これを返すだけ。
public enum ControllerEffect: Equatable, Sendable {
    /// 書き込み用の接続から 1 回だけ送る。
    case transmit(DeviceWriteMessage)
    case finish(RequestID, RequestOutcome)
    /// その接続を閉じて、間隔を空けてつなぎ直す。
    case reconnect(Link)
    /// その接続を閉じて止める（パスワード待ち）。`connectAll` で開き直す。
    case close(Link)
    case disconnectAll
    case connectAll
}

public struct ControllerConfig: Equatable, Sendable {
    public var staleAfter: Duration = .milliseconds(500)
    public var confirmTimeout: Duration = .seconds(1)
    public var livenessTimeout: Duration = .seconds(3)
    public var queueLimit = 3
    public var upRateWindow: Duration = .seconds(1)
    public var upRateLimit = 10
    /// 外部からの音量の変化を検出してから、上げる依頼を断る時間。
    public var externalActivityWindow: Duration = .seconds(1)

    public init() {}
}

/// 画面・CLI に見せる状態。
public struct ControllerStatus: Equatable, Sendable {
    public let readiness: Readiness
    public let volume: MainVolume?
    public let mute: MuteState?
    public let cap: VolumeCap

    /// 音量が上限を超えている（本体のノブで上げた、または上限を下げた）。上げる・ミュート解除は断られる。
    public var exceedsCap: Bool {
        guard let volume else { return false }
        return !cap.allows(volume)
    }
}
