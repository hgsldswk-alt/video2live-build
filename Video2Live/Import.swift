import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct SystemPicker: UIViewControllerRepresentable {
    let kind: InputKind
    let finish: @MainActor ([NSItemProvider]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.selectionLimit = kind == .batch ? 10 : 1
        configuration.filter = kind == .gif ? .images : .videos
        configuration.preferredAssetRepresentationMode = .current
        if kind == .batch { configuration.selection = .ordered }
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let finish: @MainActor ([NSItemProvider]) -> Void
        init(finish: @escaping @MainActor ([NSItemProvider]) -> Void) { self.finish = finish }

        @MainActor
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            finish(results.map(\.itemProvider))
        }
    }
}

enum ImportSource {
    case photos(NSItemProvider)
    case file(URL)
    case seed

    var name: String {
        switch self {
        case .photos(let provider): provider.suggestedName ?? L.t("import.unnamed")
        case .file(let url): url.deletingPathExtension().lastPathComponent
        case .seed: L.t("seed.name")
        }
    }
}

enum Transfer {
    static func fetch(_ provider: NSItemProvider, type: UTType, to destination: URL,
                      progress display: @escaping @Sendable (Double?) -> Void) async throws {
        let identifier = provider.registeredTypeIdentifiers.first {
            UTType($0)?.conforms(to: type) == true
        } ?? type.identifier
        guard provider.hasItemConformingToTypeIdentifier(identifier) else { throw Issue.input }
        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let stream = AsyncThrowingStream<URL, Error> { continuation in
            let progress = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                do {
                    guard let url else { throw error ?? Issue.input }
                    try FileManager.default.copyItem(at: url, to: staging)
                    if case .terminated = continuation.yield(staging) {
                        try? FileManager.default.removeItem(at: staging)
                    }
                    continuation.finish()
                } catch {
                    try? FileManager.default.removeItem(at: staging)
                    continuation.finish(throwing: error)
                }
            }
            let watcher = Task {
                while !Task.isCancelled {
                    display(progress.totalUnitCount > 0 && progress.fractionCompleted > 0
                            ? progress.fractionCompleted : nil)
                    try? await Task.sleep(for: .milliseconds(160))
                }
            }
            continuation.onTermination = { reason in
                watcher.cancel()
                if case .cancelled = reason { progress.cancel() }
            }
        }
        defer { try? FileManager.default.removeItem(at: staging) }
        let url = try await withThrowingTaskGroup(of: URL.self) { group in
            group.addTask {
                for try await file in stream { return file }
                try Task.checkCancellation()
                throw Issue.input
            }
            group.addTask {
                try await Task.sleep(for: .seconds(120))
                throw Issue.timeout
            }
            defer { group.cancelAll() }
            guard let file = try await group.next() else { throw Issue.input }
            return file
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: url, to: destination)
    }

    static func copy(_ url: URL, to destination: URL) async throws {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var readError: NSError?
        var copyError: Error?
        coordinator.coordinate(readingItemAt: url, options: [], error: &readError) { readable in
            do { try FileManager.default.copyItem(at: readable, to: destination) }
            catch { copyError = error }
        }
        if let readError { throw readError }
        if let copyError { throw copyError }
        try Task.checkCancellation()
    }
}
