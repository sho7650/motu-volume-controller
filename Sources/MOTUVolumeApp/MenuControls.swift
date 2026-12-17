import AppKit

/// メニューの先頭の行。`[UltraLite-mk5            -48 dB]`
@MainActor
final class HeaderRow: NSView {
    private let valueLabel = NSTextField(labelWithString: "--")

    init(title: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 28))
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        for view in [titleLabel, valueLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            valueLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(value: String) { valueLabel.stringValue = value }
}

/// 音量のスライダーの行。`[🔈 ━━━━━●━━━ 🔊]`
@MainActor
final class VolumeSliderRow: NSView {
    var onSlide: (Double) -> Void = { _ in }

    private let slider = NSSlider()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 30))
        let low = Self.icon("speaker.fill")
        let high = Self.icon("speaker.wave.3.fill")
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slid)
        slider.setAccessibilityLabel(t("音量", "Volume"))
        for view in [low, slider, high] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            low.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            low.centerYAnchor.constraint(equalTo: centerYAnchor),
            slider.leadingAnchor.constraint(equalTo: low.trailingAnchor, constant: 6),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
            high.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 6),
            high.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            high.centerYAnchor.constraint(equalTo: centerYAnchor),
            low.widthAnchor.constraint(equalToConstant: 16),
            high.widthAnchor.constraint(equalToConstant: 22),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func icon(_ name: String) -> NSImageView {
        let view = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage())
        view.contentTintColor = .secondaryLabelColor
        return view
    }

    /// - Parameter position: nil なら操作できない状態にする。
    /// - Parameter movesKnob: false なら、つまみは動かさない（目標へ向かっている途中）。
    func show(range: ClosedRange<Int>, position: Int?, enabled: Bool, movesKnob: Bool) {
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        if movesKnob, let position { slider.doubleValue = Double(position) }
        slider.isEnabled = enabled && position != nil
    }

    @objc private func slid() { onSlide(slider.doubleValue) }
}

/// ミュートのスイッチの行。`[ミュート        (●  )]`
@MainActor
final class MuteSwitchRow: NSView {
    var onToggle: (Bool) -> Void = { _ in }

    private let toggle = NSSwitch()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 30))
        let label = NSTextField(labelWithString: t("ミュート", "Mute"))
        toggle.target = self
        toggle.action = #selector(toggled)
        toggle.controlSize = .small
        toggle.setAccessibilityLabel(t("ミュート", "Mute"))
        for view in [label, toggle] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(muted: Bool, enabled: Bool) {
        toggle.state = muted ? .on : .off
        toggle.isEnabled = enabled
    }

    @objc private func toggled() { onToggle(toggle.state == .on) }
}
