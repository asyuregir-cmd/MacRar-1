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
/// build/itest/work altında yeni, boş bir klasör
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

func dirContents(_ path: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
}

/// Uygulamanın ilerleme penceresinin kullandığı RarJob'ı çalıştırır ve bitmesini bekler
func runJobSync(_ stages: [Stage], cwd: String? = nil) -> RarResult {
    var result: RarResult?
    let job = RarJob()
    job.start(stages: stages, cwd: cwd) { result = $0 }
    while result == nil { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
    return result!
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

// MARK: - Sonuç

if failures > 0 {
    print("\(failures) of \(checks) checks FAILED")
    exit(1)
}
print("all \(checks) checks passed")
