import Foundation
import Observation

/// First paint only. Core still owns synchronization, pagination and delivery state.
@MainActor @Observable
final class ConversationPages {
    private(set) var preview: [ChatMessageItem]?
    @ObservationIgnored private var selected = ""
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var recent: [(id: String, rows: [ChatMessageItem], bytes: Int)] = []
    private let capacity: Int
    private let byteLimit: Int

    init(capacity: Int = 12, byteLimit: Int = 4 * 1024 * 1024) {
        self.capacity = capacity
        self.byteLimit = byteLimit
    }

    private func remember(_ rows: [ChatMessageItem], in id: String) {
        recent.removeAll { $0.id == id }
        guard !rows.isEmpty else { return }
        let page = Array(rows.suffix(50))
        let bytes = page.reduce(0) { total, row in
            total + 256 + row.content.utf8.count + (row.metadata_json?.utf8.count ?? 0)
        }
        guard bytes <= byteLimit else { return }
        recent.append((id, page, bytes))
        while recent.count > capacity || recent.reduce(0, { $0 + $1.bytes }) > byteLimit {
            recent.removeFirst()
        }
    }

    func select(_ id: String, latest: Int64?, read: @escaping @Sendable () -> [ChatMessageItem]) {
        pending?.cancel()
        pending = nil
        selected = id
        preview = nil
        guard !id.isEmpty else { return }
        if let index = recent.firstIndex(where: { $0.id == id }) {
            let hit = recent.remove(at: index)
            recent.append(hit)
            preview = hit.rows
            if let latest, (hit.rows.last(where: { $0.seq > 0 })?.seq ?? 0) >= latest { return }
        }

        pending = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let rows = await Task.detached(priority: .userInitiated, operation: read).value
            guard !Task.isCancelled, let self, selected == id else { return }
            pending = nil
            guard !rows.isEmpty, rows.allSatisfy({ $0.conversation_id == id }) else { return }
            remember(rows, in: id)
            preview = rows
        }
    }

    func receive(_ rows: [ChatMessageItem], in id: String) {
        guard !id.isEmpty else { return }
        if id == selected {
            pending?.cancel()
            pending = nil
            preview = nil
        }
        remember(rows, in: id)
    }

    func clear() {
        pending?.cancel()
        pending = nil
        selected = ""
        preview = nil
        recent.removeAll()
    }
}
