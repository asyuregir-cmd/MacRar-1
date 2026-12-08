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
        job.onEvent = { [weak panel] ev in
            guard let panel else { return }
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
        panel.onCancel = { [weak job] in job?.cancel() }
        panel.show(on: host)
        job.start(stages: stages, cwd: cwd) { result in
            panel.onCancel = nil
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

    /// Arşivi ana thread'i kilitlemeden arka planda listeler; gerekirse ana thread'de şifre sorar.
    static func listInteractiveAsync(archive: String, password: String?, completion: @escaping (ArchiveInfo?, String?) -> Void) {
        let folder = (archive as NSString).deletingLastPathComponent
        if Formats.isMultiVolume(archive) || !FileManager.default.isReadableFile(atPath: archive) {
            guard FolderAccess.ensure(folder, write: false) else { completion(nil, password); return }
        }
        let startedWithPassword = password?.isEmpty == false
        func attempt(pw: String?, wrong: Bool) {
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = RarRunner.list(archive, password: pw)
                switch outcome {
                case .ok(var info):
                    if wrong {
                        info.headersEncrypted = true
                    } else if startedWithPassword, info.hasEncryptedFiles || info.entries.isEmpty,
                              case .wrongPassword = RarRunner.list(archive, password: nil) {
                        info.headersEncrypted = true
                    }
                    DispatchQueue.main.async { completion(info, pw) }
                case .wrongPassword:
                    DispatchQueue.main.async {
                        guard let nextPw = Dialogs.askPassword(archiveName: name(archive), wrong: wrong) else {
                            completion(nil, pw)
                            return
                        }
                        attempt(pw: nextPw, wrong: true)
                    }
                case .error(let r):
                    DispatchQueue.main.async {
                        if r.notArchive {
                            Dialogs.error(L("Arşiv açılamadı"), LF("\"%@\" desteklenen bir arşiv değil.", name(archive)))
                        } else {
                            Dialogs.error(L("Arşiv açılamadı"), r.errorSummary, details: r.output)
                        }
                        completion(nil, pw)
                    }
                }
            }
        }
        attempt(pw: password, wrong: false)
    }

    // MARK: Çıkartma

    /// Çıkartılacak öğeler arasında şifreli olan var mı? (names nil → tüm arşiv)
    static func needsPassword(info: ArchiveInfo, names: [String]?) -> Bool {
        if info.headersEncrypted { return true }
        guard let names else { return info.hasEncryptedFiles }
        return info.entries.contains { e in
            // Seçim 7zz adlarıyladır (Windows ZIP'lerinde doğru addan farklı)
            let toolName = e.sevenZipName ?? e.name
            return e.encrypted && names.contains { n in toolName == n || toolName.hasPrefix(n + "/") }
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
        // Seçilen adlar liste dosyasıyla (Türkçe harfler komut satırında ayrışıp eşleşmiyor; bkz. nameListArgs)
        let sel = names.map(ToolArgs.nameListArgs) ?? (switches: [], positional: [])
        if info.tarCompressed {
            var inner = ToolArgs.uniqued(["x", "-si", "-ttar", "-y", "-bb1", ow, "-o" + dest] + skipMetadata + sel.switches)
            if names != nil { inner += ["--"] + sel.positional }
            return [(.sevenZip, ["x", "-so", RarRunner.passwordArg7z(password), "--", info.path]),
                    (.sevenZip, inner)]
        }
        let args = ToolArgs.uniqued(["x", "-y", "-bsp1", "-bb1", ow, RarRunner.passwordArg7z(password), "-o" + dest] + skipMetadata + sel.switches)
            + ["--", info.path] + sel.positional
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
    /// Ekleme adımları (sırayla çalışır)
    static func addSequence(info: ArchiveInfo, items: [String], password: String?) -> [[Stage]] {
        if case .replaceFirst(let old) = addPlan(info: info, items: items) {
            // Önce yenisi eklenir (7zz adı farklı olduğundan eskisinin yanına), sonra eskisi silinir:
            // arada iptal ya da hata olursa eski dosya arşivde kalır
            return [addStages(info: info, items: items, password: password), deleteStages(info: info, names: old, password: password)]
        }
        return [addStages(info: info, items: items, password: password)]
    }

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
        // Geçici klasör hedefin kendi diskinde (hedef bir birimin kökü olsa bile): taşıma kopyalamaya dönüşmesin
        let staging = CompressOptions.temporaryDirectory(near: (dest as NSString).appendingPathComponent("x"))
        let stages = extractStages(info: info, names: names, dest: staging, password: password, mode: .overwrite)
        let quarantine = Quarantine.value(of: info.path)
        let started = Date()
        runJob(title: LF("Çıkartılıyor: %@", name(info.path)), stages: stages, host: host, totalFiles: count, stripPrefix: staging,
               displayName: LegacyZipNames.restore) { r in
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = concludeLegacyExtract(r, staging: staging, dest: dest, mode: mode, quarantine: quarantine, started: started)
                DispatchQueue.main.async {
                    switch outcome {
                    case .cancelled:
                        completion(false, password)
                    case .wrongPassword:
                        guard let pw = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, password); return }
                        runLegacyExtract(info: info, names: names, dest: dest, password: pw, mode: mode, host: host, count: count, quiet: quiet, completion: completion)
                    case .finished(let done):
                        if !done.failed.isEmpty {
                            Dialogs.error(L("Bazı öğeler hedefe taşınamadı"),
                                          LF("Şu öğeler hedef klasöre yazılamadı:\n%@\n\nÇıkartılan hâlleri şu klasörde duruyor:\n%@",
                                             done.failed.prefix(10).joined(separator: "\n"), done.keptStaging ?? ""))
                        }
                        if !r.ok {
                            Dialogs.error(L("Çıkartma başarısız"), r.errorSummary, details: r.output)
                            completion(false, password); return
                        }
                        if r.code == 1, !quiet { Dialogs.info(L("Çıkartma uyarılarla tamamlandı"), r.errorSummary) }
                        completion(done.failed.isEmpty, password)
                    }
                }
            }
        }
    }

    /// 7zz'nin geçici klasöre çıkarttığı Windows ZIP öğelerini tamamlar: adlardaki 7zz bayt karakterlerini
    /// (U+EF80…U+EFFF) doğru Türkçe adlara çevirir, karantinayı uygular, üst düzey öğeleri kipe göre hedefe
    /// taşır ve geçici klasörü siler. Dönüş: hedefe taşınan üst düzey öğelerin son adları.
    struct LegacyFinish {
        var moved: [String] = []        // hedefe taşınan üst düzey öğelerin son adları
        var failed: [String] = []       // hedefe taşınamayanlar
        var keptStaging: String? = nil  // taşınamayan varsa geçici klasör silinmez, yolu burada
    }

    enum LegacyOutcome { case cancelled, wrongPassword, finished(LegacyFinish) }

    /// 7zz işi bittikten sonraki adım. İptal ve yanlış şifrede geçici klasör silinir, hedefe hiçbir şey düşmez
    /// (7zz şifresiz öğeleri çıkartmış olsa bile). Başarılı ya da yarım kalan çıkartmada çıkanlar doğru adlarla
    /// hedefe taşınır (7zz'nin hedefe doğrudan yazdığı normal yoldaki gibi).
    static func concludeLegacyExtract(_ r: RarResult, staging: String, dest: String, mode: OverwriteArg, quarantine: Data?, started: Date) -> LegacyOutcome {
        if r.cancelled || r.wrongPassword {
            try? FileManager.default.removeItem(atPath: staging)
            return r.cancelled ? .cancelled : .wrongPassword
        }
        return .finished(finishLegacyExtract(staging: staging, dest: dest, mode: mode, quarantine: quarantine, started: started))
    }

    static func finishLegacyExtract(staging: String, dest: String, mode: OverwriteArg, quarantine: Data?, started: Date) -> LegacyFinish {
        let fm = FileManager.default
        var result = LegacyFinish()
        restoreNames(in: staging)
        let tops = rawContents(staging)
        // Geçici klasördeki her şey bu çıkartmadan; karantina taşımadan önce verilir (birleştirilen klasörlerde de geçerli)
        if let quarantine { Quarantine.apply(quarantine, dest: staging, tops: tops, since: .distantPast) }
        try? fm.createDirectory(atPath: dest, withIntermediateDirectories: true)
        for name in tops {
            let src = (staging as NSString).appendingPathComponent(name)
            switch place(src, at: (dest as NSString).appendingPathComponent(name), mode: mode) {
            case .placed(let final): result.moved.append((final as NSString).lastPathComponent)
            case .skipped: break
            case .failed: result.failed.append(name)
            }
        }
        // Taşınamayan bir şey kaldıysa geçici klasör silinmez (veri kaybolmasın), yolu bildirilir
        if result.failed.isEmpty { try? fm.removeItem(atPath: staging) } else { result.keptStaging = staging }
        return result
    }

    /// Klasör ağacında, en derinden başlayarak, 7zz bayt karakterli adları doğru adlara çevirir.
    /// Doğru adlı bir öğe zaten varsa o öğeye dokunulmaz (üzerine yazılmaz): klasörse birleşir, değilse yeni ad alır.
    private static func restoreNames(in dir: String) {
        let fm = FileManager.default
        for name in rawContents(dir) {
            let path = (dir as NSString).appendingPathComponent(name)
            if isDirectoryPath(path), !isSymlink(path) { restoreNames(in: path) }
            guard LegacyZipNames.hasSevenZipBytes(name) else { continue }
            let target = (dir as NSString).appendingPathComponent(LegacyZipNames.restore(name))
            if !entryExists(target) {
                try? fm.moveItem(atPath: path, toPath: target)
            } else if isRealDirectory(path), isRealDirectory(target) {
                // Eski kodlu klasör ile aynı adlı UTF-8 klasörü (sonradan eklenmiş dosyalar): tek klasörde birleşir
                for child in rawContents(path) {
                    _ = place((path as NSString).appendingPathComponent(child), at: (target as NSString).appendingPathComponent(child), mode: .rename)
                }
                _ = rmdir(path)   // POSIX rmdir: yalnız boşsa gider; taşınamayan kaldıysa yerinde kalır
            } else {
                // Yalnızca büyük-küçük harfle ayrılan iki ad ("ÖDEV.txt", "ödev.txt"): harf duyarsız diskte aynı
                // yer. 7zz'nin yeniden adlandırma kipi gibi ikincisi "_1" eki alır; bozuk adla kalmaz.
                try? fm.moveItem(atPath: path, toPath: renamedPath(target))
            }
        }
    }

    /// Öğeyi hedefe koyar: hedef yoksa taşır. Klasör var olan bir klasöre denk gelirse içine girilir ve kip her
    /// öğeye ayrı uygulanır (7zz -aoa/-aou/-aos gibi). Çakışan dosya: üzerine yaz, yeniden adlandır ("ad_1.uzantı",
    /// 7zz'nin verdiği ad) ya da atla.
    private enum Placement { case placed(String), skipped, failed }

    private static func place(_ src: String, at dst: String, mode: OverwriteArg) -> Placement {
        let fm = FileManager.default
        func move(to target: String) -> Placement {
            (try? fm.moveItem(atPath: src, toPath: target)) != nil ? .placed(target) : .failed
        }
        guard entryExists(dst) else { return move(to: dst) }
        if isRealDirectory(src), isRealDirectory(dst) {
            var anyFailed = false
            for child in rawContents(src) {
                if case .failed = place((src as NSString).appendingPathComponent(child), at: (dst as NSString).appendingPathComponent(child), mode: mode) {
                    anyFailed = true
                }
            }
            return anyFailed ? .failed : .placed(dst)
        }
        switch mode {
        case .skip:
            return .skipped
        case .rename:
            return move(to: renamedPath(dst))
        case .overwrite:
            // Dosya veya sembolik bağ: önce yenisi yerine konur, eski ancak bu başarılıysa gider (yarıda kalırsa eski korunur)
            if !isRealDirectory(dst), !isRealDirectory(src) {
                return (try? fm.replaceItemAt(URL(fileURLWithPath: dst), withItemAt: URL(fileURLWithPath: src))) != nil ? .placed(dst) : .failed
            }
            guard (try? fm.removeItem(atPath: dst)) != nil else { return .failed }
            return move(to: dst)
        }
    }

    /// 7zz'nin yeniden adlandırma kipindeki ad: "ad_1.uzantı", "ad_2.uzantı"… (boş olan ilk ad)
    static func renamedPath(_ path: String) -> String {
        let ns = path as NSString
        let dir = ns.deletingLastPathComponent, ext = ns.pathExtension
        let base = (ns.deletingPathExtension as NSString).lastPathComponent
        var i = 1
        while true {
            let candidate = (dir as NSString).appendingPathComponent(ext.isEmpty ? "\(base)_\(i)" : "\(base)_\(i).\(ext)")
            if !entryExists(candidate) { return candidate }
            i += 1
        }
    }

    private static func isRealDirectory(_ path: String) -> Bool { isDirectoryPath(path) && !isSymlink(path) }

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
        func nextUniqueArchivePath(for opts: CompressOptions) -> String {
            var candidate = opts
            var i = 2
            let ns = opts.archivePath as NSString
            let dir = ns.deletingLastPathComponent
            let ext = opts.format.ext
            let basePath = opts.format.replacingExtension(in: opts.archivePath)
            let stem = (String(basePath.dropLast(ext.count + 1)) as NSString).lastPathComponent
            while entryExists(candidate.archivePath) || (candidate.firstVolumePath.map(entryExists) ?? false) {
                candidate.archivePath = (dir as NSString).appendingPathComponent("\(stem) \(i).\(ext)")
                i += 1
            }
            return candidate.archivePath
        }
        let existingTarget = entryExists(o.archivePath) ? o.archivePath : (o.firstVolumePath.flatMap { entryExists($0) ? $0 : nil })
        if let existingPath = existingTarget {
            let alert = NSAlert()
            alert.messageText = LF("\"%@\" zaten var", name(existingPath))
            let canAppend = o.format.supportsAppend && o.volumeSize == nil && existingPath == o.archivePath
            if canAppend {
                // Mevcut arşiv şifreli mi? (şifresiz listeleme denemesi)
                var existingInfo: ArchiveInfo? = nil
                var existingEncrypted = false
                switch RarRunner.list(o.archivePath, password: nil) {
                case .ok(let ex): existingInfo = ex; existingEncrypted = ex.hasEncryptedFiles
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
                        o.archivePath = nextUniqueArchivePath(for: o)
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
                    case .alertFirstButtonReturn:
                        o.archivePath = nextUniqueArchivePath(for: o)
                    case .alertSecondButtonReturn:
                        if let existing = existingInfo, existing.legacyNames {
                            add(info: existing, items: items, password: o.password, host: host) { ok, _ in completion(ok, o.archivePath) }
                            return
                        }
                    default:
                        completion(false, o.archivePath); return
                    }
                }
            } else {
                alert.informativeText = L("Bu biçimde mevcut arşive ekleme yapılamaz. Yeni bir arşiv oluşturulsun mu?")
                alert.addButton(withTitle: L("Yeni Arşiv Oluştur"))
                alert.addButton(withTitle: L("İptal"))
                Dialogs.activate()
                if alert.runModal() == .alertFirstButtonReturn { o.archivePath = nextUniqueArchivePath(for: o) } else { completion(false, o.archivePath); return }
            }
        }
        // Arşiv kaynak klasörlerden birinin içindeyse hiçbir biçimde -sdel / -df verilmesin (arşiv de silinirdi)
        var skippedDeleteInsideSource = false
        if o.deleteAfter, o.archiveIsInsideSource(items: items) {
            o.deleteAfter = false
            skippedDeleteInsideSource = true
        }
        let cwd = (o.archivePath as NSString).deletingLastPathComponent
        let steps = o.buildSteps(items: items)
        runSteps(steps, index: 0, archive: o.archivePath, cwd: cwd, host: host) { ok, path, warnings in
            guard ok else { completion(false, path); return }
            // tar.gz/xz/bz2'de "kaynakları sil": iş tamamen bitince, güvenliyse Çöp'e taşı
            let remove = o.sourcesToRemoveAfterSuccess(items: items, hadWarnings: !warnings.isEmpty)
            var keptNote: String? = nil
            if skippedDeleteInsideSource {
                keptNote = L("Arşiv kaynak klasörün içinde olduğu için kaynak dosyalar silinmedi.")
            } else if o.removesSourcesAfterSuccess, remove.isEmpty {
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
        if case .replaceFirst = plan {
            // Aynı adlı eski (Windows) girdi: önce yenisi eklenir, sonra eskisi silinir (addSequence)
            let seq = addSequence(info: info, items: items, password: pw)
            runJob(title: LF("Ekleniyor: %@", name(info.path)), stages: seq[0], host: host, totalFiles: nil) { r in
                if r.cancelled { completion(false, pw); return }
                if r.wrongPassword {
                    guard let p = Dialogs.askPassword(archiveName: name(info.path), wrong: true) else { completion(false, pw); return }
                    add(info: info, items: items, password: p, host: host, completion: completion)
                    return
                }
                guard r.ok else { Dialogs.error(L("Ekleme başarısız"), r.errorSummary, details: r.output); completion(false, pw); return }
                runJob(title: LF("Ekleniyor: %@", name(info.path)), stages: seq[1], host: host, totalFiles: nil) { r2 in
                    // Yeni dosya eklendi; eskisi silinemediyse arşivde iki kopya kalır, bildirilir ama ekleme başarılı sayılır
                    if !r2.ok, !r2.cancelled { Dialogs.error(L("Ekleme başarısız"), r2.errorSummary, details: r2.output) }
                    completion(true, pw)
                }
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
            let sel = ToolArgs.nameListArgs(names)
            return [(.sevenZip, ["d", "-y", "-bsp1", "-bb1", ToolArgs.literalNames] + ToolArgs.updatePassword7z(pw) + sel.switches
                                + ["--", info.path] + sel.positional)]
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

    static func entryExists(_ path: String) -> Bool {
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
