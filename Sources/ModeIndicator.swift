import Cocoa
import InputMethodKit

/// 切換中／英模式時短暫浮出的極簡狀態徽章（不搶焦點）
final class ModeIndicator {
    private let panel: NSPanel
    private let badgeView: ModeBadgeView
    private var hideWorkItem: DispatchWorkItem?

    init() {
        badgeView = ModeBadgeView(frame: NSRect(x: 0, y: 0, width: 40, height: 34))
        panel = NSPanel(
            contentRect: badgeView.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = badgeView
    }

    func show(isEnglish: Bool, near client: Any?, characterIndex: Int = 0) {
        hideWorkItem?.cancel()

        badgeView.configure(text: isEnglish ? "英" : "中", isEnglish: isEnglish)
        let size = badgeView.frame.size
        let anchor = CaretLocator.anchorRect(for: client, characterIndex: characterIndex)
        let origin = CaretLocator.origin(for: size, near: anchor, preferAbove: true)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                self.panel.animator().alphaValue = 0.0
            }, completionHandler: {
                if self.panel.alphaValue == 0.0 {
                    self.panel.orderOut(nil)
                }
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
    }

    func hide() {
        hideWorkItem?.cancel()
        panel.orderOut(nil)
    }
}

private final class ModeBadgeView: NSView {
    private var text: String = "中"
    private var isEnglish: Bool = false

    func configure(text: String, isEnglish: Bool) {
        self.text = text
        self.isEnglish = isEnglish
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        let bgColor: NSColor = isEnglish
            ? NSColor.systemBlue.withAlphaComponent(0.92)
            : NSColor.controlAccentColor.withAlphaComponent(0.92)
        bgColor.setFill()
        path.fill()

        let font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        let str = text as NSString
        let size = str.size(withAttributes: [.font: font])
        str.draw(
            at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
            withAttributes: [.font: font, .foregroundColor: NSColor.white]
        )
    }
}
