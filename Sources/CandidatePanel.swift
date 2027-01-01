import Cocoa
import InputMethodKit

final class CandidatePanel {
    static let pageSize = 9

    private let panel: NSPanel
    private let listView: CandidateListView
    private var currentPageIndex: Int = -1
    private var currentCandidateCount: Int = 0
    var onSelectIndex: ((Int) -> Void)?

    init() {
        listView = CandidateListView(frame: NSRect(x: 0, y: 0, width: 220, height: 180))
        panel = NSPanel(
            contentRect: listView.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = listView

        listView.onClickIndex = { [weak self] idx in
            self?.onSelectIndex?(idx)
        }
    }

    func show(candidates: [String], selectedIndex: Int, near client: Any?, characterIndex: Int = 0) {
        guard !candidates.isEmpty else {
            hide()
            return
        }

        let safeSelected = min(max(0, selectedIndex), candidates.count - 1)
        let pageIndex = safeSelected / Self.pageSize
        let start = pageIndex * Self.pageSize
        let end = min(start + Self.pageSize, candidates.count)
        let pageItems = Array(candidates[start..<end])
        let localSelected = safeSelected - start
        let totalPages = (candidates.count + Self.pageSize - 1) / Self.pageSize

        let needsRelayout = !panel.isVisible || pageIndex != currentPageIndex || candidates.count != currentCandidateCount
        currentPageIndex = pageIndex
        currentCandidateCount = candidates.count

        listView.configure(
            items: pageItems,
            selectedLocalIndex: localSelected,
            baseIndex: start,
            pageInfo: totalPages > 1 ? "\(pageIndex + 1)/\(totalPages)" : nil
        )

        if needsRelayout {
            let size = listView.preferredSize()
            let anchor = CaretLocator.anchorRect(for: client, characterIndex: characterIndex)
            let origin = CaretLocator.origin(for: size, near: anchor, preferAbove: false)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
    }

    func hide() {
        currentPageIndex = -1
        currentCandidateCount = 0
        panel.orderOut(nil)
    }

    var isVisible: Bool {
        panel.isVisible
    }
}

private final class CandidateListView: NSView {
    private let rowHeight: CGFloat = 26
    private let footerHeight: CGFloat = 20
    private let padX: CGFloat = 10
    private let padY: CGFloat = 6

    private var items: [String] = []
    private var selectedLocalIndex: Int = 0
    private var baseIndex: Int = 0
    private var pageInfo: String?

    var onClickIndex: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    func configure(items: [String], selectedLocalIndex: Int, baseIndex: Int, pageInfo: String?) {
        self.items = items
        self.selectedLocalIndex = selectedLocalIndex
        self.baseIndex = baseIndex
        self.pageInfo = pageInfo
        needsDisplay = true
    }

    func preferredSize() -> NSSize {
        let font = NSFont.systemFont(ofSize: 15)
        let numFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        var maxWidth: CGFloat = 140

        for (i, item) in items.enumerated() {
            let numW = ("\(i + 1)." as NSString).size(withAttributes: [.font: numFont]).width
            let textW = (item as NSString).size(withAttributes: [.font: font]).width
            let total = padX * 2 + numW + 8 + textW + 10
            if total > maxWidth { maxWidth = total }
        }

        let extraFooter = pageInfo == nil ? 0 : footerHeight
        let height = padY * 2 + CGFloat(items.count) * rowHeight + extraFooter
        return NSSize(width: min(maxWidth, 360), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.withAlphaComponent(0.96).setFill()
        bgPath.fill()

        NSColor.separatorColor.setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        let textFont = NSFont.systemFont(ofSize: 15)
        let numFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

        for (i, item) in items.enumerated() {
            let y = padY + CGFloat(i) * rowHeight
            let rowRect = NSRect(x: 4, y: y, width: bounds.width - 8, height: rowHeight)
            let isSelected = (i == selectedLocalIndex)

            if isSelected {
                let hiPath = NSBezierPath(roundedRect: rowRect, xRadius: 5, yRadius: 5)
                NSColor.controlAccentColor.setFill()
                hiPath.fill()
            }

            let numColor: NSColor = isSelected ? .white.withAlphaComponent(0.9) : .secondaryLabelColor
            let textColor: NSColor = isSelected ? .white : .labelColor

            let numStr = "\(i + 1)." as NSString
            let numSize = numStr.size(withAttributes: [.font: numFont])
            numStr.draw(
                at: NSPoint(x: padX, y: y + (rowHeight - numSize.height) / 2),
                withAttributes: [.font: numFont, .foregroundColor: numColor]
            )

            let textStr = item as NSString
            let textSize = textStr.size(withAttributes: [.font: textFont])
            textStr.draw(
                at: NSPoint(x: padX + 20, y: y + (rowHeight - textSize.height) / 2),
                withAttributes: [.font: textFont, .foregroundColor: textColor]
            )
        }

        if let pageInfo = pageInfo {
            let footerFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            let hint = "↑↓ 選字  1-9 直選  \(pageInfo)" as NSString
            let hSize = hint.size(withAttributes: [.font: footerFont])
            let fy = padY + CGFloat(items.count) * rowHeight + (footerHeight - hSize.height) / 2
            hint.draw(
                at: NSPoint(x: bounds.width - hSize.width - padX, y: fy),
                withAttributes: [.font: footerFont, .foregroundColor: NSColor.secondaryLabelColor]
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard pt.y >= padY else { return }
        let idx = Int((pt.y - padY) / rowHeight)
        if idx >= 0 && idx < items.count {
            onClickIndex?(baseIndex + idx)
        }
    }
}
