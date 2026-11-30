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

// MARK: - Sonuç

if failures > 0 {
    print("\(failures) of \(checks) checks FAILED")
    exit(1)
}
print("all \(checks) checks passed")
