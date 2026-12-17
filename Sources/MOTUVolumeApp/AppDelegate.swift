import AppKit
import MOTUControl
import MOTULocalControl
import MOTUProtocol
import MOTUTransport
import os
import Security

/// アプリの起動から終了まで。本体の検出、Keychain、セッション、スリープの通知をつなぐ。
///
/// 操作は 1 段階ずつ依頼する。スライダーは目標を決めるだけで、判定（準備完了・上限・ミュートの規則・直列・頻度）は
/// すべて中核が行う。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let discoveryRetry: Duration = .seconds(5)
    /// スライダーで上げるときの 1 段ごとの間隔。中核の頻度の制限（1 秒に 10 段）より遅くする。
    private static let upPause: Duration = .milliseconds(150)

    private let menu = StatusMenu()
    private let hashBox = LockedBox<PasswordHash>()
    private let tokenBox = LockedBox<ControlToken>()
    /// ログの subsystem はアプリのバンドル ID。
    private static let logSubsystem = Bundle.main.bundleIdentifier ?? "motu-volume"
    private let urlLog = Logger(subsystem: logSubsystem, category: "url")
    private let cliLog = Logger(subsystem: logSubsystem, category: "cli")
    /// 接続・書き込み・準備状態・スリープ。長時間の検証で、書き込みの有無を後から確かめるため（認証の情報は出さない）。
    private let sessionLog = Logger(subsystem: logSubsystem, category: "session")
    /// CLI（motu-vol）の依頼を待ち受けるソケット。
    private var controlServer: LocalControlServer?
    private var session: DeviceSession?
    private var keychain: KeychainItem?
    private lazy var tokenKeychain = KeychainItem(
        service: bundleID, account: "url-token", label: "MOTU Volume Controller（URL のトークン）"
    )
    private var statusTask: Task<Void, Never>?
    private var latestStatus: ControllerStatus?
    /// スライダーの目標。ドラッグ中に変わり、着くか止まったら nil。
    private var seekTarget: Int?
    private var seekTask: Task<Void, Never>?
    /// 最後に前面にいたほかのアプリ。URL で前面に出されたら、ここへ前面を返す（U7）。
    private var previousFrontApp: NSRunningApplication?
    private var discoveryTask: Task<Void, Never>?

    private var bundleID: String { Self.logSubsystem }

    /// URL でアプリが起動されたときも、最初の URL より先にトークンを読んでおく。
    func applicationWillFinishLaunching(_ notification: Notification) {
        loadToken()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.onSlide = { [weak self] value in self?.slide(to: value) }
        menu.onMute = { [weak self] muted in self?.run([muted ? .mute : .unmute]) }
        menu.onSetPassword = { [weak self] in self?.setPassword() }
        menu.onURLSettings = { [weak self] in self?.showURLSettings() }
        menu.onQuit = { [weak self] in self?.quit() }
        menu.onLoginItem = { [weak self] enabled in self?.setLoginItem(enabled) }
        menu.onWillOpen = { [weak self] in self?.refreshLoginItem() }
        menu.show(.deviceNotFound(language: appLanguage))
        // ほかの MOTU Volume が動いていれば、本体につながずに終える（2 つが同時に書き込むと、上げる速さの制限が
        // プロセスごとになり、実質 2 倍になるため）。
        guard startControlServer() else {
            NSApp.terminate(nil)
            return
        }
        observeSleep()
        observeFrontApp()
        discoveryTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let serial = DeviceLocator.findUltraLite()?.serial {
                    self.start(serial: serial)
                    return
                }
                try? await Task.sleep(for: Self.discoveryRetry)
            }
        }
    }

    // MARK: - 開始と終了

    /// どの経路で終了しても（メニュー・AppleEvent・ログアウト）、ソケットのファイルを消す。
    func applicationWillTerminate(_ notification: Notification) {
        controlServer?.stop()
    }

    private func start(serial: String) {
        let keychain = KeychainItem(
            service: bundleID, account: serial, label: "MOTU Volume Controller（本体のパスワードのハッシュ）"
        )
        self.keychain = keychain
        do {
            hashBox.set(try keychain.load(PasswordHash.init(keychainData:)))
        } catch {
            menu.note = Self.describe(error)
        }
        let hashBox = hashBox
        guard let connector = try? ProxyLinkConnector(url: DeviceLocator.proxyURL(serial: serial), passwordHash: { hashBox.get() })
        else { return }

        let (statuses, continuation) = AsyncStream.makeStream(of: ControllerStatus.self)
        let sessionLog = sessionLog
        let session = DeviceSession(
            connector: connector, cap: .default,
            onStatus: { continuation.yield($0) },
            onNote: { note in sessionLog.notice("\(note.logText, privacy: .public)") }
        )
        self.session = session
        statusTask = Task { [weak self] in
            for await status in statuses {
                if status.readiness != self?.latestStatus?.readiness {
                    sessionLog.notice("\(StatusPresentation(status).connectionLine, privacy: .public)")
                }
                let previous = self?.latestStatus
                self?.latestStatus = status
                self?.menu.show(StatusPresentation(status, language: appLanguage))
                // どこで変わっても（ノブ・TourBox・Stream Deck・CLI・メニュー）、準備完了どうしの変化なら ↑↓ を出す。
                if previous?.readiness == .ready, status.readiness == .ready,
                   let trend = VolumeTrend.between(previous?.volume, status.volume) {
                    self?.menu.flash(trend)
                }
            }
        }
        Task { await session.start() }
    }

    private func quit() {
        discoveryTask?.cancel()
        controlServer?.stop()
        let session = session
        Task {
            await session?.stop()
            NSApp.terminate(nil)
        }
    }

    // MARK: - 操作

    /// スライダーの目標を更新し、向かっている途中でなければ 1 段ずつ向かい始める。
    private func slide(to value: Double) {
        guard let session, let status = latestStatus, status.readiness == .ready, let volume = status.volume else {
            menu.resync()
            return
        }
        seekTarget = VolumeSlider.target(value, cap: status.cap)
        menu.holdsSlider = true
        guard seekTask == nil else { return }
        seekTask = Task { [weak self] in
            let outcome = await VolumeSlider.seek(
                from: volume,
                target: { self?.seekTarget },
                pauseBeforeUp: { try? await Task.sleep(for: Self.upPause) },
                request: { await session.request($0) }
            )
            guard let self else { return }
            menu.note = outcome.flatMap { OutcomeText.note(for: $0, language: appLanguage) }
            seekTarget = nil
            seekTask = nil
            menu.holdsSlider = false
        }
    }

    /// 1 段ずつ順に依頼する。途中で断られたら残りは出さない。
    private func run(_ commands: [VolumeCommand]) {
        Task { _ = await perform(commands) }
    }

    /// 1 段ずつ順に依頼し、最後の結果を返す。途中で断られたら残りは出さない。
    private func perform(_ commands: [VolumeCommand]) async -> RequestOutcome {
        guard let session else {
            menu.note = OutcomeText.note(for: .refused(.notReady), language: appLanguage)
            return .refused(.notReady)
        }
        var last = RequestOutcome.refused(.notReady)
        for command in commands {
            last = await session.request(command)
            menu.note = OutcomeText.note(for: last, language: appLanguage)
            guard case .applied = last else {
                menu.resync()
                return last
            }
        }
        return last
    }

    // MARK: - CLI（Raycast・ターミナル）

    /// - Returns: ほかの MOTU Volume がすでに待ち受けていれば false（このアプリは続けない）。
    ///   それ以外の失敗では、CLI なしで続ける。
    private func startControlServer() -> Bool {
        let server = LocalControlServer { [weak self] line in
            await self?.handleControl(line) ?? "error not-ready " + t("終了中です", "Quitting")
        }
        do {
            try server.start()
            controlServer = server
            return true
        } catch .alreadyRunning {
            cliLog.error("ほかの MOTU Volume が起動しているため終了する")
            return false
        } catch {
            cliLog.error("ソケットを開けない: \(String(describing: error), privacy: .public)")
            menu.note = t("CLI の受け付けを始められませんでした（\(Self.describe(error))）", "Couldn't start accepting CLI requests (\(Self.describe(error)))")
            return true
        }
    }

    /// 1 行の依頼を解釈して実行し、1 行の返事を返す。判定は中核が行う。
    private func handleControl(_ line: String) async -> String {
        switch ControlLine.parse(line) {
        case .failure(let rejection):
            cliLog.notice("CLI の依頼を拒否: \(String(describing: rejection), privacy: .public)")
            return ControlLine.reply(rejection: rejection, language: appLanguage)
        case .success(.status):
            return ControlLine.reply(status: latestStatus, language: appLanguage)
        case .success(.commands(let commands)):
            let outcome = await perform(commands)
            return ControlLine.reply(outcome: outcome, status: latestStatus, language: appLanguage)
        }
    }

    private static func describe(_ error: LocalControlError) -> String {
        switch error {
        case .alreadyRunning: t("ほかの MOTU Volume が起動しています", "another MOTU Volume is running")
        case .unsafeDirectory: t("フォルダーの権限がほかの利用者に開いています", "the folder is accessible to other users")
        case .pathOccupied: t("ソケットの場所にほかのファイルがあります", "another file is at the socket path")
        case .pathTooLong: t("場所が長すぎます", "the path is too long")
        case .notRunning, .noReply: t("接続できません", "can't connect")
        case .system(let call, let code): "\(call): \(code)"
        }
    }

    // MARK: - URL スキーム（TourBox・Stream Deck）

    /// URL を受けたら、前面を元のアプリに返す（U7。macOS は URL を開くときにこのアプリを前面に出す）。
    /// トークンを含む URL そのものは記録しない。
    func application(_ application: NSApplication, open urls: [URL]) {
        defer { returnFocus() }
        for url in urls {
            switch ControlURL.commands(from: url.absoluteString, token: tokenBox.get()) {
            case .success(let commands):
                run(commands)
            case .failure(let rejection):
                urlLog.notice("URL を拒否: \(String(describing: rejection), privacy: .public)")
                menu.note = t("URL を受け付けませんでした（\(Self.describe(rejection))）", "URL rejected (\(Self.describe(rejection)))")
            }
        }
    }

    /// Keychain のエラー（値は含めない）。
    private static func describe(_ error: KeychainItem.Failure) -> String {
        switch error {
        case .status(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? ""
            return t("Keychain のエラー \(status) \(message)", "Keychain error \(status) \(message)")
        case .corrupted:
            return t("Keychain の値が壊れています。設定し直してください", "The Keychain value is corrupted. Please set it again")
        }
    }

    private static func describe(_ rejection: ControlURL.Rejection) -> String {
        switch rejection {
        case .notControlURL, .unknownAction, .invalidQuery: t("形が違います", "unknown form")
        case .invalidSteps: t("段数が違います", "wrong number of steps")
        case .missingToken, .wrongToken: t("トークンが違います", "wrong token")
        case .noTokenConfigured: t("トークンがまだありません", "no token yet")
        }
    }

    private func loadToken() {
        do {
            tokenBox.set(try tokenKeychain.load(ControlToken.init(keychainData:)))
        } catch {
            menu.note = Self.describe(error)
        }
    }

    private func showURLSettings() {
        switch URLSettingsDialog.show(token: tokenBox.get()) {
        case .close:
            return
        case .regenerate:
            let token = ControlToken.generate()
            do {
                try tokenKeychain.save(token.keychainData)
            } catch {
                menu.note = Self.describe(error)
                return
            }
            tokenBox.set(token)
            menu.note = nil
            showURLSettings()
        }
    }

    // MARK: - ログイン時の起動

    private func setLoginItem(_ enabled: Bool) {
        menu.note = LoginItem.set(enabled: enabled)
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        let state: NSControl.StateValue = switch LoginItem.state {
        case .enabled: .on
        case .requiresApproval: .mixed
        case .disabled: .off
        }
        menu.showLoginItem(state)
    }

    // MARK: - パスワード

    private func setPassword() {
        guard let keychain, let session else {
            menu.note = t("本体が見つかってから設定できます", "Available after the device is found")
            return
        }
        guard let hash = PasswordDialog.ask() else { return }
        do {
            try keychain.save(hash.keychainData)
        } catch {
            menu.note = Self.describe(error)
            return
        }
        menu.note = nil
        hashBox.set(hash)
        Task { await session.passwordChanged() }
    }

    // MARK: - 前面のアプリ

    private func observeFrontApp() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            previousFrontApp = front
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let app, app.processIdentifier != ownPID else { return }
                self?.previousFrontApp = app
            }
        }
    }

    private func returnFocus() {
        guard NSApp.isActive else { return }
        guard let previous = previousFrontApp, !previous.isTerminated else {
            NSApp.hide(nil)
            return
        }
        NSApp.yieldActivation(to: previous)
        previous.activate()
    }

    // MARK: - スリープ

    private func observeSleep() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessionLog.notice("スリープに入る")
                guard let session = self?.session else { return }
                Task { await session.willSleep() }
            }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessionLog.notice("スリープから復帰")
                guard let session = self?.session else { return }
                Task { await session.didWake() }
            }
        }
    }
}

/// 別のスレッド（接続の実装）からも読む値。鍵で守る。
final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?

    func get() -> Value? { lock.withLock { value } }

    func set(_ newValue: Value?) { lock.withLock { value = newValue } }
}
