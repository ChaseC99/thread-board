import SwiftUI
import UniformTypeIdentifiers

struct TaskDrop: DropDelegate {
    // Only the matching section should highlight. Keep plain text for sidebar moves.
    static let current = UTType(exportedAs: "local.agentdesk.mac.current-threads")
    static let restorable = UTType(exportedAs: "local.agentdesk.mac.restorable-threads")

    static func provider(_ ids: Set<String>, archived: Bool, desk: Desk) -> NSItemProvider {
        let text = ids.joined(separator: ",")
        let provider = NSItemProvider(object: text as NSString)
        let time = Date().timeIntervalSince1970
        if !archived || ids.contains(where: { desk.canDragBack($0, at: time) }) {
            let type = archived ? restorable : current
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) {
                complete in
                complete(Data(text.utf8), nil)
                return nil
            }
        }
        return provider
    }
    var targeted: Binding<Bool>?
    let perform: (Set<String>) -> Void

    func dropEntered(info: DropInfo) { targeted?.wrappedValue = true }

    func dropExited(info: DropInfo) { targeted?.wrappedValue = false }

    func performDrop(info: DropInfo) -> Bool {
        targeted?.wrappedValue = false
        return load(info.itemProviders(for: [.plainText, Self.current, Self.restorable]))
    }

    func load(_ providers: [NSItemProvider]) -> Bool {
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
