#if !APPSTORE
import AppKit

/// GitHub Releases üzerinden yeni sürüm denetimi (anonim API, kimlik bilgisi yok).
enum UpdateChecker {
    static let repo = "mstcvk/MacRAR"
    static let releasesPage = URL(string: "https://github.com/mstcvk/MacRAR/releases/latest")!
    private static let lastCheckKey = "UpdateLastCheck"
    private static let skipKey = "UpdateSkippedVersion"
    private static let interval: TimeInterval = 24 * 3600

    static var currentVersion: String {
        if let v = ProcessInfo.processInfo.environment["MACRAR_DEBUG_VERSION"] { return v }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Uygulama açılışında: günde en fazla bir kez, sessizce.
    static func checkAutomatically() {
        if ProcessInfo.processInfo.environment["MACRAR_NO_UPDATE_CHECK"] != nil { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        if Date().timeIntervalSince1970 - last < interval { return }
        check(manual: false)
    }

    /// Menüden: sonucu her durumda bildirir.
    static func check(manual: Bool) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacRAR/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { data, response, error in
            DispatchQueue.main.async {
                guard error == nil, let data,
                      let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String else {
                    if manual { Dialogs.error(L("Güncelleme denetlenemedi"), L("GitHub'a ulaşılamadı. İnternet bağlantınızı kontrol edin.")) }
                    return
                }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
                let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                let rawPageURL = (json["html_url"] as? String).flatMap(URL.init(string:))
                let pageURL = (rawPageURL?.scheme?.lowercased() == "https" ? rawPageURL : nil) ?? releasesPage
                // "İndir" doğrudan DMG'yi indirsin; yoksa sürüm sayfası (yalnızca https)
                let assets = (json["assets"] as? [[String: Any]]) ?? []
                let rawDmgURL = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }
                    .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:))
                let dmgURL = rawDmgURL?.scheme?.lowercased() == "https" ? rawDmgURL : nil
                let notes = (json["body"] as? String) ?? ""
                if isNewer(latest, than: currentVersion) {
                    if !manual, UserDefaults.standard.string(forKey: skipKey) == latest { return }
                    let show = { present(latest: latest, page: dmgURL ?? pageURL, notes: notes) }
                    // Otomatik denetimde açık bir soru/işlem varsa bitmesini bekle
                    if manual { show() } else { Dialogs.whenIdle(show) }
                } else if manual {
                    Dialogs.info(L("Güncel sürümü kullanıyorsunuz"), LF("MacRAR %@ en son sürüm.", currentVersion))
                }
            }
        }.resume()
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        func splitVersion(_ s: String) -> (nums: [Int], pre: String?) {
            let parts = s.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            let nums = parts[0].split(separator: ".").map { Int($0) ?? 0 }
            let pre = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
            return (nums, pre)
        }
        let va = splitVersion(a)
        let vb = splitVersion(b)
        for i in 0..<max(va.nums.count, vb.nums.count) {
            let x = i < va.nums.count ? va.nums[i] : 0
            let y = i < vb.nums.count ? vb.nums[i] : 0
            if x != y { return x > y }
        }
        switch (va.pre, vb.pre) {
        case (nil, .some): return true     // kararlı sürüm ön-sürümden yenidir (1.5.0 > 1.5.0-beta1)
        case (.some, nil): return false
        case (.some(let pa), .some(let pb)): return pa.localizedStandardCompare(pb) == .orderedDescending
        case (nil, nil): return false
        }
    }

    private static func present(latest: String, page: URL, notes: String) {
        Dialogs.activate()
        let alert = NSAlert()
        alert.messageText = LF("MacRAR %@ sürümü çıktı", latest)
        var info = LF("Kullandığınız sürüm: %@. Yeni sürümü GitHub'dan indirip Uygulamalar klasörüne sürükleyerek güncelleyebilirsiniz.", currentVersion)
        // Markdown işaretlerini sadeleştir, ilk satırları göster
        let lines = notes.components(separatedBy: "\n").map { line -> String in
            var l = line.trimmingCharacters(in: .whitespaces)
            while l.hasPrefix("#") { l.removeFirst() }
            l = l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if l.hasPrefix("- ") { l = "• " + l.dropFirst(2) }
            return l.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        if !lines.isEmpty {
            let shown = lines.prefix(7)
            info += "\n\n" + shown.joined(separator: "\n") + (lines.count > shown.count ? "\n…" : "")
        }
        alert.informativeText = info
        alert.addButton(withTitle: L("İndir"))
        alert.addButton(withTitle: L("Daha Sonra"))
        alert.addButton(withTitle: L("Bu Sürümü Atla"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(page)
        case .alertThirdButtonReturn: UserDefaults.standard.set(latest, forKey: skipKey)
        default: break
        }
    }
}

#endif
