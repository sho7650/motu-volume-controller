import Foundation
import MOTUProtocol
import Testing
@testable import MOTUControl

/// 偽の接続で、中核と接続の管理のつなぎ（開く・閉じる・待つ・古い接続の無視）を確かめる。実機には触れない。
@Suite("接続をつないだセッション", .timeLimit(.minutes(1)))
struct DeviceSessionTests {
    /// 開いた接続を記録し、テストから出来事を流せる偽物。
    final class FakeConnector: LinkConnector, @unchecked Sendable {
        struct Opened {
            let link: Link
            let continuation: AsyncStream<LinkEvent>.Continuation
            let closed: Flag
            /// この接続から送った書き込み。
            let sent: Recorder<DeviceWriteMessage>
        }

        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            var isSet: Bool { lock.withLock { value } }
            func set() { lock.withLock { value = true } }
        }

        private let lock = NSLock()
        private var opened: [Opened] = []
        /// false なら、閉じても出来事の列を終えない（閉じたあとに遅れて届く出来事を再現する）。
        private let finishOnClose: Bool

        init(finishOnClose: Bool = true) {
            self.finishOnClose = finishOnClose
        }

        var all: [Opened] { lock.withLock { opened } }

        func connections(_ link: Link) -> [Opened] { all.filter { $0.link == link } }

        func open(_ link: Link) -> LinkConnection {
            let (stream, continuation) = AsyncStream.makeStream(of: LinkEvent.self)
            let flag = Flag()
            let sent = Recorder<DeviceWriteMessage>()
            lock.withLock { opened.append(Opened(link: link, continuation: continuation, closed: flag, sent: sent)) }
            let finishOnClose = finishOnClose
            return LinkConnection(
                events: stream,
                transmit: { sent.append($0) },
                close: {
                    flag.set()
                    if finishOnClose { continuation.finish() }
                }
            )
        }
    }

    final class Recorder<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Value] = []
        var all: [Value] { lock.withLock { values } }
        func append(_ value: Value) { lock.withLock { values.append(value) } }
    }

    private struct Fixture {
        let connector: FakeConnector
        let delays = Recorder<Duration>()
        let session: DeviceSession

        init(finishOnClose: Bool = true) {
            connector = FakeConnector(finishOnClose: finishOnClose)
            let delays = delays
            session = DeviceSession(
                connector: connector,
                cap: .default,
                tickInterval: nil,
                sleep: { delay in
                    // 接続の確立の期限は来ないことにする（期限そのものは LinkSupervisor の試験で確かめる）
                    guard delay != LinkSupervisor.handshakeTimeout else {
                        try? await Task.sleep(for: .seconds(3600))
                        return
                    }
                    delays.append(delay)
                },
                now: { .zero }
            )
        }

        func push(_ link: Link, _ event: LinkEvent, connection index: Int = -1) throws {
            let list = connector.connections(link)
            let target = try #require(index < 0 ? list.last : list[index])
            target.continuation.yield(event)
        }

        func pushInitialData(volume: Int = -45) throws {
            try push(.observer, .connected)
            try push(.writer, .connected)
            for frame in [
                Frame(id: ParameterID.apiVersion, index: 0, value: [0, 10]),
                Frame(id: ParameterID.modelID, index: 0, value: Array("UL5L".utf8) + [0]),
                Frame(id: ParameterID.mainTrim, index: 0, value: [UInt8(-volume)]),
                Frame(id: ParameterID.muteEnable, index: 0, value: [0]),
            ] {
                try push(.observer, .frame(frame))
            }
        }
    }

    /// 非同期の処理が追いつくまで待つ（最大 2 秒）。
    private static func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    @Test("start で 2 本を 1 回ずつ開く")
    func startOpensBoth() async {
        let fixture = Fixture()
        await fixture.session.start()
        #expect(fixture.connector.all.map(\.link) == [.observer, .writer])
        await fixture.session.start()
        #expect(fixture.connector.all.count == 2)
    }

    @Test("監視用の初期データで準備完了になり、音量とミュートが見える")
    func becomesReady() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData(volume: -52)
        #expect(await Self.eventually { await fixture.session.status.readiness == .ready })
        let status = await fixture.session.status
        #expect(status.volume == .decibels(-52))
        #expect(status.mute == .unmuted)
    }

    @Test("切断されたら閉じて 1 秒待ち、開き直す")
    func reconnectsAfterDisconnect() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData()
        #expect(await Self.eventually { await fixture.session.status.readiness == .ready })

        try fixture.push(.observer, .disconnected)
        #expect(await Self.eventually { fixture.connector.connections(.observer).count == 2 })
        #expect(fixture.delays.all == [.seconds(1)])
        #expect(fixture.connector.connections(.observer)[0].closed.isSet)
        #expect(await fixture.session.status.volume == nil)
    }

    @Test("閉じた古い接続から遅れて届いた値は使わない")
    func ignoresOldConnection() async throws {
        let fixture = Fixture(finishOnClose: false)
        await fixture.session.start()
        try fixture.pushInitialData()
        try fixture.push(.observer, .disconnected)
        #expect(await Self.eventually { fixture.connector.connections(.observer).count == 2 })

        // 古い接続（1 本目）の値。世代が違うので捨てられる
        try fixture.push(.observer, .connected, connection: 0)
        try fixture.push(.observer, .frame(Frame(id: ParameterID.mainTrim, index: 0, value: [10])), connection: 0)
        // 新しい接続が同期したことを、出来事の処理の区切りとして使う
        try fixture.push(.observer, .connected)
        try fixture.push(.observer, .frame(Frame(id: ParameterID.mainTrim, index: 0, value: [50])))
        #expect(await Self.eventually { await fixture.session.status.volume == .decibels(-50) })
        #expect(await fixture.session.status.volume == .decibels(-50))
    }

    @Test("スリープで 2 本とも閉じ、復帰で開き直す")
    func sleepAndWake() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData()
        #expect(await Self.eventually { await fixture.session.status.readiness == .ready })

        await fixture.session.willSleep()
        #expect(fixture.connector.all.allSatisfy { $0.closed.isSet })
        #expect(await fixture.session.status.readiness == .notReady(.asleep))

        await fixture.session.didWake()
        #expect(fixture.connector.all.count == 4)
        #expect(fixture.delays.all.isEmpty)
    }

    @Test("認証に失敗したら閉じて止め、パスワードを入れ直すまで開かない")
    func authFailureStopsUntilPasswordChanged() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.push(.observer, .authFailed)
        #expect(await Self.eventually { fixture.connector.connections(.observer)[0].closed.isSet })
        #expect(await fixture.session.status.readiness == .notReady(.needsPassword))
        #expect(fixture.connector.connections(.observer).count == 1)

        await fixture.session.passwordChanged()
        #expect(fixture.connector.connections(.observer).count == 2)
    }

    @Test("パスワード待ちのあいだに落ちた接続も、入れ直したら開き直す")
    func reopensLinkDroppedWhileNeedingPassword() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData()
        #expect(await Self.eventually { await fixture.session.status.readiness == .ready })

        try fixture.push(.observer, .authFailed)
        // 2 本の出来事は別々の列で届くので、順番をそろえる
        #expect(await Self.eventually { await fixture.session.status.readiness == .notReady(.needsPassword) })
        try fixture.push(.writer, .disconnected)
        #expect(await Self.eventually { fixture.connector.connections(.writer)[0].closed.isSet })
        #expect(fixture.delays.all.isEmpty)

        await fixture.session.passwordChanged()
        #expect(fixture.connector.connections(.observer).count == 2)
        #expect(fixture.connector.connections(.writer).count == 2)
    }

    @Test("本体の消失（deviceGone）で閉じて待ち、開き直す")
    func reconnectsAfterDeviceGone() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData()
        try fixture.push(.writer, .deviceGone)
        #expect(await Self.eventually { fixture.connector.connections(.writer).count == 2 })
        #expect(fixture.connector.connections(.writer)[0].closed.isSet)
        #expect(fixture.delays.all == [.seconds(1)])
        #expect(await fixture.session.status.readiness == .notReady(.connecting(.writer)))
    }

    @Test("準備完了でなければ依頼を断り、何も送らない")
    func requestRefusedWhenNotReady() async {
        let fixture = Fixture()
        await fixture.session.start()
        #expect(await fixture.session.request(.mute) == .refused(.notReady))
        #expect(fixture.connector.all.allSatisfy { $0.sent.all.isEmpty })
    }

    @Test("ミュートの依頼は書き込み用の接続から 1 回だけ送り、監視用に届いたら反映済みで終える")
    func muteRequestApplied() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData()
        #expect(await Self.eventually { await fixture.session.status.readiness == .ready })

        let session = fixture.session
        let outcome = Task { await session.request(.mute) }
        let writer = try #require(fixture.connector.connections(.writer).last)
        #expect(await Self.eventually { writer.sent.all.count == 1 })
        let sent = try #require(writer.sent.all.first)
        #expect(sent.change == .mute(from: .unmuted, to: .muted))
        #expect(sent.bytes == [0x13, 0x9B, 0x00, 0x00, 0x00, 0x01, 0x01])
        #expect(try #require(fixture.connector.connections(.observer).last).sent.all.isEmpty)

        try fixture.push(.observer, .frame(Frame(id: ParameterID.muteEnable, index: 0, value: [1])))
        #expect(await outcome.value == .applied(.mute(from: .unmuted, to: .muted)))
        #expect(await fixture.session.status.mute == .muted)
        #expect(writer.sent.all.count == 1)
    }

    @Test("確認待ちのまま stop したら、送った依頼は未確認で終える（送り直さない）")
    func stopFinishesPendingRequest() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        try fixture.pushInitialData()
        #expect(await Self.eventually { await fixture.session.status.readiness == .ready })

        let session = fixture.session
        let outcome = Task { await session.request(.mute) }
        let writer = try #require(fixture.connector.connections(.writer).last)
        #expect(await Self.eventually { writer.sent.all.count == 1 })
        await session.stop()
        #expect(await outcome.value == .unconfirmed)
        #expect(await session.request(.mute) == .refused(.notReady))
        #expect(writer.sent.all.count == 1)
    }

    @Test("stop で閉じ、その後は開き直さない")
    func stopClosesEverything() async throws {
        let fixture = Fixture()
        await fixture.session.start()
        await fixture.session.stop()
        #expect(fixture.connector.all.allSatisfy { $0.closed.isSet })
        await fixture.session.start()
        #expect(fixture.connector.all.count == 2)
    }

    @Test("状態が変わるたびに通知する")
    func publishesStatusChanges() async throws {
        let connector = FakeConnector()
        let statuses = Recorder<ControllerStatus>()
        let session = DeviceSession(
            connector: connector, cap: .default, tickInterval: nil,
            sleep: { delay in
                if delay == LinkSupervisor.handshakeTimeout { try? await Task.sleep(for: .seconds(3600)) }
            },
            now: { .zero }, onStatus: { statuses.append($0) }
        )
        await session.start()
        let observer = try #require(connector.connections(.observer).last)
        observer.continuation.yield(.connected)
        observer.continuation.yield(.frame(Frame(id: ParameterID.meters, index: 0, value: [1])))
        observer.continuation.yield(.frame(Frame(id: ParameterID.meters, index: 0, value: [2])))
        observer.continuation.yield(.frame(Frame(id: ParameterID.mainTrim, index: 0, value: [45])))
        #expect(await Self.eventually { statuses.all.last?.volume == .decibels(-45) })
        // 開始時・監視用の接続・音量の 3 回。メーターだけのフレームでは状態が変わらないので通知しない
        #expect(statuses.all.count == 3)
    }
}
