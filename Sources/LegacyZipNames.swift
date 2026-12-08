import Foundation

/// ZIP merkez dizinindeki bir girdinin ad bilgisi (ham bayt)
struct ZipCentralEntry {
    let nameBytes: [UInt8]
    let utf8Flag: Bool          // genel bayrak bit 11
    let unicodePath: String?    // Info-ZIP Unicode Path ek alanı (0x7075) varsa içindeki UTF-8 ad
    let method: UInt16
}

/// Windows'un yerleşik ZIP aracı adları eski OEM kod sayfasında (Türkçe Windows'ta CP857) ve UTF-8 bayrağı
/// olmadan yazar. macOS'taki 7zz bu adlardaki ASCII dışı her baytı U+EF00+bayt özel karakterine çevirir
/// (terminalde "Öğrenci" → "renci" gibi görünür). Doğru adlar ZIP'in merkez dizininden ham olarak okunup CP857
/// ile çözülür; 7zz'nin yazdığı adlar restore(_:) ile geri çevrilir.
enum LegacyZipNames {
    private static let cp857 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosTurkish.rawValue)))

    // MARK: Merkez dizin

    /// Merkez dizini okur. ZIP değilse, çok diskliyse, ZIP64 ise, merkez dizin maxDirectorySize'ı aşıyorsa
    /// (64 MB ≈ yüz binlerce girdi) ya da yapı tutarsızsa nil (düzeltme yapılmaz).
    static func readCentralDirectory(_ path: String, maxDirectorySize: Int = 64 << 20) -> [ZipCentralEntry]? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd(), size >= 22 else { return nil }
        let tailLen = min(size, 65_557)   // EOCD (22) + en uzun açıklama (65 535)
        try? fh.seek(toOffset: size - tailLen)
        guard let tail = try? fh.read(upToCount: Int(tailLen)), tail.count == Int(tailLen) else { return nil }
        let t = [UInt8](tail)
        // EOCD imzası (PK\5\6) sondan aranır. Açıklamanın içinde de bu imza geçebilir: gerçek kayıt, açıklama
        // uzunluğu dosyanın sonuna tam denk gelendir. Öyle bir kayıt yoksa (sonda fazladan bayt) açıklaması
        // dosya sonuna en çok yaklaşan (ama taşmayan) kayıt alınır.
        var eocd = -1, bestEnd = -1
        var i = t.count - 22
        while i >= 0 {
            if t[i] == 0x50, t[i + 1] == 0x4B, t[i + 2] == 0x05, t[i + 3] == 0x06 {
                let end = i + 22 + Int(u16(t, i + 20))
                if end == t.count { eocd = i; break }
                if end < t.count, end > bestEnd { eocd = i; bestEnd = end }
            }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        // ZIP64 EOCD bulucusu (PK\6\7) hemen önündeyse desteklenmez
        if eocd >= 20, t[eocd - 20] == 0x50, t[eocd - 19] == 0x4B, t[eocd - 18] == 0x06, t[eocd - 17] == 0x07 { return nil }
        let disk = u16(t, eocd + 4), cdDisk = u16(t, eocd + 6)
        let total = u16(t, eocd + 10)
        let cdSize = u32(t, eocd + 12), cdOffset = u32(t, eocd + 16)
        guard disk == 0, cdDisk == 0, total != 0xFFFF, cdSize != 0xFFFF_FFFF, cdOffset != 0xFFFF_FFFF,
              UInt64(cdOffset) + UInt64(cdSize) <= size,
              Int(cdSize) <= maxDirectorySize else { return nil }   // bozuk/kötü niyetli dev değer belleğe okunmasın
        try? fh.seek(toOffset: UInt64(cdOffset))
        guard let cdData = try? fh.read(upToCount: Int(cdSize)), cdData.count == Int(cdSize) else { return nil }
        let cd = [UInt8](cdData)
        var out: [ZipCentralEntry] = []
        var p = 0
        while out.count < Int(total) {
            guard p + 46 <= cd.count, u32(cd, p) == 0x0201_4B50 else { return nil }
            let flags = u16(cd, p + 8)
            let method = u16(cd, p + 10)
            let nameLen = Int(u16(cd, p + 28)), extraLen = Int(u16(cd, p + 30)), commentLen = Int(u16(cd, p + 32))
            let nameStart = p + 46, extraStart = nameStart + nameLen
            guard extraStart + extraLen + commentLen <= cd.count else { return nil }
            let name = Array(cd[nameStart..<extraStart])
            let unicode = unicodePathField(Array(cd[extraStart..<(extraStart + extraLen)]), nameBytes: name)
            out.append(ZipCentralEntry(nameBytes: name, utf8Flag: flags & 0x0800 != 0, unicodePath: unicode, method: method))
            p = extraStart + extraLen + commentLen
        }
        return out
    }

    /// 0x7075 ek alanı: sürüm (1) + ad CRC32 (4) + UTF-8 ad
    private static func unicodePathField(_ extra: [UInt8], nameBytes: [UInt8]) -> String? {
        var p = 0
        while p + 4 <= extra.count {
            let id = u16(extra, p), len = Int(u16(extra, p + 2))
            guard p + 4 + len <= extra.count else { return nil }
            if id == 0x7075, len > 5, extra[p + 4] == 1 {
                let expectedCRC = u32(extra, p + 5)
                if expectedCRC == crc32(nameBytes) {
                    return String(decoding: extra[(p + 9)..<(p + 4 + len)], as: UTF8.self)
                }
            }
            p += 4 + len
        }
        return nil
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in bytes {
            crc ^= UInt32(b)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return ~crc
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) | UInt16(b[o + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }

    // MARK: Ad çözme

    /// Eski kodlu girdi: UTF-8 bayrağı kapalı, Unicode Path ek alanı yok, ad baytlarından biri ≥ 0x80
    /// ve bayt dizisi geçerli UTF-8 değil (UTF-8 bayrağı unutulmuş arşivler CP857 sanılıp bozulmasın).
    static func isLegacy(_ e: ZipCentralEntry) -> Bool {
        !e.utf8Flag && e.unicodePath == nil && e.nameBytes.contains { $0 >= 0x80 }
            && String(bytes: e.nameBytes, encoding: .utf8) == nil
    }

    /// Girdinin doğru adı (NFC, sondaki "/" atılmış, "\" → "/")
    static func decode(_ e: ZipCentralEntry) -> String {
        let raw: String
        if isLegacy(e) {
            raw = String(data: Data(e.nameBytes), encoding: cp857) ?? String(decoding: e.nameBytes, as: UTF8.self)
        } else if let u = e.unicodePath {
            raw = u
        } else {
            raw = String(decoding: e.nameBytes, as: UTF8.self)
        }
        var s = raw.replacingOccurrences(of: "\\", with: "/")
        while s.hasSuffix("/") { s.removeLast() }
        return s.precomposedStringWithCanonicalMapping
    }

    /// 7zz'nin eski kodlu ad için gösterdiği ve diske yazdığı biçim: ASCII baytlar aynen, ≥ 0x80 her bayt
    /// U+EF00+bayt (U+EF80…U+EFFF) özel karakteri. Terminalde boş görünür ama tekil ve geri çevrilebilir.
    static func sevenZipForm(_ bytes: [UInt8]) -> String {
        var v = String.UnicodeScalarView()
        for b in bytes { v.append(Unicode.Scalar(b < 0x80 ? UInt32(b) : 0xEF00 + UInt32(b))!) }
        var s = String(v).replacingOccurrences(of: "\\", with: "/")
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 7zz biçimli adı doğru Türkçe ada çevirir: U+EF80…U+EFFF dizileri bayta dönüp CP857 ile çözülür,
    /// diğer karakterler (ASCII, UTF-8 girdilerin harfleri) korunur. Sonuç NFC.
    static func restore(_ s: String) -> String {
        var out = ""
        var run: [UInt8] = []
        func flush() {
            guard !run.isEmpty else { return }
            out += String(data: Data(run), encoding: cp857) ?? String(decoding: run, as: UTF8.self)
            run.removeAll()
        }
        for u in s.unicodeScalars {
            if (0xEF80...0xEFFF).contains(u.value) { run.append(UInt8(u.value - 0xEF00)) }
            else { flush(); out.unicodeScalars.append(u) }
        }
        flush()
        return out.precomposedStringWithCanonicalMapping
    }

    /// Adda 7zz'nin eski kodlu bayt karakteri var mı?
    static func hasSevenZipBytes(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0xEF80...0xEFFF).contains($0.value) }
    }

    // MARK: Listelemeye uygulama

    /// Merkez dizindeki doğru adları 7zz listelemesine sırayla eşler. Tutarsızlıkta (sayı, ad biçimi) ya da iki
    /// girdi aynı doğru ada düşüyorsa (bir dosya diğerinin üzerine yazılırdı) hiçbir şey değişmez, false döner.
    @discardableResult
    static func apply(to info: inout ArchiveInfo, central: [ZipCentralEntry]) -> Bool {
        guard central.contains(where: isLegacy), central.count == info.sevenZipOrder.count else { return false }
        var pairs: [(raw: String, decoded: String)] = []
        for (raw, e) in zip(info.sevenZipOrder, central) {
            let decoded = decode(e)
            if isLegacy(e) {
                guard raw == sevenZipForm(e.nameBytes) else { return false }
            } else {
                guard raw.precomposedStringWithCanonicalMapping == decoded else { return false }
            }
            pairs.append((raw, decoded))
        }
        guard Set(pairs.map(\.decoded)).count == pairs.count else { return false }
        let visible = pairs.filter { !ArchivePath.isAppleMetadata($0.raw) }
        guard visible.count == info.entries.count else { return false }
        for i in info.entries.indices {
            guard info.entries[i].name == visible[i].raw else { return false }
        }
        for i in info.entries.indices where visible[i].decoded != visible[i].raw {
            info.entries[i].sevenZipName = visible[i].raw
            info.entries[i].name = visible[i].decoded
        }
        info.legacyNames = true
        return true
    }
}
