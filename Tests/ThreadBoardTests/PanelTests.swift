import Foundation
import Testing

@testable import ThreadBoard

struct PanelTests {
    @MainActor
    @Test func placement() {
        for frame in [NSRect(x: -1728, y: 800, width: 1728, height: 1024),
                      NSRect(x: 1792, y: -470, width: 1040, height: 405)] {
            for x in [frame.minX, frame.maxX - 25] {
                let button = NSRect(x: x, y: frame.maxY, width: 25, height: 24)
                let panel = TaskPanel.bounds(frame, button, 1390)
                #expect(frame.contains(panel) && panel.maxY <= button.minY - 4)
                #expect(panel.height > 0 && panel.height <= 484)
                #expect(TaskPanel.bounds(frame, button, 76).height == 76)
            }
        }
    }
}
