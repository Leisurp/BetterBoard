import UIKit

struct ClipItem: Codable, Equatable {
    let id: UUID
    var text: String
    var date: Date
    var pinned: Bool
}

/// Remembers text you copy (Gboard-style clipboard history).
///
/// iOS only lets a keyboard look at the clipboard while it's on screen and has
/// Full Access. Reading what was copied makes iOS ask "Allow Paste?" (unless you've
/// chosen Allow in Settings), so by default the keyboard only notices *that*
/// something was copied, which iOS allows silently, and reads it when you tap Paste.
final class ClipboardStore {
    private(set) var items: [ClipItem] = []
    private var lastChangeCount: Int
    private let defaults = UserDefaults.standard
    private let itemsKey = "clipboardItems"
    private let changeKey = "clipboardChangeCount"
    private let maxUnpinned = 30

    /// Prefix the BetterBoard app once used to hand over the Giphy key as text.
    static let giphyKeyPrefix = "BetterBoard-Giphy-Key:"
    /// How the BetterBoard app hands the Giphy key to the keyboard now (a private
    /// type, so checking for it never makes iOS ask).
    static let giphyKeyType = "com.leisurp.betterboard.giphy-key"
    private static let privateTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    /// The clipboard's change counter right now (reading it never makes iOS ask).
    var currentChangeCount: Int { UIPasteboard.general.changeCount }

    /// Something new was copied that hasn't been read yet. Only looks at the clipboard's
    /// counter and labels, which iOS allows without asking.
    func hasNewCopy() -> Bool {
        let board = UIPasteboard.general
        // The keyboard may have read it in another app since this copy was loaded.
        lastChangeCount = defaults.integer(forKey: changeKey)
        guard board.changeCount != lastChangeCount, board.hasStrings else { return false }
        let types = board.types
        return !types.contains(where: Self.privateTypes.contains) && !types.contains(Self.giphyKeyType)
    }

    /// Takes the Giphy key off the clipboard if the app just put it there.
    func takeGiphyKey() -> String? {
        let board = UIPasteboard.general
        guard board.contains(pasteboardTypes: [Self.giphyKeyType]),
              let data = board.data(forPasteboardType: Self.giphyKeyType),
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        board.items = []
        ignoreCurrentClipboard()
        return key.isEmpty ? nil : key
    }

    /// Text you pasted with the Paste button: remember it like anything else copied.
    func accept(_ text: String) {
        ignoreCurrentClipboard()
        guard !UIPasteboard.general.types.contains(where: Self.privateTypes.contains) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, text.count <= 5000, !text.hasPrefix(Self.giphyKeyPrefix) { add(text) }
    }

    init() {
        lastChangeCount = defaults.integer(forKey: changeKey)
        if let data = defaults.data(forKey: itemsKey),
           let saved = try? JSONDecoder().decode([ClipItem].self, from: data) {
            items = saved
        }
    }

    /// Checks the clipboard. Returns a Giphy key if the app just sent one.
    /// - Returns: (changed, giphyKey)
    func capture() -> (changed: Bool, giphyKey: String?) {
        let board = UIPasteboard.general
        guard board.changeCount != lastChangeCount else { return (false, nil) }
        lastChangeCount = board.changeCount
        defaults.set(lastChangeCount, forKey: changeKey)
        guard board.hasStrings else { return (false, nil) }
        // Password managers mark copied passwords; never store those.
        if board.types.contains(where: Self.privateTypes.contains) {
            return (false, nil)
        }
        guard let text = board.string else { return (false, nil) }
        if text.hasPrefix(Self.giphyKeyPrefix) {
            let key = String(text.dropFirst(Self.giphyKeyPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            board.items = []
            lastChangeCount = board.changeCount
            defaults.set(lastChangeCount, forKey: changeKey)
            return (false, key.isEmpty ? nil : key)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.count <= 5000 else { return (false, nil) }
        add(text)
        return (true, nil)
    }

    /// The keyboard itself changed the clipboard (e.g. copied a GIF): don't record it.
    func ignoreCurrentClipboard() {
        lastChangeCount = UIPasteboard.general.changeCount
        defaults.set(lastChangeCount, forKey: changeKey)
    }

    func add(_ text: String) {
        var pinned = false
        if let existing = items.firstIndex(where: { $0.text == text }) {
            pinned = items[existing].pinned
            items.remove(at: existing)
        }
        items.insert(ClipItem(id: UUID(), text: text, date: Date(), pinned: pinned), at: 0)
        var unpinnedSeen = 0
        items = items.filter { item in
            if item.pinned { return true }
            unpinnedSeen += 1
            return unpinnedSeen <= maxUnpinned
        }
        save()
    }

    /// Drops unpinned items older than `maxAge` (the "delete after 1 hour" setting).
    /// Returns true if anything was removed.
    @discardableResult
    func deleteOld(maxAge: TimeInterval) -> Bool {
        let cutoff = Date().addingTimeInterval(-maxAge)
        let before = items.count
        items.removeAll { !$0.pinned && $0.date < cutoff }
        guard items.count != before else { return false }
        save()
        return true
    }

    func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned.toggle()
        save()
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    func clearUnpinned() {
        items.removeAll { !$0.pinned }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: itemsKey)
        }
    }
}
