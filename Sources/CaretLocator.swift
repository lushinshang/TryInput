import Cocoa
import InputMethodKit

/// 共用游標定位與螢幕邊界計算，讓 CandidatePanel 與 ModeIndicator 行為一致
enum CaretLocator {
    private static var lastValidAnchor: NSRect?

    static func anchorRect(for client: Any?, characterIndex: Int) -> NSRect {
        if let textInput = client as? IMKTextInput {
            let safeIdx = max(0, characterIndex)
            var lineRect = NSRect.zero
            _ = textInput.attributes(forCharacterIndex: safeIdx, lineHeightRectangle: &lineRect)
            if isValid(lineRect) {
                lastValidAnchor = lineRect
                return lineRect
            }
        }
        if let cached = lastValidAnchor {
            return cached
        }
        let mouse = NSEvent.mouseLocation
        return NSRect(x: mouse.x, y: mouse.y - 16, width: 1, height: 18)
    }

    static func origin(for size: NSSize, near anchorRect: NSRect, preferAbove: Bool) -> NSPoint {
        var x = anchorRect.origin.x
        var y = preferAbove ? (anchorRect.maxY + 8) : (anchorRect.origin.y - size.height - 6)

        if let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(anchorRect.origin) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            if preferAbove {
                if y + size.height > visible.maxY - 8 {
                    y = anchorRect.origin.y - size.height - 6
                }
            } else {
                if y < visible.minY + 8 {
                    y = anchorRect.maxY + 6
                }
            }
            if x + size.width > visible.maxX - 8 {
                x = visible.maxX - size.width - 8
            }
            if x < visible.minX + 8 {
                x = visible.minX + 8
            }
        }
        return NSPoint(x: x, y: y)
    }

    private static func isValid(_ rect: NSRect) -> Bool {
        guard rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.height.isFinite else {
            return false
        }
        return rect.origin.x != 0 || rect.origin.y != 0 || rect.size.height != 0
    }
}
