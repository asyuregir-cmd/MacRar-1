import Foundation

/// 7zz argüman kuralları (yalnız Foundation; tümleşik sınamalar da kullanır)
enum ToolArgs {
    /// Arşivi değiştiren 7zz komutları (a, d) için şifre. Okumada boş "-p" "sorma" demektir; ama `a`/`d`'de
    /// 7zz boş -p görünce yeni şifre sormaya kalkar ve stdin kapalı olduğundan "Break signaled" (255) ile çıkar.
    static func updatePassword7z(_ pw: String?) -> [String] {
        guard let pw, !pw.isEmpty else { return [] }
        return ["-p" + pw]
    }

    /// 7zz'de dosya adlarındaki ? ve * jokerini kapatır. DİKKAT: -xr!._* gibi dışlama desenlerindeki
    /// jokeri de kapatır; bu yüzden dışlama kullanan çıkartmada yalnız gerektiğinde verilir.
    static let literalNames = "-spd"

    /// Tek tek dışlanacak adlar için 7zz -x@liste argümanı. Binlerce "-x!ad" komut satırı sınırını (ARG_MAX)
    /// aşabileceğinden adlar geçici bir liste dosyasına yazılır (oturum sonunda TempDirs ile silinir).
    static func excludeListArgs(_ names: [String]) -> [String] {
        guard !names.isEmpty else { return [] }
        let listed = names.filter { !$0.contains("\n") && !$0.contains("\r") && !$0.contains("\"") }
        let inline = names.filter { $0.contains("\n") || $0.contains("\r") || $0.contains("\"") }.map { "-x!" + $0 }
        guard !listed.isEmpty else { return inline }
        let dir = TempDirs.make("exclude")
        let file = (dir as NSString).appendingPathComponent("liste.txt")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try (listed.map { "\"" + $0 + "\"" }.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        } catch {
            return names.map { "-x!" + $0 }   // yazılamazsa eski yol
        }
        return ["-scsUTF-8", "-x@" + file] + inline
    }

    /// Arşiv içi adları 7zz'ye komut satırından değil UTF-8 liste dosyasıyla (-i@) verir. Process (NSTask)
    /// argümanları dosya sistemi biçimine çevirip Türkçe harfleri ayrıştırır ("Ş" → "S" + U+0327); 7zz adları
    /// harfi harfine eşlediğinden böyle bir ad bulunamaz: "No files to process", hiçbir şey çıkmaz ama iş başarılı
    /// görünür (çift tıklanan PDF açılmaz). Her satır tırnak içinde yazılır: 7zz satır başı/sonundaki boşluğu
    /// kırpar ve yalnız dış tırnakları atar. Satır sonu veya çift tırnak içeren ad listeye yazılamaz, komut satırında kalır.
    /// Dönüş: "--"dan önce gelecek anahtarlar ve arşiv yolundan sonra gelecek adlar.
    static func nameListArgs(_ names: [String]) -> (switches: [String], positional: [String]) {
        let listed = names.filter { !$0.contains("\n") && !$0.contains("\r") && !$0.contains("\"") }
        let positional = names.filter { $0.contains("\n") || $0.contains("\r") || $0.contains("\"") }
        guard !listed.isEmpty else { return ([], positional) }
        let dir = TempDirs.make("names")
        let file = (dir as NSString).appendingPathComponent("liste.txt")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try (listed.map { "\"" + $0 + "\"" }.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        } catch {
            return ([], names)   // yazılamazsa eski yol
        }
        return (["-scsUTF-8", "-i@" + file], positional)
    }

    /// Aynı anahtar iki kez verilmesin (iki liste dosyası da -scsUTF-8 ister)
    static func uniqued(_ args: [String]) -> [String] {
        var seen = Set<String>()
        return args.filter { $0 != "-scsUTF-8" || seen.insert($0).inserted }
    }

    /// Adlardan biri 7zz için joker karakter (? veya *) içeriyor mu?
    static func hasWildcards(_ names: [String]) -> Bool {
        names.contains { $0.contains("?") || $0.contains("*") }
    }
}
