import AppKit

/// Tüm arşiv işlemleri: hem pencereden hem de Finder hızlı eylemlerinden kullanılır.
enum Ops {

    // MARK: Ortak iş çalıştırıcı (ilerleme penceresiyle)

    static func runJob(title: String, stages: [Stage], cwd: String? = nil,
                       host: NSWindow?, totalFiles: Int?, stripPrefix: String? = nil,
                       displayName: ((String) -> String)? = nil,
                       completion: @escaping (RarResult) -> Void) {
        let panel = ProgressPanel(title: title)
        panel.stripPrefix = stripPrefix
        let job = RarJob()
        var sawPercent = false
        var fileIndex = 0
        var lastName = ""
        job.onEvent = { ev in
            switch ev {
            case .file(let name):
                panel.setFile(displayName?(name) ?? name)
                if name != lastName {
                    lastName = name
                    fileIndex += 1
                    // Yüzde bilgisi gelmeyen boru hattı işlemlerinde dosya sayısına göre ilerle
                    if !sawPercent, let total = totalFiles, total > 0 {
                        panel.setFraction(Double(min(fileIndex, total)) / Double(total))
                    }
                }
            case .progress(let pct):
                // rar/unrar/7zz yüzdesi arşivin toplam ilerlemesidir
                sawPercent = true
                panel.setFraction(Double(pct) / 100.0)
            }
        }
        panel.onCancel = { job.cancel() }
        panel.show(on: host)
        job.start(stages: stages, cwd: cwd) { result in
            panel.dismiss()
            completion(result)
        }
    }

    static func runJob(title: String, tool: RarTool, args: [String], cwd: String? = nil,
                       host: NSWindow?, totalFiles: Int?, stripPrefix: String? = nil,
                       completion: @escaping (RarResult) -> Void) {
        runJob(title: title, stages: [(tool, args)], cwd: cwd, host: host, totalFiles: totalFiles, stripPrefix: stripPrefix, completion: completion)
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    // MARK: Listeleme (şifre döngüsüyle)

    /// Arşivi listeler; gerekirse şifre sorar. İptalde nil döner.
    static func listInteractive(archive: String, password: inout String?) -> ArchiveInfo? {
        let folder = (archive as NSString).deletingLastPathComponent
        if Formats.isMultiVolume(archive) || !FileManager.default.isReadableFile(atPath: archive) {
            guard FolderAccess.ensure(folder, write: false) else { return nil }
        }
        var wrong = false
        let startedWithPassword = password?.isEmpty == false
        while true {
            switch RarRunner.list(archive, password: password) {
            case .ok(var info):
                if wrong { info.headersEncrypted = true }   // şifre olmadan listelenemedi
                // Bilinen şifreyle yeniden listeleme (Yenile, ekleme/silme sonrası): 7zz çıktısı başlıkların şifreli
                // olduğunu söylemez; şifresiz bir deneme yapılır, yoksa sonraki eklemede -mhe=on düşerdi
                else if startedWithPassword, info.hasEncryptedFiles || info.entries.isEmpty,
                        case .wrongPassword = RarRunner.list(archive, password: nil) {
                    info.headersEncrypted = true
                }
                return info
            case .wrongPassword:
                guard let pw = Dialogs.askPassword(archiveName: name(archive), wrong: wrong) else { return nil }
                password = pw
                wrong = true
            case .error(let r):
                if r.notArchive {
                    Dialogs.error(L("Arşiv açılamadı"), LF("\"%@\" desteklenen bir arşiv değil.", name(archive)))
                } else {
                    Dialogs.error(L("Arşiv açılamadı"), r.errorSummary, details: r.output)
                }
                return nil
            }
        }
    }

    // MARK: Çıkartma

    /// Çıkartılacak öğeler arasında şifreli olan var mı? (names nil → tüm arşiv)
    static func needsPassword(info: ArchiveInfo, names: [String]?) -> Bool {
        if info.headersEncrypted { return true }
        guard let names else { return info.hasEncryptedFiles }
        return info.entries.contains { e in
            e.encrypted && names.contains { n in e.name == n || e.name.hasPrefix(n + "/") }
        }
    }

    enum OverwriteArg { case overwrite, rename, skip }

    /// macOS üstverisi (__MACOSX klasörü, ._ad AppleDouble dosyaları) çıkartılmaz; Arşiv İzlencesi de bunları ayrı dosya olarak bırakmaz
    static let skipMetadataArgs = ["-xr!__MACOSX", "-xr!._*"]

    static func extractStages(info: ArchiveInfo, names: [String]?, dest: String, password: String?, mode: OverwriteArg) -> [Stage] {
        let ow = mode == .overwrite ? "-aoa" : (mode == .rename ? "-aou" : "-aos")
        // Seçilen adlarda ? veya * varsa joker kapatılır (-spd); o zaman -xr! desenleri de çalışmaz,
        // seçilen klasörlerin altındaki üstveri girdileri tek tek dışlanır
        let skipMetadata: [String]
        if let names, ToolArgs.hasWildcards(names) {
            let excluded = info.metadataNames.filter { m in names.contains { m.hasPrefix($0 + "/") } }
            skipMetadata = [ToolArgs.literalNames] + ToolArgs.excludeListArgs(excluded)
        } else {
            skipMetadata = skipMetadataArgs
        }
        if info.tarCompressed {
            var inner = ["x", "-si", "-ttar", "-y", "-bb1", ow, "-o" + dest] + skipMetadata
            if let names { inner += ["--"] + names }
            return [(.sevenZip, ["x", "-so", RarRunner.passwordArg7z(password), "--", info.path]),
                    (.sevenZip, inner)]
        }
        var args = ["x", "-y", "-bsp1", "-bb1", ow, RarRunner.passwordArg7z(password), "-o" + dest] + skipMetadata + ["--", info.path]
        if let names { args += names }
        return [(.sevenZip, args)]
    }

    /// names: nil ise tüm arşiv. completion(success, kullanılan şifre)
    static func extract(info: ArchiveInfo, names: [String]?, dest: String, password: String?,
                        host: NSWindow?, quiet: Bool = false, completion: @escaping (Bool, String?) -> Void) {
        guard !info.hasUnsafePaths else {
            Dialogs.error(L("Çıkartma reddedildi"), L("Arşivde güvenli olmayan yollar var (../ veya mutlak yol). Bu arşiv çıkartılmadı."))
            completion(false, password); return
        }
        guard FolderAccess.ensure(FolderAccess.existingAncestor(of: dest), write: true) else { completion(false, password); return }
        var pw = password
        if needsPassword(info: info, names: names), pw == nil {
            guard let p = Dialogs.askPassword(archiveName: name(info.path)) else { completion(false, nil); return }
            pw = p
        }
        // Üzerine yazma kontrolü. Sembolik bağ izlenmez: kırık bir bağ da hedefte çakışmadır.
        let tops = topLevelNames(info: info, names: names)
        let existing = tops.filter { entryExists((dest as NSString).appendingPathComponent($0)) }
        // Denetim kaçırırsa (denetim ile çıkartma arasında oluşan öğe) üzerine yazmak yerine yeniden adlandır
        var mode: OverwriteArg = .rename
        if !existing.isEmpty {
            switch Dialogs.askOverwrite(existing: existing, dest: dest) {
            case .overwrite: mode = .overwrite
            case .rename: mode = .rename
            case .skip: mode = .skip
            case .cancel: completion(false, pw); return
            }
        }
        let count = names == nil ? info.entries.count : nil
        runExtract(info: info, names: names, dest: dest, password: pw, mode: mode, host: host, count: count, quiet: quiet, completion: completion)
    }

    private static func runExtract(info: ArchiveInfo, names: [String]?, dest: String, password: String?, mode: OverwriteArg,
                                   host: NSWindow?, count: Int?, quiet: Bool, completion: @escaping (Bool, String?) -> Void) {
        if info.legacyNames {
            runLegacyExtract(info: info, names: names, dest: dest, password: password, mode: mode, host: host, count: count, quiet: quiet, completion: completion)
            return
        }
        let stages = extractStages(info: info, names: names, dest: dest, password: password, mode: mode)
        let quarantine = Quarantine.value(of: info.path)
        let started = Date()
        func finish(_ r: RarResult) {
            if r.cancelled { completion(false, password); return }
            if r.wrongPassword {
                guard let pw = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, password); return }
                runExtract(info: info, names: names, dest: dest, password: pw, mode: mode, host: host, count: count, quiet: quiet, completion: completion)
                return
            }
            if !r.ok {
                Dialogs.error(L("Çıkartma başarısız"), r.errorSummary, details: r.output)
                completion(false, password)
                return
            }
            if r.code == 1, !quiet {
                Dialogs.info(L("Çıkartma uyarılarla tamamlandı"), r.errorSummary)
            }
            completion(true, password)
        }
        runJob(title: LF("Çıkartılıyor: %@", name(info.path)), stages: stages, host: host, totalFiles: count, stripPrefix: dest) { r in
            // Yarım kalan çıkartmalar dahil, yazılan her öğe arşivin karantinasını alır (sonuç işlenmeden, açılmadan önce)
            guard let quarantine else { finish(r); return }
            let tops = topLevelNames(info: info, names: names)
            DispatchQueue.global(qos: .userInitiated).async {
                Quarantine.apply(quarantine, dest: dest, tops: tops, since: started)
                DispatchQueue.main.async { finish(r) }
            }
        }
    }

    // MARK: Windows ZIP'lerinde Türkçe adlar

    enum AddPlan: Equatable { case add, replaceFirst([String]), refuse }

    /// Windows ZIP'ine aynı (Türkçe) adlı öğe eklemek: 7zz eski girdiyi kendi adıyla tanımadığından yanına ikinci
    /// bir girdi yazar. Dosyaysa eski girdi önce silinir (güncelleme); klasörse ya da arşivde o ad bir klasörse
    /// adlar karışacağından reddedilir.
    static func addPlan(info: ArchiveInfo, items: [String]) -> AddPlan {
        guard info.legacyNames else { return .add }
        var replace: [String] = []
        for item in items {
            let name = (item as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
            let legacy = info.entries.filter { e in
                e.sevenZipName != nil && (e.name == name || e.name.hasPrefix(name + "/"))
            }
            guard !legacy.isEmpty else { continue }
            let exact = legacy.filter { $0.name == name && !$0.isDirectory }
            if isDirectoryPath(item) || exact.count != 1 || legacy.count != 1 { return .refuse }
            replace.append(exact[0].sevenZipName!)
        }
        return replace.isEmpty ? .add : .replaceFirst(replace)
    }

    /// Windows ZIP'i (CP857 adlar): 7zz hedefle aynı diskteki geçici klasöre çıkartır, adlar Türkçe'ye çevrilip
    /// kipe göre hedefe taşınır. İptal ya da yanlış şifrede hedefe hiçbir şey düşmez.
    private static func runLegacyExtract(info: ArchiveInfo, names: [String]?, dest: String, password: String?, mode: OverwriteArg,
                                         host: NSWindow?, count: Int?, quiet: Bool, completion: @escaping (Bool, String?) -> Void) {
        let staging = CompressOptions.temporaryDirectory(near: dest)
        let stages = extractStages(info: info, names: names, dest: staging, password: password, mode: .overwrite)
        let quarantine = Quarantine.value(of: info.path)
        let started = Date()
        runJob(title: LF("Çıkartılıyor: %@", name(info.path)), stages: stages, host: host, totalFiles: count, stripPrefix: staging,
               displayName: LegacyZipNames.restore) { r in
            if r.cancelled {
                try? FileManager.default.removeItem(atPath: staging)
                completion(false, password); return
            }
            if r.wrongPassword {
                try? FileManager.default.removeItem(atPath: staging)
                guard let pw = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, password); return }
                runLegacyExtract(info: info, names: names, dest: dest, password: pw, mode: mode, host: host, count: count, quiet: quiet, completion: completion)
                return
            }
            // Başarılı ya da yarım: çıkanlar doğru adlarla hedefe taşınır (7zz'nin hedefe doğrudan yazdığı normal yoldaki gibi)
            DispatchQueue.global(qos: .userInitiated).async {
                _ = finishLegacyExtract(staging: staging, dest: dest, mode: mode, quarantine: quarantine, started: started)
                DispatchQueue.main.async {
                    if !r.ok {
                        Dialogs.error(L("Çıkartma başarısız"), r.errorSummary, details: r.output)
                        completion(false, password); return
                    }
                    if r.code == 1, !quiet { Dialogs.info(L("Çıkartma uyarılarla tamamlandı"), r.errorSummary) }
                    completion(true, password)
                }
            }
        }
    }

    /// 7zz'nin geçici klasöre çıkarttığı Windows ZIP öğelerini tamamlar: adlardaki 7zz bayt karakterlerini
    /// (U+EF80…U+EFFF) doğru Türkçe adlara çevirir, karantinayı uygular, üst düzey öğeleri kipe göre hedefe
    /// taşır ve geçici klasörü siler. Dönüş: hedefe taşınan üst düzey öğelerin son adları.
    static func finishLegacyExtract(staging: String, dest: String, mode: OverwriteArg, quarantine: Data?, started: Date) -> [String] {
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: staging) }
        restoreNames(in: staging)
        let tops = rawContents(staging)
        // Geçici klasördeki her şey bu çıkartmadan; karantina taşımadan önce verilir (birleştirilen klasörlerde de geçerli)
        if let quarantine { Quarantine.apply(quarantine, dest: staging, tops: tops, since: .distantPast) }
        try? fm.createDirectory(atPath: dest, withIntermediateDirectories: true)
        var moved: [String] = []
        for name in tops {
            let src = (staging as NSString).appendingPathComponent(name)
            if let final = place(src, at: (dest as NSString).appendingPathComponent(name), mode: mode) {
                moved.append((final as NSString).lastPathComponent)
            }
        }
        return moved
    }

    /// Klasör ağacında, en derinden başlayarak, 7zz bayt karakterli adları doğru adlara çevirir.
    /// Doğru adlı bir öğe zaten varsa o öğeye dokunulmaz (üzerine yazılmaz).
    private static func restoreNames(in dir: String) {
        let fm = FileManager.default
        for name in rawContents(dir) {
            let path = (dir as NSString).appendingPathComponent(name)
            if isDirectoryPath(path), !isSymlink(path) { restoreNames(in: path) }
            guard LegacyZipNames.hasSevenZipBytes(name) else { continue }
            let target = (dir as NSString).appendingPathComponent(LegacyZipNames.restore(name))
            if !entryExists(target) { try? fm.moveItem(atPath: path, toPath: target) }
        }
    }

    /// Öğeyi hedefe koyar: hedef yoksa taşır; varsa üzerine yaz (dosya değişir, klasör birleşir),
    /// yeniden adlandır (" 2" eki) ya da atla. Dönüş: öğenin son yolu, atlandıysa nil.
    private static func place(_ src: String, at dst: String, mode: OverwriteArg) -> String? {
        let fm = FileManager.default
        guard entryExists(dst) else { return (try? fm.moveItem(atPath: src, toPath: dst)) != nil ? dst : nil }
        switch mode {
        case .skip:
            return nil
        case .rename:
            let u = uniquePath(dst)
            return (try? fm.moveItem(atPath: src, toPath: u)) != nil ? u : nil
        case .overwrite:
            if isDirectoryPath(src), !isSymlink(src), isDirectoryPath(dst), !isSymlink(dst) {
                for child in rawContents(src) {
                    _ = place((src as NSString).appendingPathComponent(child), at: (dst as NSString).appendingPathComponent(child), mode: .overwrite)
                }
                return dst
            }
            try? fm.removeItem(atPath: dst)
            return (try? fm.moveItem(atPath: src, toPath: dst)) != nil ? dst : nil
        }
    }

    /// readdir ile klasör içeriği ("._" dosyaları dahil; FileManager bunları gizler)
    private static func rawContents(_ path: String) -> [String] {
        guard let d = opendir(path) else { return [] }
        defer { closedir(d) }
        var out: [String] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
            if name != ".", name != ".." { out.append(name) }
        }
        return out
    }

    private static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    // MARK: Test

    static func test(info: ArchiveInfo, password: String?, host: NSWindow?, completion: @escaping (Bool, String?) -> Void) {
        var pw = password
        if info.hasEncryptedFiles, pw == nil {
            guard let p = Dialogs.askPassword(archiveName: name(info.path)) else { completion(false, nil); return }
            pw = p
        }
        runTest(info: info, password: pw, host: host, completion: completion)
    }

    private static func runTest(info: ArchiveInfo, password: String?, host: NSWindow?, completion: @escaping (Bool, String?) -> Void) {
        runJob(title: LF("Test ediliyor: %@", name(info.path)), stages: testStages(info: info, password: password), host: host, totalFiles: info.entries.count) { r in
            if r.cancelled { completion(false, password); return }
            if r.wrongPassword {
                guard let pw = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, password); return }
                runTest(info: info, password: pw, host: host, completion: completion)
                return
            }
            if r.ok {
                Dialogs.info(L("Test başarılı"), LF("\"%@\" arşivinde hata bulunmadı.", name(info.path)))
            } else {
                Dialogs.error(L("Test başarısız"), r.errorSummary, details: r.output)
            }
            completion(r.ok, password)
        }
    }

    static func testStages(info: ArchiveInfo, password: String?) -> [Stage] {
        if info.tarCompressed {
            return [(.sevenZip, ["x", "-so", RarRunner.passwordArg7z(password), "--", info.path]),
                    (.sevenZip, ["t", "-si", "-ttar", "-bb1"])]
        }
        return [(.sevenZip, ["t", "-bsp1", "-bb1", RarRunner.passwordArg7z(password), "--", info.path])]
    }

    // MARK: Sıkıştırma

    static func compress(items: [String], options: CompressOptions, host: NSWindow?, completion: @escaping (Bool, String) -> Void) {
        var o = options
        if o.format.isRar, !RarTools.ensureAvailable() { completion(false, o.archivePath); return }
        guard FolderAccess.ensure((o.archivePath as NSString).deletingLastPathComponent, write: true) else { completion(false, o.archivePath); return }
        if FileManager.default.fileExists(atPath: o.archivePath) {
            let alert = NSAlert()
            alert.messageText = LF("\"%@\" zaten var", name(o.archivePath))
            if o.format.supportsAppend {
                // Mevcut arşiv şifreli mi? (şifresiz listeleme denemesi)
                var existingEncrypted = false
                switch RarRunner.list(o.archivePath, password: nil) {
                case .ok(let ex): existingEncrypted = ex.hasEncryptedFiles
                case .wrongPassword: existingEncrypted = true
                case .error: break
                }
                if existingEncrypted {
                    alert.informativeText = L("Aynı adlı mevcut arşiv şifreli. Yeni, şifresiz bir arşiv oluşturulsun mu, yoksa dosyalar şifreli arşive mi eklensin?")
                    alert.addButton(withTitle: L("Yeni Arşiv Oluştur"))
                    alert.addButton(withTitle: L("Şifreli Arşive Ekle…"))
                    alert.addButton(withTitle: L("İptal"))
                    Dialogs.activate()
                    switch alert.runModal() {
                    case .alertFirstButtonReturn:
                        o.archivePath = uniquePath(o.archivePath)
                    case .alertSecondButtonReturn:
                        var pw: String? = nil
                        guard let existing = listInteractive(archive: o.archivePath, password: &pw) else { completion(false, o.archivePath); return }
                        add(info: existing, items: items, password: pw, host: host) { ok, _ in completion(ok, o.archivePath) }
                        return
                    default:
                        completion(false, o.archivePath); return
                    }
                } else {
                    alert.informativeText = L("Yeni bir arşiv oluşturulsun mu, yoksa dosyalar mevcut arşive mi eklensin?")
                    alert.addButton(withTitle: L("Yeni Arşiv Oluştur"))
                    alert.addButton(withTitle: L("Mevcut Arşive Ekle"))
                    alert.addButton(withTitle: L("İptal"))
                    Dialogs.activate()
                    switch alert.runModal() {
                    case .alertFirstButtonReturn: o.archivePath = uniquePath(o.archivePath)
                    case .alertSecondButtonReturn: break
                    default: completion(false, o.archivePath); return
                    }
                }
            } else {
                alert.informativeText = L("Bu biçimde mevcut arşive ekleme yapılamaz. Yeni bir arşiv oluşturulsun mu?")
                alert.addButton(withTitle: L("Yeni Arşiv Oluştur"))
                alert.addButton(withTitle: L("İptal"))
                Dialogs.activate()
                if alert.runModal() == .alertFirstButtonReturn { o.archivePath = uniquePath(o.archivePath) } else { completion(false, o.archivePath); return }
            }
        }
        let cwd = (o.archivePath as NSString).deletingLastPathComponent
        let steps = o.buildSteps(items: items)
        runSteps(steps, index: 0, archive: o.archivePath, cwd: cwd, host: host) { ok, path, warnings in
            guard ok else { completion(false, path); return }
            // tar.gz/xz/bz2'de "kaynakları sil": iş tamamen bitince, güvenliyse Çöp'e taşı
            let remove = o.sourcesToRemoveAfterSuccess(items: items, hadWarnings: !warnings.isEmpty)
            var keptNote: String? = nil
            if o.removesSourcesAfterSuccess, remove.isEmpty {
                keptNote = o.archiveIsInsideSource(items: items)
                    ? L("Arşiv kaynak klasörün içinde olduğu için kaynak dosyalar silinmedi.")
                    : L("Bazı dosyalar arşive girmediği için kaynak dosyalar silinmedi.")
            }
            // Okunamayan / atlanan dosyalar (kod 1): arşiv oluştu ama eksik olabilir, sessiz geçme
            if !warnings.isEmpty || keptNote != nil {
                let text = (warnings + [keptNote].compactMap { $0 }).joined(separator: "\n\n")
                Dialogs.info(L(warnings.isEmpty ? "Sıkıştırma tamamlandı" : "Sıkıştırma uyarılarla tamamlandı"), text)
            }
            if !remove.isEmpty { trashSources(remove) }
            completion(true, path)
        }
    }

    /// Kaynakları Çöp'e taşır (geri alınabilir); taşınamayanları bildirir
    private static func trashSources(_ paths: [String]) {
        var failed: [String] = []
        for p in paths {
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) }
            catch { failed.append(name(p)) }
        }
        if !failed.isEmpty {
            Dialogs.error(L("Kaynak dosyalar Çöp'e taşınamadı"), failed.prefix(10).joined(separator: "\n"))
        }
    }

    private static func runSteps(_ steps: [CompressOptions.Step], index: Int, archive: String, cwd: String,
                                 host: NSWindow?, warnings: [String] = [], completion: @escaping (Bool, String, [String]) -> Void) {
        guard index < steps.count else { completion(true, archive, warnings); return }
        let step = steps[index]
        let suffix = steps.count > 1 ? " (\(index + 1)/\(steps.count))" : ""
        runJob(title: "\(L(step.title)): \(name(archive))\(suffix)", tool: step.tool, args: step.args, cwd: cwd, host: host, totalFiles: nil) { r in
            step.cleanup?()
            if r.cancelled {
                steps[(index + 1)...].forEach { $0.cleanup?() }
                completion(false, archive, warnings); return
            }
            if !r.ok {
                steps[(index + 1)...].forEach { $0.cleanup?() }
                Dialogs.error(L("Sıkıştırma başarısız"), r.errorSummary, details: r.output)
                completion(false, archive, warnings)
                return
            }
            let more = r.hasWarnings ? warnings + [r.errorSummary] : warnings
            runSteps(steps, index: index + 1, archive: archive, cwd: cwd, host: host, warnings: more, completion: completion)
        }
    }

    // MARK: Mevcut arşive dosya ekleme / silme

    static func add(info: ArchiveInfo, items: [String], password: String?, host: NSWindow?, completion: @escaping (Bool, String?) -> Void) {
        guard info.supportsModification else {
            Dialogs.error(L("Desteklenmiyor"), L("tar.gz / tar.xz türü arşivlere dosya eklenemez. Yeni bir arşiv oluşturun."))
            completion(false, password); return
        }
        if info.kind == .rar, !RarTools.ensureAvailable() { completion(false, password); return }
        guard FolderAccess.ensure((info.path as NSString).deletingLastPathComponent, write: true) else { completion(false, password); return }
        let plan = addPlan(info: info, items: items)
        if plan == .refuse {
            Dialogs.error(L("Eklenemedi"), L("Arşivde Windows'ta oluşturulmuş aynı adlı bir klasör var; üzerine eklemek adları karıştırır. Klasörü ayrı bir arşive ekleyin."))
            completion(false, password); return
        }
        var pw = password
        if info.hasEncryptedFiles, pw == nil {
            guard let p = Dialogs.askPassword(archiveName: name(info.path)) else { completion(false, nil); return }
            pw = p
        }
        if case .replaceFirst(let old) = plan {
            // Aynı adlı eski (Windows) girdi önce silinir, sonra yenisi eklenir: arşivde tek ve doğru adlı kalır
            runJob(title: LF("Ekleniyor: %@", name(info.path)), stages: deleteStages(info: info, names: old, password: pw), host: host, totalFiles: nil) { r in
                if r.cancelled { completion(false, pw); return }
                guard r.ok else { Dialogs.error(L("Ekleme başarısız"), r.errorSummary, details: r.output); completion(false, pw); return }
                var updated = info
                updated.entries.removeAll { e in e.sevenZipName.map(old.contains) ?? false }
                add(info: updated, items: items, password: pw, host: host, completion: completion)
            }
            return
        }
        runJob(title: LF("Ekleniyor: %@", name(info.path)), stages: addStages(info: info, items: items, password: pw), host: host, totalFiles: nil) { r in
            if r.cancelled { completion(false, pw); return }
            if r.wrongPassword {
                guard let p = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, pw); return }
                add(info: info, items: items, password: p, host: host, completion: completion)
                return
            }
            if !r.ok { Dialogs.error(L("Ekleme başarısız"), r.errorSummary, details: r.output) }
            completion(r.ok, pw)
        }
    }

    static func delete(info: ArchiveInfo, names: [String], password: String?, host: NSWindow?, completion: @escaping (Bool, String?) -> Void) {
        guard info.supportsModification else {
            Dialogs.error(L("Desteklenmiyor"), L("tar.gz / tar.xz türü arşivlerden dosya silinemez."))
            completion(false, password); return
        }
        if info.kind == .rar, !RarTools.ensureAvailable() { completion(false, password); return }
        guard FolderAccess.ensure((info.path as NSString).deletingLastPathComponent, write: true) else { completion(false, password); return }
        var pw = password
        if info.headersEncrypted, pw == nil {
            guard let p = Dialogs.askPassword(archiveName: name(info.path)) else { completion(false, nil); return }
            pw = p
        }
        runJob(title: LF("Siliniyor: %@", name(info.path)), stages: deleteStages(info: info, names: names, password: pw), host: host, totalFiles: nil) { r in
            if r.cancelled { completion(false, pw); return }
            if r.wrongPassword {
                guard let p = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, pw); return }
                delete(info: info, names: names, password: p, host: host, completion: completion)
                return
            }
            if !r.ok { Dialogs.error(L("Silme başarısız"), r.errorSummary, details: r.output) }
            completion(r.ok, pw)
        }
    }

    static func addStages(info: ArchiveInfo, items: [String], password pw: String?) -> [Stage] {
        switch info.kind {
        case .rar:
            return [(.rar, ["a", "-ep1", "-y"] + RarRunner.rarPasswordArgs(pw, encryptHeaders: info.headersEncrypted) + ["--", info.path] + items)]
        case .other:
            var args = ["a", "-y", "-bsp1", "-bb1", ToolArgs.literalNames] + ToolArgs.updatePassword7z(pw)
            if info.headersEncrypted, pw?.isEmpty == false { args.append("-mhe=on") }
            return [(.sevenZip, args + ["--", info.path] + items)]
        }
    }

    static func deleteStages(info: ArchiveInfo, names: [String], password pw: String?) -> [Stage] {
        switch info.kind {
        case .rar:
            return [(.rar, ["d", "-y"] + RarRunner.rarPasswordArgs(pw) + ["--", info.path] + names)]
        case .other:
            return [(.sevenZip, ["d", "-y", "-bsp1", "-bb1", ToolArgs.literalNames] + ToolArgs.updatePassword7z(pw) + ["--", info.path] + names)]
        }
    }

    // MARK: Hedef klasör yardımcıları

    static func folderNamedAfterArchive(_ archive: String) -> String {
        let ns = archive as NSString
        var base = (ns.deletingPathExtension as NSString).lastPathComponent
        // çok parçalı arşivlerde "ad.part1" → "ad", "ad.7z.001" → "ad"
        if let r = base.range(of: #"\.part\d+$"#, options: [.regularExpression, .caseInsensitive]) { base.removeSubrange(r) }
        if ns.pathExtension.range(of: #"^\d{3}$"#, options: .regularExpression) != nil {
            base = (base as NSString).deletingPathExtension
        }
        // ad.tar.gz → ad
        if base.lowercased().hasSuffix(".tar") { base = String(base.dropLast(4)) }
        return (ns.deletingLastPathComponent as NSString).appendingPathComponent(base)
    }

    /// Çıkartılacak üst düzey adlar (names nil → tüm arşiv)
    static func topLevelNames(info: ArchiveInfo, names: [String]?) -> [String] {
        guard let names else { return info.topLevelNames }
        var seen = Set<String>()
        return names.compactMap { n in
            // Windows ZIP'lerinde seçim 7zz adlarıyladır; hedefte doğru (Türkçe) adlar aranır
            guard var t = ArchivePath.topLevel(n) else { return nil }
            if info.legacyNames { t = LegacyZipNames.restore(t) }
            return seen.insert(t).inserted ? t : nil
        }
    }

    private static func entryExists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    static func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Çıkartma sonrası: çıkan üst düzey öğeleri Finder'da seçer (yoksa hedef klasörü)
    static func revealExtracted(info: ArchiveInfo, names: [String]?, dest: String) {
        guard Prefs.revealAfterExtract else { return }
        let urls = topLevelNames(info: info, names: names).map { URL(fileURLWithPath: (dest as NSString).appendingPathComponent($0)) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if urls.isEmpty { revealInFinder(dest) } else { NSWorkspace.shared.activateFileViewerSelecting(Array(urls.prefix(50))) }
    }
}
