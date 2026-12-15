import Foundation

/// Calls `handler` (on the main queue) when the file at `url` is changed by anyone.
/// Editors that save by replacing the file are seen too, because the folder is watched.
@objc(MPExternalChangeWatcher)
final class ExternalChangeWatcher: NSObject {
    private var watcher: DirectoryWatcher?

    @objc init?(fileURL: URL, handler: @escaping () -> Void) {
        guard fileURL.isFileURL else { return nil }
        let name = fileURL.lastPathComponent
        let folder = fileURL.deletingLastPathComponent()
        super.init()
        // Compare names only: listings can return /private/var for /var.
        watcher = DirectoryWatcher(root: folder, latency: 0.1) { paths in
            if paths.contains(where: { $0.lastPathComponent == name }) { handler() }
        }
        if watcher == nil { return nil }
    }

    @objc func stop() {
        watcher?.stop()
        watcher = nil
    }
}

/// When a document takes over a change made on disk.
@objc(MPExternalChange)
final class ExternalChange: NSObject {
    /// Only if the file can be read as text, differs from the editor (this also
    /// ignores the app's own saves), and the editor has no unsaved edits.
    @objc static func shouldReload(diskData: Data?, editorText: String, isEdited: Bool) -> Bool {
        guard !isEdited, let data = diskData, let text = String(data: data, encoding: .utf8) else { return false }
        return text != editorText
    }
}
