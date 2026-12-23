import SwiftUI
import UniformTypeIdentifiers

struct TaskDrop: DropDelegate {
    // Match Info.plist so macOS can load either section's drag payload as a string.
    static let current = UTType(exportedAs: "local.agentdesk.mac.current-threads", conformingTo: .utf8PlainText)
    static let restorable = UTType(exportedAs: "local.agentdesk.mac.restorable-threads", conformingTo: .utf8PlainText)

    @MainActor static func pasteboardItem(_ ids: Set<String>, archived: Bool, desk: Desk) -> NSPasteboardItem {
        let text = ids.joined(separator: ",")
        let item = NSPasteboardItem()
        let time = Date().timeIntervalSince1970
        if !archived || ids.contains(where: { desk.canDragBack($0, at: time) }) {
            let type = archived ? restorable : current
            item.setData(Data(text.utf8), forType: .init(type.identifier))
        }
        // Sidebar moves also work for threads too old to drag back to Recent.
        item.setString(text, forType: .string)
        return item
    }
    var targeted: Binding<Bool>?
    let perform: (Set<String>) -> Void

    func dropEntered(info: DropInfo) { targeted?.wrappedValue = true }

    func dropExited(info: DropInfo) { targeted?.wrappedValue = false }

    func performDrop(info: DropInfo) -> Bool {
        targeted?.wrappedValue = false
        let providers = info.itemProviders(for: [.plainText, Self.current, Self.restorable])
        for provider in providers {
            provider.loadObject(ofClass: NSString.self) { value, _ in
                guard let text = value as? String else { return }
                let keys = Set(text.components(separatedBy: ","))
                DispatchQueue.main.async { perform(keys) }
            }
        }
        return !providers.isEmpty
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}
