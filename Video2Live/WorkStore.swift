import Foundation
import Observation

struct SavedLive: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let date: Date
    let clip: Clip
}

struct WorkItem: Codable, Identifiable {
    let id: UUID
    var name: String
    var clip: Clip?
    var issue: Issue?
    var prepared = false
    var pending = false
    var charge = Set<Feature>()
    var result: SavedLive?

    init(name: String) {
        id = UUID()
        self.name = name
    }
}

struct Work: Codable {
    let kind: InputKind
    var items: [WorkItem]
    var reserved = Set<Feature>()
}

@Observable @MainActor
final class WorkStore {
    private struct Index: Codable {
        var work: Work?
        var recent: [SavedLive] = []
        var usage = Usage()
        var preset: Preset?
    }

    private let root: URL
    private let files = FileManager.default
    private var index = Index()
    private(set) var initialIssue: Issue?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent(Launch.seeded ? "Video2LiveUITests" : "Video2Live", isDirectory: true)
        if Launch.seeded && Launch.reset { try? files.removeItem(at: root) }
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            var dataRoot = root
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            try? dataRoot.setResourceValues(resource)
            if files.fileExists(atPath: indexURL.path) {
                index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
            }
            clean()
        } catch {
            initialIssue = Issue.classify(error, fallback: .journal)
        }
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }
    var recent: [SavedLive] { index.recent }
    var usage: Usage { index.usage }
    var work: Work? { index.work }
    var preset: Preset? { index.preset }

    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func prepare(_ id: UUID) throws { try files.createDirectory(at: folder(id), withIntermediateDirectories: true) }
    func source(_ id: UUID) -> URL { folder(id).appendingPathComponent("source.mov") }
    func animated(_ id: UUID) -> URL { folder(id).appendingPathComponent("source.gif") }
    func pair(_ id: UUID) -> LivePair { LivePair(folder: folder(id)) }

    func setWork(_ work: Work?) throws { try commit { $0.work = work } }
    func setPreset(_ preset: Preset?) throws { try commit { $0.preset = preset } }
    func clearHistory() throws {
        try commit { $0.recent = [] }
        clean()
    }

    func markReviewed(_ version: String) throws { try commit { $0.usage.markReviewed(version: version) } }

    func update(_ item: WorkItem) throws {
        try commit {
            guard let position = $0.work?.items.firstIndex(where: { $0.id == item.id }) else { throw Issue.journal }
            $0.work?.items[position] = item
        }
    }

    func record(_ item: WorkItem) throws -> SavedLive {
        guard item.pending, let clip = item.clip else { throw Issue.journal }
        let result = SavedLive(id: item.id, name: item.name, date: .now, clip: clip)
        try commit {
            guard let position = $0.work?.items.firstIndex(where: { $0.id == item.id }),
                  $0.work?.items[position].pending == true else { throw Issue.journal }
            $0.work?.items[position].pending = false
            $0.work?.items[position].result = result
            $0.work?.items[position].issue = nil
            $0.work?.reserved.formUnion(item.charge)
            $0.recent.insert(result, at: 0)
            $0.recent = Array($0.recent.prefix(10))
            $0.usage.record(date: result.date, features: item.charge)
        }
        try? files.removeItem(at: source(item.id))
        try? files.removeItem(at: animated(item.id))
        clean()
        return result
    }

    func removePair(_ id: UUID) {
        try? files.removeItem(at: pair(id).photo)
        try? files.removeItem(at: pair(id).movie)
    }

    func clean() {
        let keep = Set(index.recent.map(\.id)).union(index.work?.items.map(\.id) ?? [])
        let active = Set(index.work?.items.filter { $0.result == nil }.map(\.id) ?? [])
        let results = Set(index.recent.map(\.id)).union(index.work?.items.filter { $0.result != nil }.map(\.id) ?? [])
        let prepared = Set(index.work?.items.filter { $0.prepared || $0.pending }.map(\.id) ?? [])
        let cutoff = Date.now.addingTimeInterval(-7 * 86_400)
        let shareable = Set(index.recent.filter { $0.date >= cutoff }.map(\.id))
            .union(index.work?.items.compactMap(\.result).filter { $0.date >= cutoff }.map(\.id) ?? [])
        let entries = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for entry in entries {
            guard let id = UUID(uuidString: entry.lastPathComponent) else { continue }
            guard keep.contains(id) else {
                try? files.removeItem(at: entry)
                continue
            }
            var names = Set<String>()
            if active.contains(id) { names.formUnion(["source.mov", "source.gif"]) }
            if results.contains(id) || prepared.contains(id) { names.insert("still.jpg") }
            if shareable.contains(id) || (prepared.contains(id) && active.contains(id)) { names.insert("motion.mov") }
            let parts = (try? files.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
            for part in parts where !names.contains(part.lastPathComponent) {
                try? files.removeItem(at: part)
            }
        }
    }

    private func commit(_ change: (inout Index) throws -> Void) throws {
        guard initialIssue == nil else { throw Issue.journal }
        var next = index
        try change(&next)
        do { try JSONEncoder().encode(next).write(to: indexURL, options: .atomic) }
        catch { throw Issue.classify(error, fallback: .journal) }
        index = next
    }
}
