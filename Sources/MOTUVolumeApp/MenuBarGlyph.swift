import AppKit

/// メニューバーのアイコン。システムの音量（スピーカー）と見分けがつくよう、ノブの形を図形で描く。
/// テンプレート画像にして、メニューバーの明暗に合わせて色を変えてもらう。
@MainActor
enum MenuBarGlyph {
    enum State {
        case normal
        case muted
        /// 準備完了でない（つながっていない・パスワード待ちなど）。
        case unavailable
        /// 音量が上がった・下がった直後（一瞬だけ）。
        case rising
        case falling
    }

    static func image(_ state: State, accessibility: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibility
        return image
    }

    private static func draw(_ state: State) {
        let center = NSPoint(x: 9, y: 9)
        NSColor.black.set()
        // 目盛りの弧（左下から右下まで 270°）
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: 8, startAngle: -45, endAngle: 225)
        arc.lineWidth = 1.2
        arc.lineCapStyle = .round
        if state == .unavailable { arc.setLineDash([1.2, 2.2], count: 2, phase: 0) }
        arc.stroke()
        if state == .rising || state == .falling {
            arrow(up: state == .rising, center: center).fill()
            return
        }
        // ノブ
        let knob = NSBezierPath(ovalIn: NSRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
        if state == .unavailable {
            knob.lineWidth = 1.4
            knob.stroke()
        } else {
            knob.fill()
            // 指示線（ノブの上を切り抜く）
            NSGraphicsContext.current?.compositingOperation = .clear
            let angle = 60.0 * Double.pi / 180
            let pointer = NSBezierPath()
            pointer.move(to: NSPoint(x: center.x + cos(angle) * 1.2, y: center.y + sin(angle) * 1.2))
            pointer.line(to: NSPoint(x: center.x + cos(angle) * 4.2, y: center.y + sin(angle) * 4.2))
            pointer.lineWidth = 1.6
            pointer.lineCapStyle = .round
            pointer.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        }
        if state == .muted {
            // 斜線（周りを切り抜いてから引く）
            NSGraphicsContext.current?.compositingOperation = .clear
            slash(width: 3.6).stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            slash(width: 1.4).stroke()
        }
    }

    /// 弧の内側に収まる矢印（↑ または ↓）。
    private static func arrow(up: Bool, center: NSPoint) -> NSBezierPath {
        let sign: CGFloat = up ? 1 : -1
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x, y: center.y + 5.5 * sign))
        path.line(to: NSPoint(x: center.x + 4.5, y: center.y + 0.5 * sign))
        path.line(to: NSPoint(x: center.x + 1.6, y: center.y + 0.5 * sign))
        path.line(to: NSPoint(x: center.x + 1.6, y: center.y - 5 * sign))
        path.line(to: NSPoint(x: center.x - 1.6, y: center.y - 5 * sign))
        path.line(to: NSPoint(x: center.x - 1.6, y: center.y + 0.5 * sign))
        path.line(to: NSPoint(x: center.x - 4.5, y: center.y + 0.5 * sign))
        path.close()
        return path
    }

    private static func slash(width: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 2.5, y: 15.5))
        path.line(to: NSPoint(x: 15.5, y: 2.5))
        path.lineWidth = width
        path.lineCapStyle = .round
        return path
    }
}
