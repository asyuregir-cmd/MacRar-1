import AppKit

/// App Store (sandbox) sürümünde klasör izinleri: kullanıcı bir klasörü bir kez seçer, güvenlik kapsamlı
/// yer imi olarak saklanır. GitHub sürümünde her şey serbesttir, bu tür hiçbir şey sormaz.
enum FolderAccess {
    private static let key = "FolderBookmarks"
    private static var active: [(url: URL, data: Data)] = []

    /// Açılışta kayıtlı izinleri etkinleştir
    static func restore() {
        #if APPSTORE
        let datas = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        var keep: [Data] = []
        var seen = Set<String>()
        for d in datas {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: d, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            let saved: Data
            if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                saved = fresh
            } else {
                saved = d
            }
            if url.startAccessingSecurityScopedResource() {
                active.append((url, saved))
                keep.append(saved)
            }
        }
        UserDefaults.standard.set(keep, forKey: key)
        #endif
    }

    static var grantedFolders: [String] { active.map { $0.url.path } }

    static func existingAncestor(of path: String) -> String {
        var p = path
        while !p.isEmpty, p != "/", !FileManager.default.fileExists(atPath: p) { p = (p as NSString).deletingLastPathComponent }
        return p.isEmpty ? "/" : p
    }

    static func canRead(_ dir: String) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: dir)) != nil
    }

    static func canWrite(_ dir: String) -> Bool {
        access(dir, W_OK) == 0
    }

    /// Gerekiyorsa izin ister. false → kullanıcı vazgeçti.
    @discardableResult
    static func ensure(_ dir: String, write: Bool) -> Bool {
        #if APPSTORE
        if write ? canWrite(dir) : canRead(dir) { return true }
        Dialogs.activate()
        let panel = NSOpenPanel()
        panel.title = L("Klasör izni")
        panel.message = LF("%@, “%@” klasörüne erişmek için izninizi istiyor. Bu klasörü (ya da her seferinde sorulmaması için ana klasörünüzü) seçip “İzin Ver”e basın.", AppInfo.name, (dir as NSString).lastPathComponent)
        panel.prompt = L("İzin Ver")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: dir)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        remember(url)
        return write ? canWrite(dir) : canRead(dir)
        #else
        return true
        #endif
    }

    /// Ayarlar'dan: ana klasöre bir kez izin ver
    static func grantHome() {
        #if APPSTORE
        let panel = NSOpenPanel()
        panel.title = L("Klasör izni")
        panel.message = L("Ana klasörünüz seçili. “İzin Ver”e basarak altındaki tüm klasörlerde sormadan çalışmasına izin verebilirsiniz.")
        panel.prompt = L("İzin Ver")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: AppInfo.realHome)
        Dialogs.activate()
        if panel.runModal() == .OK, let url = panel.url { remember(url) }
        #endif
    }

    static func resetAll() {
        for item in active { item.url.stopAccessingSecurityScopedResource() }
        active = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func remember(_ url: URL) {
        guard let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        let path = url.standardizedFileURL.path
        if let idx = active.firstIndex(where: { $0.url.standardizedFileURL.path == path }) {
            active[idx].url.stopAccessingSecurityScopedResource()
            active.remove(at: idx)
        }
        if url.startAccessingSecurityScopedResource() {
            active.append((url, data))
        }
        UserDefaults.standard.set(active.map(\.data), forKey: key)
    }
}
