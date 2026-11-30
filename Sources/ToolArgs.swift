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
        let dir = TempDirs.make("exclude")
        let file = (dir as NSString).appendingPathComponent("liste.txt")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try (names.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        } catch {
            return names.map { "-x!" + $0 }   // yazılamazsa eski yol
        }
        return ["-scsUTF-8", "-x@" + file]
    }

    /// Adlardan biri 7zz için joker karakter (? veya *) içeriyor mu?
    static func hasWildcards(_ names: [String]) -> Bool {
        names.contains { $0.contains("?") || $0.contains("*") }
    }
}
