import Foundation
import Testing

@testable import ThreadBoard

struct PanelTests {
    @MainActor
    @Test(
        arguments: [
            NSRect(x: 0, y: 0, width: 1280, height: 685),
            NSRect(x: -1728, y: 800, width: 1728, height: 1024),
            NSRect(x: 1792, y: -470, width: 1040, height: 405),
        ], [CGFloat(76), 129, 484, 1390])
    func placement(frame: NSRect, height: CGFloat) {
        for x in [frame.minX, frame.midX, frame.maxX - 25] {
            let button = NSRect(x: x, y: frame.maxY, width: 25, height: 24)
            let rect = TaskPanel.bounds(frame, button, height)
            #expect(frame.contains(rect))
            #expect(rect.maxY <= button.minY - 4)
            #expect(rect.height <= 484)
        }
    }
}
