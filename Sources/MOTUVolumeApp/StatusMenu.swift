import AppKit
import MOTUControl
import MOTUProtocol

/// メニューバーのアイコンとメニュー。システムの「サウンド」のように、音量とミュートだけを前に出す。
///
/// ```
/// UltraLite-mk5              -48 dB
/// 🔈 ━━━━━━━●━━━ 🔊
/// ミュート                    (  ●)
/// ─────
/// （準備完了でないとき・上限超え・知らせがあるときだけ、その行）
/// 設定 ▸  パスワードを設定… / URL の設定… / ログイン時に起動 / 上限・接続
/// ─────
/// MOTU Volume を終了
/// ```
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    /// スライダーを動かした（値はまだ丸めていない）。
    var onSlide: (Double) -> Void = { _ in }
    /// ミュートのスイッチを切り替えた（true = ミュートする）。
    var onMute: (Bool) -> Void = { _ in }
    var onSetPassword: () -> Void = {}
    var onURLSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    /// 「ログイン時に起動」を選んだ（true = 起動する）。
    var onLoginItem: (Bool) -> Void = { _ in }
    /// メニューを開く直前。ログイン項目の状態など、外で変わりうるものを読み直す。
    var onWillOpen: () -> Void = {}
    /// Keychain のエラーなど、一時的な知らせ。nil なら出さない。
    var note: String? {
        didSet { refreshStatusLines() }
    }
    /// 目標へ向かっている途中は、つまみを本体の値で動かさない（ドラッグと取り合わないように）。
    var holdsSlider = false {
        didSet { if !holdsSlider { show(current) } }
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let headerRow = HeaderRow(title: "UltraLite-mk5")
    private let sliderRow = VolumeSliderRow()
    private let muteRow = MuteSwitchRow()
    /// 準備完了でないときの理由・上限超え・知らせ。何もなければ区切りごと隠す。
    private let statusSeparator = NSMenuItem.separator()
    private let connectionItem = NSMenuItem()
    private let capWarningItem = NSMenuItem()
    private let noteItem = NSMenuItem()
    /// 設定の中の情報の行。
    private let capInfoItem = NSMenuItem()
    private let connectionInfoItem = NSMenuItem()
    private lazy var loginItem = action(t("ログイン時に起動", "Launch at Login"), #selector(toggleLoginItem))
    /// 音量が変わった直後に出す ↑↓。nil なら出していない。
    private var trend: VolumeTrend?
    /// 新しい変化が来たら、前の「元に戻す」予約を無効にするための番号。
    private var trendGeneration = 0
    private static let trendDuration: Duration = .milliseconds(1200)
    /// 最後に表示した状態。断られた操作のあと、スライダーとスイッチを本体の値に戻すのに使う。
    private var current = StatusPresentation.deviceNotFound(language: appLanguage)

    override init() {
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        sliderRow.onSlide = { [weak self] value in self?.onSlide(value) }
        muteRow.onToggle = { [weak self] muted in self?.onMute(muted) }
        for row in [headerRow, sliderRow, muteRow] as [NSView] {
            let rowItem = NSMenuItem()
            rowItem.view = row
            menu.addItem(rowItem)
        }
        menu.addItem(statusSeparator)
        for info in [connectionItem, capWarningItem, noteItem] {
            info.isEnabled = false
            menu.addItem(info)
        }
        menu.addItem(.separator())
        menu.addItem(settingsItem())
        menu.addItem(.separator())
        menu.addItem(action(t("MOTU Volume を終了", "Quit MOTU Volume"), #selector(quit), key: "q"))
        menu.delegate = self
        item.menu = menu
        show(current)
    }

    private func settingsItem() -> NSMenuItem {
        let settings = NSMenu()
        settings.autoenablesItems = false
        settings.addItem(action(t("パスワードを設定…", "Set Password…"), #selector(setPassword)))
        settings.addItem(action(t("URL の設定…", "URL Settings…"), #selector(urlSettings)))
        settings.addItem(loginItem)
        settings.addItem(.separator())
        for info in [capInfoItem, connectionInfoItem] {
            info.isEnabled = false
            settings.addItem(info)
        }
        let settingsItem = NSMenuItem(title: t("設定", "Settings"), action: nil, keyEquivalent: "")
        settingsItem.submenu = settings
        return settingsItem
    }

    func show(_ view: StatusPresentation) {
        current = view
        refreshGlyph()
        item.button?.toolTip = "\(view.volumeLine)\n\(view.connectionLine)"
        headerRow.show(value: view.valueLabel)
        sliderRow.show(range: view.sliderRange, position: view.sliderPosition, enabled: view.canOperate, movesKnob: !holdsSlider)
        muteRow.show(muted: view.isMuted, enabled: view.canOperate)
        capInfoItem.title = view.capLine.isEmpty ? "" : view.capLine
        capInfoItem.isHidden = view.capLine.isEmpty
        connectionInfoItem.title = view.connectionLine
        refreshStatusLines()
    }

    /// 音量が変わったことを、メニューバーのアイコンで一瞬だけ ↑↓ にして知らせる。続けて変われば延ばす。
    func flash(_ newTrend: VolumeTrend) {
        trend = newTrend
        trendGeneration += 1
        let generation = trendGeneration
        refreshGlyph()
        Task { [weak self] in
            try? await Task.sleep(for: Self.trendDuration)
            guard let self, trendGeneration == generation else { return }
            trend = nil
            refreshGlyph()
        }
    }

    private func refreshGlyph() {
        let view = current
        let glyph: MenuBarGlyph.State = switch (view.canOperate, trend) {
        case (false, _): .unavailable
        case (true, .rising): .rising
        case (true, .falling): .falling
        case (true, nil): view.isMuted ? .muted : .normal
        }
        item.button?.image = MenuBarGlyph.image(glyph, accessibility: view.volumeLine)
    }

    /// スライダーとスイッチを、最後に受け取った本体の値に戻す（断られた操作のあと）。
    func resync() {
        show(current)
    }

    /// - Parameter state: on = 登録済み、mixed = 登録済みだが許可待ち、off = 未登録。
    func showLoginItem(_ state: NSControl.StateValue) {
        loginItem.state = state
    }

    private func refreshStatusLines() {
        connectionItem.title = current.connectionLine
        connectionItem.isHidden = current.canOperate
        capWarningItem.title = current.capLine
        capWarningItem.isHidden = !current.exceedsCap
        noteItem.title = note ?? ""
        noteItem.isHidden = note == nil
        statusSeparator.isHidden = connectionItem.isHidden && capWarningItem.isHidden && noteItem.isHidden
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }

    @objc private func setPassword() { onSetPassword() }

    @objc private func urlSettings() { onURLSettings() }

    @objc private func quit() { onQuit() }

    @objc private func toggleLoginItem() { onLoginItem(loginItem.state == .off) }

    func menuWillOpen(_ menu: NSMenu) { onWillOpen() }
}
