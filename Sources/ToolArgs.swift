import Foundation

/// 7zz argüman kuralları (yalnız Foundation; tümleşik sınamalar da kullanır)
enum ToolArgs {
    /// Arşivi değiştiren 7zz komutları (a, d) için şifre. Okumada boş "-p" "sorma" demektir; ama `a`/`d`'de
    /// 7zz boş -p görünce yeni şifre sormaya kalkar ve stdin kapalı olduğundan "Break signaled" (255) ile çıkar.
    static func updatePassword7z(_ pw: String?) -> [String] {
        guard let pw, !pw.isEmpty else { return [] }
        return ["-p" + pw]
    }
}
