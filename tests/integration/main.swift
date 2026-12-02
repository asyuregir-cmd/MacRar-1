import Foundation

// MARK: - Sınama yardımcıları

var checks = 0
var failures = 0

func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL \(label)\n     got:      \(actual)\n     expected: \(expected)")
    }
}

let workRoot = ProcessInfo.processInfo.environment["MACRAR_ITEST_DIR"]!
var tmpCounter = 0
/// sınama çalışma klasörü (MACRAR_ITEST_DIR) altında yeni, boş bir klasör
func tmpDir() -> String {
    tmpCounter += 1
    let p = (workRoot as NSString).appendingPathComponent("t\(tmpCounter)")
    try! FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
    return p
}

func write(_ path: String, _ text: String) {
    try! FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! text.write(toFile: path, atomically: true, encoding: .utf8)
}

/// Sınama verisi hazırlamak için 7zz'yi doğrudan çalıştırır
@discardableResult
func make7z(_ args: [String], cwd: String) -> Int32 {
    RarRunner.run(.sevenZip, args, cwd: cwd).code
}

extension RarRunner.ListOutcome {
    var isWrongPassword: Bool { if case .wrongPassword = self { return true }; return false }
    var info: ArchiveInfo? { if case .ok(let i) = self { return i }; return nil }
}

func listInfo(_ path: String, pw: String? = nil) -> ArchiveInfo {
    guard let i = RarRunner.list(path, password: pw).info else { fatalError("listelenemedi: \(path)") }
    return i
}

func names(_ path: String, pw: String? = nil) -> [String] {
    listInfo(path, pw: pw).entries.map(\.name).sorted()
}

/// Klasör içeriği. FileManager.contentsOfDirectory "._" AppleDouble dosyalarını gizler; burada tam onları
/// aradığımızdan readdir kullanılır.
func dirContents(_ path: String) -> [String] {
    guard let dir = opendir(path) else { return [] }
    defer { closedir(dir) }
    var out: [String] = []
    while let ent = readdir(dir) {
        let name = withUnsafePointer(to: ent.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
        if name != "." && name != ".." { out.append(name) }
    }
    return out.sorted()
}

/// Uygulamanın ilerleme penceresinin kullandığı RarJob'ı çalıştırır ve bitmesini bekler
func runJobSync(_ stages: [Stage], cwd: String? = nil) -> RarResult {
    var result: RarResult?
    let job = RarJob()
    job.start(stages: stages, cwd: cwd) { result = $0 }
    while result == nil { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
    return result!
}

/// RarJob'ı zaman sınırıyla çalıştırır; cancelAfter verilirse o kadar sonra iptal eder. Süre dolarsa nil (asılı kaldı).
func runJobTimed(_ stages: [Stage], cancelAfter: TimeInterval? = nil, timeout: TimeInterval = 20) -> RarResult? {
    var result: RarResult?
    let job = RarJob()
    let start = Date()
    var cancelled = false
    job.start(stages: stages) { result = $0 }
    while result == nil, Date().timeIntervalSince(start) < timeout {
        if let c = cancelAfter, !cancelled, Date().timeIntervalSince(start) >= c { job.cancel(); cancelled = true }
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
    }
    if result == nil { job.cancel() }
    return result
}

/// Eşzamanlı RarRunner.runStages'i arka planda zaman sınırıyla çalıştırır; süre dolarsa nil
func runStagesTimed(_ stages: [Stage], timeout: TimeInterval = 20) -> RarResult? {
    var result: RarResult?
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { result = RarRunner.runStages(stages); done.signal() }
    return done.wait(timeout: .now() + timeout) == .success ? result : nil
}

func randomFile(_ path: String, mb: Int) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/dd")
    p.arguments = ["if=/dev/urandom", "of=" + path, "bs=1m", "count=\(mb)"]
    p.standardError = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit()
}

func shell(_ cmd: String) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", cmd]
    try! p.run(); p.waitUntilExit()
}

// MARK: - Görev 1: şifresiz arşive ekleme / silme

for ext in ["zip", "7z"] {
    let d = tmpDir()
    write(d + "/b.txt", "b"); write(d + "/c.txt", "c")
    let arc = d + "/plain.\(ext)"
    make7z(["a", "-y", arc, "b.txt"], cwd: d)
    let add = runJobSync(Ops.addStages(info: listInfo(arc), items: [d + "/c.txt"], password: nil))
    expect(add.ok, true, "addPlain\(ext)")
    expect(names(arc), ["b.txt", "c.txt"], "addPlain\(ext): entries")
    let del = runJobSync(Ops.deleteStages(info: listInfo(arc), names: ["b.txt"], password: nil))
    expect(del.ok, true, "deletePlain\(ext)")
    expect(names(arc), ["c.txt"], "deletePlain\(ext): entries")
}

do {
    let d = tmpDir()
    write(d + "/b.txt", "b"); write(d + "/c.txt", "c")
    let arc = d + "/ench.7z"
    make7z(["a", "-y", "-psecret", "-mhe=on", arc, "b.txt"], cwd: d)
    var info = listInfo(arc, pw: "secret")
    info.headersEncrypted = true
    expect(runJobSync(Ops.addStages(info: info, items: [d + "/c.txt"], password: "secret")).ok, true, "addEncryptedHeaders")
    expect(RarRunner.list(arc, password: nil).isWrongPassword, true, "addEncryptedHeaders: headers still encrypted")
    expect(names(arc, pw: "secret"), ["b.txt", "c.txt"], "addEncryptedHeaders: entries")
}

// MARK: - Görev 2: boru hattında önceki aşamanın hatası

expect(RarRunner.pipelineStatus([(2, false), (0, false)]), 2, "pipe: first stage error wins")
expect(RarRunner.pipelineStatus([(0, false), (0, false)]), 0, "pipe: all ok")
expect(RarRunner.pipelineStatus([(13, true), (2, false)]), 2, "signaledEarlierStageIgnored")
expect(RarRunner.pipelineStatus([(15, true), (0, false)]), 0, "pipe: cancelled earlier stage ignored")
expect(RarRunner.pipelineStatus([(0, false), (1, false)]), 1, "pipe: last warning kept")
expect(RarRunner.pipelineStatus([(0, false)]), 0, "pipe: single stage")

do {
    let d = tmpDir()
    var bytes = [UInt8](repeating: 0, count: 300_000)
    for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
    try! FileManager.default.createDirectory(atPath: d + "/src", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: d + "/src/a.bin", contents: Data(bytes))
    write(d + "/src/b.txt", "merhaba")
    let good = d + "/good.tar.gz"
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); p.arguments = ["-czf", good, "-C", d, "src"]
    try! p.run(); p.waitUntilExit()
    var data = try! Data(contentsOf: URL(fileURLWithPath: good))
    data[150_000] ^= 0xFF
    let bad = d + "/bad.tar.gz"
    try! data.write(to: URL(fileURLWithPath: bad))

    expect(runJobSync(Ops.testStages(info: listInfo(good), password: nil)).ok, true, "goodTarGz: test passes")
    expect(runJobSync(Ops.testStages(info: listInfo(bad), password: nil)).ok, false, "badTarGz: test fails")
    expect(RarRunner.runStages(Ops.testStages(info: listInfo(bad), password: nil)).ok, false, "badTarGz: sync runner")
    let dest = tmpDir()
    expect(runJobSync(Ops.extractStages(info: listInfo(bad), names: nil, dest: dest, password: nil, mode: .rename)).ok, false, "badTarGz: extract fails")
}

// MARK: - Görev 3: ? ve * içeren adlar joker sayılmasın

func wildZip() -> (dir: String, arc: String) {
    let d = tmpDir()
    write(d + "/a1.txt", "1"); write(d + "/a?.txt", "2"); write(d + "/a2.txt", "3")
    write(d + "/d?r/x.txt", "4"); write(d + "/d?r/._z.txt", "meta"); write(d + "/d1r/x.txt", "5")
    let arc = d + "/wild.zip"
    make7z(["a", "-y", "-spd", arc, "a1.txt", "a?.txt", "a2.txt", "d?r", "d1r"], cwd: d)
    return (d, arc)
}

expect(ToolArgs.hasWildcards(["a.txt", "dir/b"]), false, "hasWildcards: plain")
expect(ToolArgs.hasWildcards(["a?.txt"]), true, "hasWildcards: ?")
expect(ToolArgs.hasWildcards(["*.txt"]), true, "hasWildcards: *")

do {
    let (_, arc) = wildZip()
    expect(listInfo(arc).metadataNames, ["d?r/._z.txt"], "metadataNames collected")
    expect(runJobSync(Ops.deleteStages(info: listInfo(arc), names: ["a?.txt"], password: nil)).ok, true, "literalDelete ok")
    expect(names(arc).filter { !$0.hasPrefix("d") }, ["a1.txt", "a2.txt"], "literalDelete: only a?.txt removed")
}
do {
    let (_, arc) = wildZip()
    let dest = tmpDir()
    expect(runJobSync(Ops.extractStages(info: listInfo(arc), names: ["a?.txt"], dest: dest, password: nil, mode: .rename)).ok, true, "literalExtract ok")
    expect(dirContents(dest), ["a?.txt"], "literalExtract: only a?.txt")
    let dest2 = tmpDir()
    expect(runJobSync(Ops.extractStages(info: listInfo(arc), names: ["d?r"], dest: dest2, password: nil, mode: .rename)).ok, true, "literalExtractDir ok")
    expect(dirContents(dest2), ["d?r"], "literalExtractDir: only d?r")
    expect(dirContents(dest2 + "/d?r"), ["x.txt"], "literalExtractStillSkipsMetadata")
}
do {
    let (d, _) = wildZip()
    let arc = d + "/added.zip"
    make7z(["a", "-y", arc, "a1.txt"], cwd: d)
    expect(runJobSync(Ops.addStages(info: listInfo(arc), items: [d + "/a?.txt"], password: nil)).ok, true, "literalAdd ok")
    expect(names(arc), ["a1.txt", "a?.txt"], "literalAdd: only a?.txt added")
}
do {
    let d = tmpDir()
    write(d + "/a1.txt", "1"); write(d + "/a?.txt", "2")
    var o = CompressOptions(archivePath: d + "/new.zip"); o.format = .zip
    let r = runJobSync(o.buildSteps(items: [d + "/a?.txt"]).map { ($0.tool, $0.args) }, cwd: d)
    expect(r.ok, true, "literalCompress ok")
    expect(names(d + "/new.zip"), ["a?.txt"], "literalCompress: only a?.txt")
}
do {
    let d = tmpDir()
    write(d + "/x.txt", "1"); write(d + "/__MACOSX/._x.txt", "m"); write(d + "/._y.txt", "m")
    let arc = d + "/meta.zip"
    make7z(["a", "-y", arc, "x.txt", "__MACOSX", "._y.txt"], cwd: d)
    let dest = tmpDir()
    expect(runJobSync(Ops.extractStages(info: listInfo(arc), names: nil, dest: dest, password: nil, mode: .rename)).ok, true, "plainExtract ok")
    expect(dirContents(dest), ["x.txt"], "plainExtractSkipsMetadata")
}

// MARK: - Görev 4: şifre hatası dosya adlarında aranmasın

expect(RarResult.isWrongPassword(code: 0, output: "- Wrong password notlari.txt\nEverything is Ok"), false, "nameInExtractLog")
expect(RarResult.isWrongPassword(code: 0, output: "Path = Wrong password notlari.txt"), false, "nameInListing")
expect(RarResult.isWrongPassword(code: 0, output: "- ERROR: Wrong password : x.txt"), false, "errorLikeNameInLog")
expect(RarResult.isWrongPassword(code: 2, output: "  0%    ERROR: Wrong password : src/b.txt"), true, "7zz wrong file password")
expect(RarResult.isWrongPassword(code: 2, output: "ERROR: e.7z : Cannot open encrypted archive. Wrong password?"), true, "7zz encrypted headers")
expect(RarResult.isWrongPassword(code: 11, output: ""), true, "rar code 11")
expect(RarResult.isWrongPassword(code: 3, output: "Incorrect password for x.txt"), true, "rar incorrect password line")
expect(RarResult.isWrongPassword(code: 2, output: "ERROR: Data Error : x.bin"), false, "data error is not a password error")

do {
    let d = tmpDir()
    write(d + "/Wrong password notlari.txt", "x")
    let arc = d + "/wp.zip"
    make7z(["a", "-y", arc, "Wrong password notlari.txt"], cwd: d)
    let listed = RarRunner.list(arc, password: nil).info
    expect(listed != nil, true, "listingNotFlagged")
    var info = listed ?? ArchiveInfo(path: arc, kind: .other, details: "", entries: [])
    info.entries = [ArchiveEntry(name: "Wrong password notlari.txt", isDirectory: false)]
    let r = runJobSync(Ops.extractStages(info: info, names: nil, dest: tmpDir(), password: nil, mode: .rename))
    expect(r.wrongPassword, false, "extractLogNotFlagged")
    expect(r.ok, true, "extractLogNotFlagged: ok")
}
do {
    let d = tmpDir()
    write(d + "/b.txt", "b")
    let arc = d + "/enc.zip"
    make7z(["a", "-y", "-psecret", arc, "b.txt"], cwd: d)
    let bad = runJobSync(Ops.extractStages(info: listInfo(arc), names: nil, dest: tmpDir(), password: "yanlis", mode: .rename))
    expect(bad.wrongPassword, true, "realWrongPasswordStillDetected")
    let good = runJobSync(Ops.extractStages(info: listInfo(arc), names: nil, dest: tmpDir(), password: "secret", mode: .rename))
    expect(good.ok, true, "correctPasswordNotFlagged: ok")
    expect(good.wrongPassword, false, "correctPasswordNotFlagged")
    let ench = d + "/ench.7z"
    make7z(["a", "-y", "-psecret", "-mhe=on", ench, "b.txt"], cwd: d)
    expect(RarRunner.list(ench, password: nil).isWrongPassword, true, "encryptedHeadersListStillDetected")
    expect(RarRunner.list(ench, password: "yanlis").isWrongPassword, true, "encryptedHeadersWrongPwDetected")
}

// MARK: - Görev 5: tar.gz/xz/bz2 — kaynaklar iş bitmeden silinmesin, geçici tar hedefte

for fmt in [ArchiveFormat.tgz, .txz, .tbz2] {
    let d = tmpDir()
    let src = d + "/kaynak"
    write(src + "/a.txt", "a")
    var o = CompressOptions(archivePath: d + "/x." + fmt.ext); o.format = fmt; o.deleteAfter = true
    let steps = o.buildSteps(items: [src])
    expect(steps.flatMap(\.args).contains("-sdel"), false, "tgzNoSdel \(fmt.ext)")
    let tmpTar = steps[0].args.last { $0.hasSuffix(".tar") } ?? ""
    // Geçici tar kullanıcının klasöründe değil, aynı diskteki sistem geçici klasöründe; adı arşivin adı
    expect((tmpTar as NSString).deletingLastPathComponent.hasPrefix(d), false, "tgzTempTarNotInUserFolder \(fmt.ext)")
    expect((tmpTar as NSString).lastPathComponent, "x.tar", "tgzTempTarNamedAfterArchive \(fmt.ext)")
    expect(o.sourcesToRemoveAfterSuccess(items: [src], hadWarnings: false), [src], "tgzRemovalList \(fmt.ext)")
    // 1. adım çalışır, 2. adım çalışmaz (iptal/başarısızlık benzetimi)
    expect(runJobSync([(steps[0].tool, steps[0].args)], cwd: d).ok, true, "tgz step1 ok \(fmt.ext)")
    expect(FileManager.default.fileExists(atPath: src + "/a.txt"), true, "tgzKeepsSourcesUntilSuccess \(fmt.ext)")
    steps.forEach { $0.cleanup?() }
    expect(FileManager.default.fileExists(atPath: tmpTar), false, "tgz cleanup removes temp tar \(fmt.ext)")
    expect(FileManager.default.fileExists(atPath: (tmpTar as NSString).deletingLastPathComponent), false, "tgz cleanup removes temp dir \(fmt.ext)")
}
do {
    var o = CompressOptions(archivePath: tmpDir() + "/x.zip"); o.format = .zip; o.deleteAfter = true
    expect(o.sourcesToRemoveAfterSuccess(items: ["/a"], hadWarnings: false), [], "zipUsesSdelInstead")
    expect(o.buildSteps(items: ["/a"]).flatMap(\.args).contains("-sdel"), true, "zip keeps -sdel")
    o.format = .tgz; o.deleteAfter = false
    expect(o.sourcesToRemoveAfterSuccess(items: ["/a"], hadWarnings: false), [], "tgz without deleteAfter")
}

// MARK: - Görev 6: sıkıştırmada okunamayan dosya uyarısı

do {
    let d = tmpDir()
    write(d + "/u/ok.txt", "a"); write(d + "/u/gizli.txt", "b")
    chmod(d + "/u/gizli.txt", 0)
    var o = CompressOptions(archivePath: d + "/u.zip"); o.format = .zip
    let r = runJobSync(o.buildSteps(items: [d + "/u"]).map { ($0.tool, $0.args) }, cwd: d)
    chmod(d + "/u/gizli.txt", 0o644)
    expect(r.code, 1, "compressWarningCode")
    expect(r.ok, true, "compressWarningStillOk")
    expect(r.hasWarnings, true, "compressHasWarnings")
    expect(r.errorSummary.contains("Permission denied"), true, "compressWarningSummary")
    expect(RarResult(code: 0, output: "").hasWarnings, false, "noWarningsOnCleanRun")
}

// MARK: - Görev 7: RAR aracı yeniden kurulumu eskisini korusun (yalnız sınama çalışma klasörü altında)

do {
    let d = tmpDir()
    func fakeRar(_ dir: String, _ body: String) -> URL {
        write(dir + "/rar", "#!/bin/sh\n" + body + "\n")
        chmod(dir + "/rar", 0o755)
        return URL(fileURLWithPath: dir + "/rar")
    }
    let good = fakeRar(d + "/good", "echo 'RAR 7.00   Copyright (c) 1993-2026 Alexander Roshal'")
    let bad = fakeRar(d + "/bad", "exit 1")
    let inst = d + "/kurulum/rar"
    expect(RarTools.version(at: good), "RAR 7.00", "versionAt good")
    expect(RarTools.version(at: bad), nil, "versionAt bad")
    expect((try? RarTools.install(from: good, into: inst)) != nil, true, "installGood")
    expect(RarTools.version(at: URL(fileURLWithPath: inst + "/rar")), "RAR 7.00", "installGood: works")
    expect((try? RarTools.install(from: bad, into: inst)) == nil, true, "installBadThrows")
    expect(RarTools.version(at: URL(fileURLWithPath: inst + "/rar")), "RAR 7.00", "installBadKeepsOld")
    expect(FileManager.default.fileExists(atPath: inst + ".yeni"), false, "installBadCleansTemp")
    let good2 = fakeRar(d + "/good2", "echo 'RAR 7.10   Copyright (c) 1993-2026 Alexander Roshal'")
    expect((try? RarTools.install(from: good2, into: inst)) != nil, true, "installGoodOverExisting")
    expect(RarTools.version(at: URL(fileURLWithPath: inst + "/rar")), "RAR 7.10", "installGoodOverExisting: replaced")
    expect(FileManager.default.fileExists(atPath: inst + ".yeni"), false, "installGoodOverExisting: no temp left")
    let fresh = d + "/bos/rar"
    expect((try? RarTools.install(from: bad, into: fresh)) == nil, true, "installBadIntoEmpty throws")
    expect(FileManager.default.fileExists(atPath: fresh), false, "installBadIntoEmpty leaves nothing")
}

// MARK: - Son inceleme düzeltmeleri

// C1: tar.gz çıkartmasında İptal asılı kalmasın; iç aşama erken çıkınca iş bitsin
do {
    let d = tmpDir()
    try! FileManager.default.createDirectory(atPath: d + "/big", withIntermediateDirectories: true)
    randomFile(d + "/seed.bin", mb: 40)
    shell("cd '\(d)/big' && /usr/bin/split -a 5 -b 2k ../seed.bin p_ && cd .. && /usr/bin/tar -czf big.tar.gz big")
    let info = listInfo(d + "/big.tar.gz")
    let r = runJobTimed(Ops.extractStages(info: info, names: nil, dest: tmpDir(), password: nil, mode: .rename), cancelAfter: 0.3, timeout: 3.5)  // reap()'in 5 sn'lik SIGKILL yedeğinden kısa
    expect(r != nil, true, "cancelTgzExtractCompletes")
    expect(r?.cancelled, true, "cancelTgzExtractCompletes: cancelled")

    randomFile(d + "/raw.bin", mb: 3)
    shell("cd '\(d)' && /usr/bin/gzip -c raw.bin > nottar.tar.gz")
    var fake = ArchiveInfo(path: d + "/nottar.tar.gz", kind: .other, details: "", entries: [])
    fake.entries = [ArchiveEntry(name: "x", isDirectory: false)]
    let t = runJobTimed(Ops.testStages(info: fake, password: nil), timeout: 4)
    expect(t != nil, true, "innerStageEarlyExitCompletes")
    let l = runStagesTimed(RarRunner.listStages(d + "/nottar.tar.gz", password: nil), timeout: 4)
    expect(l != nil, true, "syncListNonTarCompletes")
}

// Kendi bulgum: dış katman bozukken hata ayrıntısı "Everything is Ok" demesin
do {
    let d = tmpDir()
    randomFile(d + "/a.bin", mb: 1)
    shell("cd '\(d)' && /usr/bin/tar -czf good.tar.gz a.bin")
    var data = try! Data(contentsOf: URL(fileURLWithPath: d + "/good.tar.gz"))
    data[data.count / 2] ^= 0xFF
    try! data.write(to: URL(fileURLWithPath: d + "/bad.tar.gz"))
    let r = runJobTimed(Ops.testStages(info: listInfo(d + "/bad.tar.gz"), password: nil))
    expect(r?.ok, false, "badOuterLayer: fails")
    expect(r?.errorSummary.contains("CRC Failed") ?? false, true, "badOuterLayerSummaryNamesError")
    expect(r?.errorSummary.contains("Everything is Ok") ?? true, false, "badOuterLayerSummaryNotOk")
    let s = runStagesTimed(Ops.testStages(info: listInfo(d + "/bad.tar.gz"), password: nil))
    expect(s?.errorSummary.contains("CRC Failed") ?? false, true, "badOuterLayerSummary sync")
}

// I1/I2: 7z (başlıklar açık ve şifreli) ve ZipCrypto'da yanlış şifre tanınsın
do {
    let d = tmpDir()
    randomFile(d + "/f1.bin", mb: 1); write(d + "/f2.txt", "iki")
    for (name, extra) in [("p.7z", ["-ms=off"]), ("ps.7z", ["-ms=on"]), ("ph.7z", ["-mhe=on"]), ("zc.zip", ["-mem=ZipCrypto"]), ("aes.zip", ["-mem=AES256"])] {
        make7z(["a", "-y", "-psecret"] + extra + [d + "/" + name, "f1.bin", "f2.txt"], cwd: d)
        let info = listInfo(d + "/" + name, pw: "secret")
        let x = runJobTimed(Ops.extractStages(info: info, names: nil, dest: tmpDir(), password: "yanlis", mode: .rename))
        expect(x?.wrongPassword, true, "wrongPw extract \(name)")
        let t = runJobTimed(Ops.testStages(info: info, password: "yanlis"))
        expect(t?.wrongPassword, true, "wrongPw test \(name)")
        let ok = runJobTimed(Ops.testStages(info: info, password: "secret"))
        expect(ok?.ok, true, "rightPw test \(name)")
        expect(ok?.wrongPassword, false, "rightPw not flagged \(name)")
    }
}
expect(RarResult.isWrongPassword(code: 2, output: "ERROR: Data Error in encrypted file. Wrong password? : src/f1.bin"), true, "7z data error encrypted")
expect(RarResult.isWrongPassword(code: 2, output: "ERROR: CRC Failed in encrypted file. Wrong password? : a.txt"), true, "zipcrypto crc encrypted")
expect(RarResult.isWrongPassword(code: 2, output: "ERROR: /x/ph.7z\nCannot open encrypted archive. Wrong password?"), true, "7z mhe two-line form")
expect(RarResult.isWrongPassword(code: 0, output: "- Cannot open encrypted archive. Wrong password?.txt"), false, "two-line form not matched in a file name")

// I3/I4: tar.gz + "kaynakları sil" — atlanan dosya varsa ya da arşiv kaynağın içindeyse kaynaklar silinmesin
do {
    var o = CompressOptions(archivePath: "/k/x.tar.gz"); o.format = .tgz; o.deleteAfter = true
    expect(o.sourcesToRemoveAfterSuccess(items: ["/k/a", "/k/b"], hadWarnings: false), ["/k/a", "/k/b"], "trash: normal")
    expect(o.sourcesToRemoveAfterSuccess(items: ["/k/a"], hadWarnings: true), [], "trashSkippedWhenWarnings")
    o.archivePath = "/k/a/x.tar.gz"
    expect(o.sourcesToRemoveAfterSuccess(items: ["/k/a", "/k/b"], hadWarnings: false), [], "trashSkippedWhenArchiveInsideSource")
    o.archivePath = "/k/ab.tar.gz"
    expect(o.sourcesToRemoveAfterSuccess(items: ["/k/a"], hadWarnings: false), ["/k/a"], "trash: sibling prefix is not inside")
}

// MARK: - Ertelenen küçükler

// gzip başlığına geçici tar'ın adı değil arşivin adı yazılsın
do {
    let d = tmpDir()
    write(d + "/kaynak/a.txt", "a")
    var o = CompressOptions(archivePath: d + "/yedek.tar.gz"); o.format = .tgz
    for st in o.buildSteps(items: [d + "/kaynak"]) {
        _ = runJobSync([(st.tool, st.args)], cwd: d)
        st.cleanup?()
    }
    let l = RarRunner.run(.sevenZip, ["l", "-slt", "--", d + "/yedek.tar.gz"])
    expect(l.output.contains("Path = yedek.tar"), true, "gzipHeaderHasArchiveName")
    expect(l.output.contains(".MacRAR-"), false, "gzipHeaderNoTempName")
}

// Jokerli seçimde üstveri dışlaması komut satırına değil liste dosyasına yazılsın (ARG_MAX)
do {
    var info = ArchiveInfo(path: "/x.zip", kind: .other, details: "", entries: [])
    info.metadataNames = (1...3000).map { "d?r/._f\($0).txt" } + ["other/._a"]
    let args = Ops.extractStages(info: info, names: ["d?r"], dest: "/tmp/x", password: nil, mode: .rename)[0].args
    expect(args.contains { $0.hasPrefix("-x!") }, false, "literalExcludeNoInlineArgs")
    let listArg = args.first { $0.hasPrefix("-x@") } ?? ""
    expect(listArg.isEmpty, false, "literalExcludeUsesListFile")
    let listed = (try? String(contentsOfFile: String(listArg.dropFirst(3)), encoding: .utf8)) ?? ""
    expect(listed.components(separatedBy: "\n").filter { !$0.isEmpty }.count, 3000, "literalExcludeListHasOnlySelected")
    let none = Ops.extractStages(info: info, names: ["plain"], dest: "/tmp/x", password: nil, mode: .rename)[0].args
    expect(none.contains { $0.hasPrefix("-x@") }, false, "noListFileWithoutWildcards")
}

// Şifreli başlıklı 7z: bilinen şifreyle yeniden listelemede "şifreli başlık" bilgisi kaybolmasın
do {
    let d = tmpDir()
    write(d + "/b.txt", "b")
    make7z(["a", "-y", "-psecret", "-mhe=on", d + "/h.7z", "b.txt"], cwd: d)
    make7z(["a", "-y", "-psecret", d + "/p.7z", "b.txt"], cwd: d)
    var pw: String? = "secret"
    expect(Ops.listInteractive(archive: d + "/h.7z", password: &pw)?.headersEncrypted, true, "relistKeepsHeadersEncrypted")
    var pw2: String? = "secret"
    expect(Ops.listInteractive(archive: d + "/p.7z", password: &pw2)?.headersEncrypted, false, "relistPlainHeadersNotEncrypted")
}

// Liste dosyası Türkçe adlarla da çalışsın (-scsUTF-8)
do {
    let d = tmpDir()
    write(d + "/ç?ğ/x.txt", "1"); write(d + "/ç?ğ/._öşü.txt", "meta")
    let arc = d + "/tr.zip"
    make7z(["a", "-y", "-spd", arc, "ç?ğ"], cwd: d)
    let dest = tmpDir()
    // Uygulamadaki gibi ad listelemeden (ağaçtan) alınır: make7z Process ile çalıştığından arşivdeki ad NFD
    let trInfo = listInfo(arc)
    let trDir = Node.buildTree(trInfo.entries).children.first!.path
    expect(runJobSync(Ops.extractStages(info: trInfo, names: [trDir], dest: dest, password: nil, mode: .rename)).ok, true, "literalExcludeTurkish ok")
    expect(dirContents(dest + "/ç?ğ"), ["x.txt"], "literalExcludeTurkishSkipsMetadata")
}

// MARK: - Türkçe ZIP adları (Windows CP857)

let repoRoot = ProcessInfo.processInfo.environment["MACRAR_REPO"]!
/// tests/fixtures/make_legacy_zips.py ile Windows gibi CP857 adlı ZIP'ler üretir
func makeLegacyZips(_ dir: String) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = ["-I", repoRoot + "/tests/fixtures/make_legacy_zips.py", dir, RarRunner.url(.sevenZip).path]
    try! p.run(); p.waitUntilExit()
    precondition(p.terminationStatus == 0, "make_legacy_zips.py başarısız")
}
func nfd(_ s: String) -> String { s.decomposedStringWithCanonicalMapping }
let fx = tmpDir(); makeLegacyZips(fx)

// Task 1: merkez dizin okuyucu ve ad çözme
do {
    let cd = LegacyZipNames.readCentralDirectory(fx + "/win.zip")
    expect(cd?.map(LegacyZipNames.decode), ["Öğrenci Listesi Şubat.xlsx", "Resmi Yazılar/İzin Dilekçesi.docx", "ascii.txt", "Şube"], "decodeCP857")
    expect(cd?.map(LegacyZipNames.isLegacy), [true, true, false, true], "isLegacy")
    expect(LegacyZipNames.readCentralDirectory(fx + "/utf.zip")?.contains(where: LegacyZipNames.isLegacy), false, "utf8NotLegacy")
    expect(LegacyZipNames.readCentralDirectory(fx + "/utf.zip")?.map(LegacyZipNames.decode).first, "Öğrenci Listesi Şubat.xlsx", "utf8Decoded")
    expect(cd.map { $0.map { LegacyZipNames.sevenZipForm($0.nameBytes) } }?.first, "\u{EF99}\u{EFA7}renci Listesi \u{EF9E}ubat.xlsx", "sevenZipFormMatches7zz")
    expect(LegacyZipNames.readCentralDirectory(fx + "/ascii.txt") == nil, true, "notZipNil")
    expect(LegacyZipNames.readCentralDirectory(fx + "/yok.zip") == nil, true, "missingNil")
    expect(LegacyZipNames.readCentralDirectory(fx + "/enc.zip")?.map(LegacyZipNames.decode), ["Açık.txt", "Gizli Not.txt"], "patchedEncDecoded")
}

// Task 2: listelemede doğru adlar
do {
    let w = listInfo(fx + "/win.zip")
    expect(w.legacyNames, true, "listLegacy")
    expect(w.entries.map(\.name).sorted(), ["Resmi Yazılar/İzin Dilekçesi.docx", "ascii.txt", "Öğrenci Listesi Şubat.xlsx", "Şube"].sorted(), "listDecodedNames")
    expect(w.entries.first { $0.name == "Öğrenci Listesi Şubat.xlsx" }?.sevenZipName, "\u{EF99}\u{EFA7}renci Listesi \u{EF9E}ubat.xlsx", "listKeeps7zName")
    expect(w.entries.first { $0.name == "ascii.txt" }?.sevenZipName, nil, "asciiNo7zName")
    expect(w.hasUnsafePaths, false, "legacyNoUnsafe")
    let u = listInfo(fx + "/utf.zip")
    expect(u.legacyNames, false, "utfUnchanged")
    expect(u.entries.map(\.name).contains("Öğrenci Listesi Şubat.xlsx"), true, "utfNamesAsBefore")
    expect(listInfo(fx + "/dup.zip").legacyNames, false, "duplicateDecodedFallsBack")
    expect(listInfo(fx + "/meta.zip").entries.map(\.name), ["Öğrenci.txt"], "legacyMetaHidden")
    expect(Node.buildTree(w.entries).children.map(\.name).contains("Şube"), true, "treeShowsDecoded")
    expect(Node.buildTree(w.entries).children.map(\.name).contains("Resmi Yazılar"), true, "treeImplicitDirDecoded")
    expect(listInfo(fx + "/collide.zip").entries.map(\.name).sorted(), ["Öğrenci.txt", "Ğrenci.txt"].sorted(), "collideDecoded")
    expect(listInfo(fx + "/enc.zip").entries.map(\.name), ["Açık.txt", "Gizli Not.txt"], "encDecoded")
    expect(listInfo(fx + "/enc.zip").entries.map(\.encrypted), [false, true], "encFlagsKept")
    expect(listInfo(fx + "/d64.zip").entries.map(\.compression), ["Deflate64", "Deflate"], "d64MethodsKept")
    let tree = Node.buildTree(w.entries)
    let resmi = tree.children.first { $0.name == "Resmi Yazılar" }
    expect(resmi?.path, "Resmi Yaz\u{EF8D}lar", "treePathIs7zName")
    expect(resmi?.key, "Resmi Yazılar", "treeKeyIsDecoded")
    expect(resmi?.children.first?.path, "Resmi Yaz\u{EF8D}lar/\u{EF98}zin Dilek\u{EF87}esi.docx", "treeChildPathIs7zName")
    for z in ["win", "collide", "glob", "meta", "enc", "enc2", "d64", "d64dup"] {
        let info = listInfo(fx + "/\(z).zip")
        expect(info.entries.allSatisfy { LegacyZipNames.restore($0.sevenZipName ?? $0.name) == $0.name }, true, "restoreRoundTrip \(z)")
    }
    expect(LegacyZipNames.restore("Yeni Şube/\u{EF99}dev.txt"), "Yeni Şube/Ödev.txt", "restoreMixed")
    expect(LegacyZipNames.restore("plain.txt"), "plain.txt", "restorePlain")
}

// Task 3: geçici klasörden hedefe — ad çevirme, kipler, karantina
/// Uygulamanın yolu: 7zz geçici klasöre çıkartır, finishLegacyExtract adları çevirip hedefe taşır
@discardableResult
func legacyExtract(_ info: ArchiveInfo, names: [String]? = nil, dest: String, password: String? = nil,
                   mode: Ops.OverwriteArg = .rename, quarantine: Data? = nil) -> (ok: Bool, moved: [String], staging: String) {
    let staging = CompressOptions.temporaryDirectory(near: (dest as NSString).appendingPathComponent("x"))
    let started = Date()
    let r = runJobSync(Ops.extractStages(info: info, names: names, dest: staging, password: password, mode: .overwrite))
    let moved = Ops.finishLegacyExtract(staging: staging, dest: dest, mode: mode, quarantine: quarantine, started: started).moved
    return (r.ok, moved, staging)
}
func nfcContents(_ path: String) -> [String] { dirContents(path).map { $0.precomposedStringWithCanonicalMapping }.sorted() }

do {
    let win = listInfo(fx + "/win.zip")
    let d1 = tmpDir()
    let all = legacyExtract(win, dest: d1)
    expect(all.ok, true, "legacyExtractAll ok")
    expect(nfcContents(d1), ["Resmi Yazılar", "Şube", "ascii.txt", "Öğrenci Listesi Şubat.xlsx"].sorted(), "legacyExtractAll")
    expect(nfcContents(d1 + "/Resmi Yazılar"), ["İzin Dilekçesi.docx"], "legacyExtractAll: nested")
    expect(FileManager.default.fileExists(atPath: all.staging), false, "stagingRemoved")
    expect(Set(all.moved.map { $0.precomposedStringWithCanonicalMapping }), Set(["Resmi Yazılar", "Şube", "ascii.txt", "Öğrenci Listesi Şubat.xlsx"]), "movedTops")

    let resmi = Node.buildTree(win.entries).children.first { $0.name == "Resmi Yazılar" }!
    let d2 = tmpDir()
    legacyExtract(win, names: [resmi.path], dest: d2)
    expect(nfcContents(d2), ["Resmi Yazılar"], "selectLegacyFolder")
    expect(nfcContents(d2 + "/Resmi Yazılar"), ["İzin Dilekçesi.docx"], "selectLegacyFolder: child")

    // karışık: eski kodlu + sonradan eklenmiş UTF-8 girdi
    let m = tmpDir()
    try! FileManager.default.copyItem(atPath: fx + "/win.zip", toPath: m + "/mixed.zip")
    write(m + "/Yeni Şube.txt", "yeni")
    make7z(["a", "-y", "-spd", m + "/mixed.zip", "Yeni Şube.txt"], cwd: m)
    let mixed = listInfo(m + "/mixed.zip")
    expect(mixed.legacyNames, true, "mixedStillLegacy")
    let d3 = tmpDir()
    legacyExtract(mixed, dest: d3)
    expect(nfcContents(d3), ["Resmi Yazılar", "Yeni Şube.txt", "Şube", "ascii.txt", "Öğrenci Listesi Şubat.xlsx"].sorted(), "mixedArchiveExtract")

    let d4 = tmpDir()
    legacyExtract(listInfo(fx + "/d64.zip"), dest: d4)
    expect(nfcContents(d4), ["Büyük Dosya.txt", "Küçük.txt"].sorted(), "d64Extract")
    let big = (try? FileManager.default.attributesOfItem(atPath: d4 + "/Büyük Dosya.txt"))?[.size] as? Int
    expect(big, (try? FileManager.default.attributesOfItem(atPath: fx + "/Buyuk.icerik"))?[.size] as? Int, "d64Extract: content size")

    let d5 = tmpDir()
    let enc = legacyExtract(listInfo(fx + "/enc.zip"), dest: d5, password: "secret")
    expect(enc.ok, true, "encExtract ok")
    expect(nfcContents(d5), ["Açık.txt", "Gizli Not.txt"].sorted(), "encExtract")

    // Kipler dosya dosya uygulanır (7zz -aou/-aos gibi): var olan klasöre girilir, yalnız çakışan dosya
    // yeniden adlandırılır ("ad_1.uzantı") ya da atlanır
    let d6 = tmpDir()
    try! FileManager.default.createDirectory(atPath: d6 + "/Şube", withIntermediateDirectories: true)
    write(d6 + "/Şube/eski.txt", "eski")
    write(d6 + "/Resmi Yazılar/İzin Dilekçesi.docx", "eski")
    write(d6 + "/ascii.txt", "eski")
    let ren = legacyExtract(win, dest: d6, mode: .rename)
    expect(nfcContents(d6), ["Resmi Yazılar", "Şube", "ascii.txt", "ascii_1.txt", "Öğrenci Listesi Şubat.xlsx"].sorted(), "modeRenamePerFile")
    expect(nfcContents(d6 + "/Şube"), ["eski.txt"], "modeRename: old untouched")
    expect(nfcContents(d6 + "/Resmi Yazılar"), ["İzin Dilekçesi.docx", "İzin Dilekçesi_1.docx"].sorted(), "modeRenameInsideFolder")
    expect((try? String(contentsOfFile: d6 + "/Resmi Yazılar/İzin Dilekçesi.docx", encoding: .utf8)), "eski", "modeRename: old file kept")
    expect(ren.moved.map { $0.precomposedStringWithCanonicalMapping }.contains("ascii_1.txt"), true, "modeRename: moved name")

    let d7 = tmpDir()
    write(d7 + "/ascii.txt", "eski")
    write(d7 + "/Resmi Yazılar/eski.txt", "eski")
    legacyExtract(win, dest: d7, mode: .skip)
    expect((try? String(contentsOfFile: d7 + "/ascii.txt", encoding: .utf8)), "eski", "modeSkip")
    expect(nfcContents(d7 + "/Resmi Yazılar"), ["eski.txt", "İzin Dilekçesi.docx"].sorted(), "modeSkipEntersFolder")

    let d8 = tmpDir()
    write(d8 + "/Resmi Yazılar/eski.txt", "eski")
    legacyExtract(win, dest: d8, mode: .overwrite)
    expect(nfcContents(d8 + "/Resmi Yazılar"), ["eski.txt", "İzin Dilekçesi.docx"].sorted(), "modeOverwriteMerges")

    let d9 = tmpDir()
    let q = "0083;00000000;Mail;".data(using: .utf8)!
    legacyExtract(win, dest: d9, quarantine: q)
    expect(Quarantine.value(of: d9 + "/Öğrenci Listesi Şubat.xlsx") != nil, true, "legacyQuarantineApplied")
    expect(Quarantine.value(of: d9 + "/Resmi Yazılar/İzin Dilekçesi.docx") != nil, true, "legacyQuarantineApplied: nested")
}

// Task 4: arayüz yolları — çakışma sorusu ve yerel yollar doğru adlarla
do {
    let win = listInfo(fx + "/win.zip")
    let tree = Node.buildTree(win.entries)
    let nodes = tree.children
    expect(Set(Ops.topLevelNames(info: win, names: nodes.map(\.path))), Set(["Resmi Yazılar", "Şube", "ascii.txt", "Öğrenci Listesi Şubat.xlsx"]), "conflictTopsDecoded")
    let file = nodes.first { $0.name == "Öğrenci Listesi Şubat.xlsx" }!
    let tmp = tmpDir()
    legacyExtract(win, names: [file.path], dest: tmp)
    expect(FileManager.default.fileExists(atPath: (tmp as NSString).appendingPathComponent(file.localPath)), true, "localPathUsesDecodedKey")
    // ./ önekli tar'da (normal arşiv) yerel yol eskisi gibi dosyayı bulur
    let d = tmpDir()
    write(d + "/dir/a.txt", "a")
    shell("cd '\(d)' && /usr/bin/tar -cf dot.tar ./dir")
    let dot = listInfo(d + "/dot.tar")
    let a = Node.buildTree(dot.entries).children.first!.children.first!
    let t2 = tmpDir()
    _ = runJobSync(Ops.extractStages(info: dot, names: [a.path], dest: t2, password: nil, mode: .rename))
    expect(FileManager.default.fileExists(atPath: (t2 as NSString).appendingPathComponent(a.localPath)), true, "normalArchiveKeyEqualsPath")
}

// Task 5: eklemede güncelleme koruması
do {
    let win = listInfo(fx + "/win.zip")
    let d = tmpDir()
    write(d + "/Öğrenci Listesi Şubat.xlsx", "yeni sürüm")
    write(d + "/yeni.txt", "y")
    write(d + "/ascii.txt", "a2")
    write(d + "/Resmi Yazılar/ek.txt", "e")
    write(d + "/Şube", "dosya")
    expect(Ops.addPlan(info: win, items: [d + "/Öğrenci Listesi Şubat.xlsx"]),
           .replaceFirst(["\u{EF99}\u{EFA7}renci Listesi \u{EF9E}ubat.xlsx"]), "addSameDecodedReplaces")
    expect(Ops.addPlan(info: win, items: [d + "/yeni.txt"]), .add, "addUnrelated")
    expect(Ops.addPlan(info: win, items: [d + "/ascii.txt"]), .add, "addSameAsNonLegacyIsNormal")
    expect(Ops.addPlan(info: listInfo(fx + "/utf.zip"), items: [d + "/Öğrenci Listesi Şubat.xlsx"]), .add, "addNonLegacyUnchanged")
    expect(Ops.addPlan(info: win, items: [d + "/Resmi Yazılar"]), .refuse, "addFolderSameNameRefused")
    expect(Ops.addPlan(info: win, items: [d + "/Şube"]), .refuse, "addFileOverLegacyFolderRefused")
    expect(Ops.addPlan(info: win, items: [d + "/yeni.txt", d + "/Resmi Yazılar"]), .refuse, "addAnyRefusedRefusesAll")

    let w2 = tmpDir()
    try! FileManager.default.copyItem(atPath: fx + "/win.zip", toPath: w2 + "/w.zip")
    let info = listInfo(w2 + "/w.zip")
    if case .replaceFirst(let old) = Ops.addPlan(info: info, items: [d + "/Öğrenci Listesi Şubat.xlsx"]) {
        expect(runJobSync(Ops.deleteStages(info: info, names: old, password: nil)).ok, true, "addReplace: delete ok")
        expect(runJobSync(Ops.addStages(info: listInfo(w2 + "/w.zip"), items: [d + "/Öğrenci Listesi Şubat.xlsx"], password: nil)).ok, true, "addReplace: add ok")
    }
    let after = listInfo(w2 + "/w.zip")
    expect(after.entries.filter { $0.name == "Öğrenci Listesi Şubat.xlsx" }.count, 1, "addReplaceEndToEnd")
    expect(after.entries.first { $0.name == "Öğrenci Listesi Şubat.xlsx" }?.sevenZipName, nil, "addReplace: new UTF-8 entry replaced old")
    expect(after.legacyNames, true, "addReplace: other names still fixed")
    expect(after.entries.map(\.name).contains("Resmi Yazılar/İzin Dilekçesi.docx"), true, "addReplace: others intact")
}

// Son inceleme düzeltmeleri
do {
    // I1: eski kodlu klasörde UTF-8 bayraklı dosya — tek klasör olarak çıkmalı, seçilince tamamı gelmeli
    let md = listInfo(fx + "/mixeddir.zip")
    expect(md.legacyNames, true, "mixedFolder: legacy")
    let d1 = tmpDir()
    legacyExtract(md, dest: d1)
    expect(nfcContents(d1), ["Resmi Yazılar"], "mixedFolderExtractAll: one folder")
    expect(nfcContents(d1 + "/Resmi Yazılar"), ["Rapor – Ekim.docx", "İzin Dilekçesi.docx"].sorted(), "mixedFolderExtractAll: both files")
    let folder = Node.buildTree(md.entries).children.first { $0.name == "Resmi Yazılar" }!
    let d2 = tmpDir()
    legacyExtract(md, names: ArchiveWindowController.paths(for: [folder]), dest: d2)
    expect(nfcContents(d2 + "/Resmi Yazılar"), ["Rapor – Ekim.docx", "İzin Dilekçesi.docx"].sorted(), "mixedFolderSelect")
    expect(folder.children.count, 2, "mixedFolderTree: both children")

    // I2: Türkçe adlı şifreli dosya tek başına seçilince şifre gerektiği anlaşılmalı
    let es = listInfo(fx + "/encsel.zip")
    let tree = Node.buildTree(es.entries)
    let secret = tree.children.first { $0.name == "Şifreli Not.txt" }!
    let plain = tree.children.first { $0.name == "Küçük.txt" }!
    expect(Ops.needsPassword(info: es, names: [secret.path]), true, "encryptedLegacySelectionNeedsPassword")
    expect(Ops.needsPassword(info: es, names: [plain.path]), false, "plainLegacySelectionNoPassword")

    // Taşıma hatası: hedefe yazılamazsa çıkanlar kaybolmamalı, hata bildirilmeli
    let ro = tmpDir()
    chmod(ro, 0o555)
    let staging = CompressOptions.temporaryDirectory(near: ro + "/x")
    _ = runJobSync(Ops.extractStages(info: listInfo(fx + "/win.zip"), names: nil, dest: staging, password: nil, mode: .overwrite))
    let res = Ops.finishLegacyExtract(staging: staging, dest: ro, mode: .rename, quarantine: nil, started: Date())
    chmod(ro, 0o755)
    expect(res.failed.isEmpty, false, "moveFailureReported")
    expect(res.keptStaging.map { FileManager.default.fileExists(atPath: $0) }, true, "moveFailureKeepsStaging")

    // Ekleme sırası: önce yeni ekle, sonra eskiyi sil — arada iptal olursa eski dosya kaybolmaz
    let w = tmpDir()
    try! FileManager.default.copyItem(atPath: fx + "/win.zip", toPath: w + "/w.zip")
    let d = tmpDir()
    write(d + "/Öğrenci Listesi Şubat.xlsx", "yeni sürüm")
    let seq = Ops.addSequence(info: listInfo(w + "/w.zip"), items: [d + "/Öğrenci Listesi Şubat.xlsx"], password: nil)
    expect(seq.map { $0.first?.args.first ?? "" }, ["a", "d"], "addReplaceAddsFirst")
    _ = runJobSync(seq[0])   // yalnız ilk adım (ikincisi iptal edilmiş gibi)
    let mid = listInfo(w + "/w.zip")
    // Arada iki "Öğrenci…" girdisi var; düzeltme (doğru olarak) uygulanmaz, eski girdi 7zz adıyla görünür
    expect(mid.entries.contains { $0.name == "\u{EF99}\u{EFA7}renci Listesi \u{EF9E}ubat.xlsx" }, true, "addReplaceCancelKeepsOld")
    _ = runJobSync(seq[1])
    expect(listInfo(w + "/w.zip").entries.filter { $0.name == "Öğrenci Listesi Şubat.xlsx" }.count, 1, "addReplaceSequenceEndsWithOne")
}

// Ertelenen küçükler (Türkçe ZIP adları)
do {
    // Açıklamasında EOCD imzası geçen ZIP: gerçek EOCD, açıklama uzunluğu dosya sonuna denk gelen kayıttır
    expect(LegacyZipNames.readCentralDirectory(fx + "/comment.zip")?.map(LegacyZipNames.decode), ["Öğrenci.txt"], "eocdCommentWithSignature")
    expect(listInfo(fx + "/comment.zip").entries.map(\.name), ["Öğrenci.txt"], "eocdCommentListing")
    // Sonda fazladan bayt da varsa: açıklaması dosya sonuna en çok yaklaşan kayıt gerçek EOCD'dir
    let junk = tmpDir() + "/junk.zip"
    var jd = try! Data(contentsOf: URL(fileURLWithPath: fx + "/comment.zip")); jd.append(contentsOf: [1, 2, 3, 4, 5])
    try! jd.write(to: URL(fileURLWithPath: junk))
    expect(LegacyZipNames.readCentralDirectory(junk)?.map(LegacyZipNames.decode), ["Öğrenci.txt"], "eocdCommentAndTrailingBytes")
    // Merkez dizin üst sınırı: aşan arşivde düzeltme yapılmaz (belleğe okunmaz)
    expect(LegacyZipNames.readCentralDirectory(fx + "/win.zip", maxDirectorySize: 10) == nil, true, "centralDirectoryCap")
    expect(LegacyZipNames.readCentralDirectory(fx + "/win.zip") != nil, true, "centralDirectoryCap: default reads")

    // Yalnızca büyük-küçük harfle ayrılan adlar: ikisi de doğru adla çıkar, ikincisi "_1" alır
    let cz = listInfo(fx + "/case.zip")
    expect(cz.legacyNames, true, "caseOnly: legacy")
    let dc = tmpDir()
    legacyExtract(cz, dest: dc)
    let got = nfcContents(dc)
    expect(got.count, 2, "caseOnly: both extracted")
    expect(got.filter(LegacyZipNames.hasSevenZipBytes), [], "caseOnly: no 7zz names left")
    expect(got.filter { $0.hasSuffix("_1.txt") }.count, 1, "caseOnly: second renamed")
    let bodies = Set(got.compactMap { try? String(contentsOfFile: dc + "/" + $0, encoding: .utf8) })
    expect(bodies, ["veri ÖDEV.txt", "veri ödev.txt"], "caseOnly: both contents kept")

    // Çok uzun Türkçe adlar (100 "ş", 90 "ğ"): macOS diskleri adı karakterle sayar, sorunsuz çıkmalı
    let dl = tmpDir()
    legacyExtract(listInfo(fx + "/long.zip"), dest: dl)
    expect(nfcContents(dl), [String(repeating: "ş", count: 100) + ".txt", "Klasör" + String(repeating: "ğ", count: 90)].sorted(), "longNames")
    expect(nfcContents(dl + "/Klasör" + String(repeating: "ğ", count: 90)), ["iç.txt"], "longNames: nested")

    // runLegacyExtract'in sonuç adımı: iptal ve yanlış şifrede hedefe hiçbir şey düşmez, geçici klasör silinir
    func stagedRun(_ info: ArchiveInfo, password: String?) -> (RarResult, String, String) {
        let dest = tmpDir()
        let staging = CompressOptions.temporaryDirectory(near: dest + "/x")
        let r = runJobSync(Ops.extractStages(info: info, names: nil, dest: staging, password: password, mode: .overwrite))
        return (r, staging, dest)
    }
    let win = listInfo(fx + "/win.zip")
    let (r1, s1, t1) = stagedRun(win, password: nil)
    let cancelled = RarResult(code: r1.code, output: r1.output, cancelled: true)
    if case .cancelled = Ops.concludeLegacyExtract(cancelled, staging: s1, dest: t1, mode: .rename, quarantine: nil, started: Date()) {} else { expect(false, true, "concludeCancelled") }
    expect(FileManager.default.fileExists(atPath: s1), false, "concludeCancelled: staging removed")
    expect(dirContents(t1), [], "concludeCancelled: dest untouched")

    let enc = listInfo(fx + "/enc.zip")
    let (r2, s2, t2) = stagedRun(enc, password: "yanlis")
    expect(r2.wrongPassword, true, "concludeWrongPassword: detected")
    if case .wrongPassword = Ops.concludeLegacyExtract(r2, staging: s2, dest: t2, mode: .rename, quarantine: nil, started: Date()) {} else { expect(false, true, "concludeWrongPassword") }
    expect(FileManager.default.fileExists(atPath: s2), false, "concludeWrongPassword: staging removed")
    expect(dirContents(t2), [], "concludeWrongPassword: unencrypted part not left in dest")

    let (r3, s3, t3) = stagedRun(win, password: nil)
    let failed = RarResult(code: 2, output: r3.output + "\nERROR: deneme")
    if case .finished(let f) = Ops.concludeLegacyExtract(failed, staging: s3, dest: t3, mode: .rename, quarantine: nil, started: Date()) {
        expect(f.failed, [], "concludePartial: moved")
    } else { expect(false, true, "concludePartial") }
    expect(nfcContents(t3).contains("Öğrenci Listesi Şubat.xlsx"), true, "concludePartial: extracted part placed")
}

// Process argümanları ayrıştırır ("Ş" → "S" + U+0327): Türkçe adlı seçim 7zz'de "No files to process" olmasın
do {
    let u = listInfo(fx + "/utfsel.zip")
    expect(u.legacyNames, false, "utfsel: not legacy")
    func sel(_ names: [String]) -> [String] {
        let d = tmpDir()
        _ = runJobSync(Ops.extractStages(info: u, names: names, dest: d, password: nil, mode: .rename))
        let fm = FileManager.default
        return (fm.enumerator(atPath: d)?.allObjects as? [String] ?? []).map { $0.precomposedStringWithCanonicalMapping }.sorted()
    }
    expect(sel(["Şube Listesi.txt"]), ["Şube Listesi.txt"], "selectTurkishUtf8Name")
    expect(sel(["Klasör/İçerik.txt"]), ["Klasör", "Klasör/İçerik.txt"], "selectTurkishNestedPath")
    expect(sel(["Klasör"]), ["Klasör", "Klasör/İçerik.txt"], "selectTurkishFolder")
    expect(sel([" lead.txt", "düz.txt"]), [" lead.txt", "düz.txt"], "selectAsciiSpaceAndTurkish")
    expect(sel(["Şube Listesi.txt", "*"]).contains("Şube Listesi.txt"), true, "selectTurkishWithWildcardName")

    let w = tmpDir()
    try! FileManager.default.copyItem(atPath: fx + "/utfsel.zip", toPath: w + "/u.zip")
    let del = runJobSync(Ops.deleteStages(info: listInfo(w + "/u.zip"), names: ["Şube Listesi.txt"], password: nil))
    expect(del.ok, true, "deleteTurkishName: ok")
    expect(names(w + "/u.zip").map { $0.precomposedStringWithCanonicalMapping }, [" lead.txt", "Klasör/İçerik.txt", "düz.txt"].sorted(), "deleteTurkishName")

    // tar.gz: iç aşamada da. Ad NFC olmalı: Swift write() ve shell() komutu da Process/Foundation üzerinden
    // ayrıştığından tar Python ile, adı ASCII kaçış dizileriyle yazılarak üretilir.
    let t = tmpDir()
    shell("cd '\(t)' && /usr/bin/python3 -I -c 'import tarfile,io\nwith tarfile.open(\"t.tar.gz\",\"w:gz\") as z:\n for n in [\"\\u00d6\\u011frenci Notu.txt\",\"di\\u011fer.txt\"]:\n  i=tarfile.TarInfo(n); i.size=3; z.addfile(i, io.BytesIO(b\"not\"))'")
    let tg = listInfo(t + "/t.tar.gz")
    expect(tg.entries.map { Array($0.name.utf8).count }.sorted(), [10, 18], "tarFixtureIsNFC")
    let node = Node.buildTree(tg.entries).children.first { $0.name.precomposedStringWithCanonicalMapping == "Öğrenci Notu.txt" }
    let td = tmpDir()
    if let node { _ = runJobSync(Ops.extractStages(info: tg, names: [node.path], dest: td, password: nil, mode: .rename)) }
    expect(dirContents(td).map { $0.precomposedStringWithCanonicalMapping }, ["Öğrenci Notu.txt"], "selectTurkishInTarGz")
}

// MARK: - Sonuç

if failures > 0 {
    print("\(failures) of \(checks) checks FAILED")
    exit(1)
}
print("all \(checks) checks passed")
