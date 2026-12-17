import Testing
@testable import MOTUControl

/// 接続を開く・閉じる・待つを決める。古い接続の出来事は世代で捨てる。
@Suite("接続の管理（世代と再接続の間隔）")
struct LinkSupervisorTests {
    private static func s(_ value: Int) -> Duration { .seconds(value) }

    @Test("connectAll で 2 本を開く")
    func connectAllOpensBoth() {
        var supervisor = LinkSupervisor()
        #expect(supervisor.apply(.connectAll) == [.open(.observer, 1), .open(.writer, 1)])
        // 開いている接続は開き直さない
        #expect(supervisor.apply(.connectAll).isEmpty)
    }

    @Test("再接続の間隔は 1→2→4→8→16→30 秒で、30 秒で止まる")
    func backoffGrows() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        var delays: [Duration] = []
        for _ in 0..<7 {
            let actions = supervisor.apply(.reconnect(.observer))
            guard case .wait(.observer, let generation, let delay) = actions.last else {
                Issue.record("wait がない: \(actions)")
                return
            }
            delays.append(delay)
            #expect(supervisor.waitElapsed(.observer, generation) == [.open(.observer, generation)])
        }
        #expect(delays == [1, 2, 4, 8, 16, 30, 30].map(Self.s))
    }

    @Test("開いている接続を閉じてから待つ。世代が進む")
    func reconnectClosesThenWaits() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        #expect(supervisor.apply(.reconnect(.writer)) == [.close(.writer, 1), .wait(.writer, 2, Self.s(1))])
    }

    @Test("待っているあいだの再接続の求めは重ねない")
    func reconnectWhileWaitingIsIgnored() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        _ = supervisor.apply(.reconnect(.observer))
        #expect(supervisor.apply(.reconnect(.observer)).isEmpty)
    }

    @Test("connected だけでは間隔を戻さない（つながってすぐ落ちる繰り返しを速めない）")
    func connectedAloneKeepsBackoff() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        _ = supervisor.apply(.reconnect(.observer))
        _ = supervisor.waitElapsed(.observer, 2)
        _ = supervisor.apply(.reconnect(.observer))
        _ = supervisor.waitElapsed(.observer, 3)
        #expect(supervisor.accept(.observer, 3, .connected) == .init(event: .connected, actions: []))
        supervisor.noteReadiness(true, at: Self.s(10))
        supervisor.noteReadiness(true, at: Self.s(39))
        #expect(supervisor.apply(.reconnect(.observer)).last == .wait(.observer, 4, Self.s(4)))
    }

    @Test("準備完了が 30 秒続いたら間隔を最初に戻す")
    func stableReadinessResetsBackoff() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        for generation in 2...3 {
            _ = supervisor.apply(.reconnect(.observer))
            _ = supervisor.waitElapsed(.observer, UInt64(generation))
        }
        supervisor.noteReadiness(true, at: Self.s(10))
        supervisor.noteReadiness(false, at: Self.s(20))  // 途中で外れたら数え直す
        supervisor.noteReadiness(true, at: Self.s(25))
        supervisor.noteReadiness(true, at: Self.s(54))
        #expect(supervisor.apply(.reconnect(.observer)).last == .wait(.observer, 4, Self.s(4)))
        _ = supervisor.waitElapsed(.observer, 4)
        supervisor.noteReadiness(true, at: Self.s(60))
        supervisor.noteReadiness(true, at: Self.s(90))
        #expect(supervisor.apply(.reconnect(.observer)).last == .wait(.observer, 5, Self.s(1)))
    }

    @Test("close は開いている接続を閉じて止める。connectAll で開き直す")
    func closeParksLink() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        #expect(supervisor.apply(.close(.writer)) == [.close(.writer, 1)])
        #expect(supervisor.accept(.writer, 1, .disconnected) == .init(event: nil, actions: []))
        #expect(supervisor.apply(.close(.writer)).isEmpty)
        #expect(supervisor.apply(.connectAll) == [.open(.writer, 3)])
        // 待っている接続の close は待ちを無効にする
        _ = supervisor.apply(.reconnect(.observer))
        #expect(supervisor.apply(.close(.observer)).isEmpty)
        #expect(supervisor.waitElapsed(.observer, 2).isEmpty)
    }

    @Test("接続の確立が期限までに終わらなければ切断として扱う")
    func handshakeTimeout() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        #expect(supervisor.handshakeExpired(.observer, 1) == .init(event: .disconnected, actions: [.close(.observer, 1)]))
        // 機器データが届いた接続、古い世代には何もしない
        _ = supervisor.accept(.writer, 1, .connected)
        #expect(supervisor.handshakeExpired(.writer, 1) == .init(event: nil, actions: []))
        #expect(supervisor.handshakeExpired(.writer, 0) == .init(event: nil, actions: []))
    }

    @Test("古い世代の出来事は捨てる")
    func staleGenerationDiscarded() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        _ = supervisor.apply(.reconnect(.observer))
        #expect(supervisor.accept(.observer, 1, .disconnected) == .init(event: nil, actions: []))
        // 待っているあいだは、新しい世代の出来事もまだ届かないはず
        #expect(supervisor.accept(.observer, 2, .connected) == .init(event: nil, actions: []))
        _ = supervisor.waitElapsed(.observer, 2)
        // 新しい接続が開いたあとに、古い接続から遅れて届いた出来事
        #expect(supervisor.accept(.observer, 1, .frame(.init(id: 1, index: 0, value: []))) == .init(event: nil, actions: []))
        #expect(supervisor.accept(.observer, 1, .authFailed) == .init(event: nil, actions: []))
        #expect(supervisor.accept(.observer, 2, .connected) == .init(event: .connected, actions: []))
        // 別の接続の世代とは独立
        #expect(supervisor.accept(.writer, 1, .connected) == .init(event: .connected, actions: []))
    }

    @Test("古い待ちが終わっても開かない")
    func staleWaitIgnored() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        _ = supervisor.apply(.reconnect(.observer))
        _ = supervisor.apply(.disconnectAll)
        #expect(supervisor.waitElapsed(.observer, 2).isEmpty)
    }

    @Test("authFailed は渡し、その接続を閉じて止める（自動では開き直さない）")
    func authFailureStops() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        #expect(supervisor.accept(.observer, 1, .authFailed) == .init(event: .authFailed, actions: [.close(.observer, 1)]))
        #expect(supervisor.accept(.observer, 1, .disconnected) == .init(event: nil, actions: []))
        // パスワードを入れ直すと、止めた接続だけを開く
        #expect(supervisor.apply(.connectAll) == [.open(.observer, 3)])
    }

    @Test("disconnectAll で開いている接続を閉じ、待ちを無効にする")
    func disconnectAllClosesAndCancels() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        _ = supervisor.apply(.reconnect(.writer))
        #expect(supervisor.apply(.disconnectAll) == [.close(.observer, 1)])
        #expect(supervisor.accept(.observer, 1, .frame(.init(id: 1, index: 0, value: []))) == .init(event: nil, actions: []))
        #expect(supervisor.apply(.connectAll) == [.open(.observer, 3), .open(.writer, 4)])
    }

    @Test("connectAll は待ちを打ち切ってすぐ開き、間隔も戻す")
    func connectAllCutsWaitShort() {
        var supervisor = LinkSupervisor()
        _ = supervisor.apply(.connectAll)
        for generation in 2...4 {
            _ = supervisor.apply(.reconnect(.observer))
            _ = supervisor.waitElapsed(.observer, UInt64(generation))
        }
        _ = supervisor.apply(.reconnect(.observer))
        #expect(supervisor.apply(.connectAll) == [.open(.observer, 6)])
        #expect(supervisor.waitElapsed(.observer, 5).isEmpty)
        #expect(supervisor.apply(.reconnect(.observer)).last == .wait(.observer, 7, Self.s(1)))
    }

    @Test("書き込みと結果の通知は接続の管理に関係しない")
    func otherEffectsIgnored() {
        var supervisor = LinkSupervisor()
        #expect(supervisor.apply(.finish(RequestID(1), .unconfirmed)).isEmpty)
    }
}
