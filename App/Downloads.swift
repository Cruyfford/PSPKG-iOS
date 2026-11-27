import Combine
import Foundation
import UserNotifications

@MainActor
final class Downloads: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published private(set) var progress: Double?
    @Published var error: String?
    private var download: Task<Void, Never>?
    private let folder = URL.documentsDirectory.appendingPathComponent("Packages", isDirectory: true)

    init() { reload() }

    func reload() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let entries = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
            )
            files = entries.filter {
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func begin(_ url: URL, notify: Bool, title: String) {
        guard download == nil else { return }
        progress = 0
        download = Task {
            defer {
                progress = nil
                download = nil
            }
            do {
                let delegate = DownloadProgress { [weak self] fraction in
                    Task { @MainActor in
                        guard self?.download != nil else { return }
                        self?.progress = fraction
                    }
                }
                let (temporary, response) = try await URLSession.shared.download(from: url, delegate: delegate)
                defer { try? FileManager.default.removeItem(at: temporary) }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard (200..<300).contains(http.statusCode) else {
                    throw NSError(domain: "HTTP", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"
                    ])
                }
                guard http.mimeType != "text/html" else { throw URLError(.cannotDecodeContentData) }
                let name = http.suggestedFilename ?? url.lastPathComponent
                let saved = destination(name)
                try FileManager.default.moveItem(at: temporary, to: saved)
                reload()
                if notify {
                    let content = UNMutableNotificationContent()
                    content.title = title
                    content.body = saved.lastPathComponent
                    try? await UNUserNotificationCenter.current().add(
                        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                    )
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func cancel() { download?.cancel() }

    func importFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let target = destination(url.lastPathComponent)
            let staging = folder.appendingPathComponent(".\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: url, to: staging)
            try FileManager.default.moveItem(at: staging, to: target)
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func delete(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func destination(_ suggested: String) -> URL {
        let component = (suggested.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = component.isEmpty || component.hasPrefix(".") ? "package.pkg" : component
        let original = folder.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: original.path) else { return original }
        let stem = original.deletingPathExtension().lastPathComponent
        let unique = folder.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8))")
        return original.pathExtension.isEmpty ? unique : unique.appendingPathExtension(original.pathExtension)
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let update: @Sendable (Double) -> Void

    init(update: @escaping @Sendable (Double) -> Void) { self.update = update }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        update(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }
}
