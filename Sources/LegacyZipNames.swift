import Foundation

/// ZIP merkez dizinindeki bir girdinin ad bilgisi (ham bayt)
struct ZipCentralEntry {
    let nameBytes: [UInt8]
    let utf8Flag: Bool          // genel bayrak bit 11
    let unicodePath: String?    // Info-ZIP Unicode Path ek alanı (0x7075) varsa içindeki UTF-8 ad
    let method: UInt16
}

/// Windows'un yerleşik ZIP aracı adları eski OEM kod sayfasında (Türkçe Windows'ta CP857) ve UTF-8 bayrağı
/// olmadan yazar. macOS'taki 7zz bu adlardaki ASCII dışı baytları atıyor ("Öğrenci" → "renci"); bilgi geri
/// gelmediği için adlar ZIP'in merkez dizininden ham olarak okunup CP857 ile çözülür.
enum LegacyZipNames {
    private static let cp857 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosTurkish.rawValue)))

    // MARK: Merkez dizin

    /// Merkez dizini okur. ZIP değilse, çok diskliyse, ZIP64 ise ya da yapı tutarsızsa nil (düzeltme yapılmaz).
    static func readCentralDirectory(_ path: String) -> [ZipCentralEntry]? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd(), size >= 22 else { return nil }
        let tailLen = min(size, 65_557)   // EOCD (22) + en uzun açıklama (65 535)
        try? fh.seek(toOffset: size - tailLen)
        guard let tail = try? fh.read(upToCount: Int(tailLen)), tail.count == Int(tailLen) else { return nil }
        let t = [UInt8](tail)
        // Son EOCD imzası (PK\5\6)
        var eocd = -1
        var i = t.count - 22
        while i >= 0 {
            if t[i] == 0x50, t[i + 1] == 0x4B, t[i + 2] == 0x05, t[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        // ZIP64 EOCD bulucusu (PK\6\7) hemen önündeyse desteklenmez
        if eocd >= 20, t[eocd - 20] == 0x50, t[eocd - 19] == 0x4B, t[eocd - 18] == 0x06, t[eocd - 17] == 0x07 { return nil }
        let disk = u16(t, eocd + 4), cdDisk = u16(t, eocd + 6)
        let total = u16(t, eocd + 10)
        let cdSize = u32(t, eocd + 12), cdOffset = u32(t, eocd + 16)
        guard disk == 0, cdDisk == 0, total != 0xFFFF, cdSize != 0xFFFF_FFFF, cdOffset != 0xFFFF_FFFF,
              UInt64(cdOffset) + UInt64(cdSize) <= size else { return nil }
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
            let unicode = unicodePathField(Array(cd[extraStart..<(extraStart + extraLen)]))
            out.append(ZipCentralEntry(nameBytes: name, utf8Flag: flags & 0x0800 != 0, unicodePath: unicode, method: method))
            p = extraStart + extraLen + commentLen
        }
        return out
    }

    /// 0x7075 ek alanı: sürüm (1) + ad CRC (4) + UTF-8 ad
    private static func unicodePathField(_ extra: [UInt8]) -> String? {
        var p = 0
        while p + 4 <= extra.count {
            let id = u16(extra, p), len = Int(u16(extra, p + 2))
            guard p + 4 + len <= extra.count else { return nil }
            if id == 0x7075, len > 5 {
                return String(decoding: extra[(p + 9)..<(p + 4 + len)], as: UTF8.self)
            }
            p += 4 + len
        }
        return nil
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) | UInt16(b[o + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }

    // MARK: Ad çözme

    /// Eski kodlu girdi: UTF-8 bayrağı kapalı, Unicode Path ek alanı yok, ad baytlarından biri ≥ 0x80
    static func isLegacy(_ e: ZipCentralEntry) -> Bool {
        !e.utf8Flag && e.unicodePath == nil && e.nameBytes.contains { $0 >= 0x80 }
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

    /// 7zz'nin eski kodlu ad için gösterdiği biçim: ASCII dışı karakterler atılmış
    static func asciiOnly(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value < 0x80 }))
    }

    // MARK: bsdtar

    /// macOS bsdtar'ın (libarchive 3.7.4) açabildiği ZIP yöntemleri (denendi). 7zz'nin Method alanı:
    /// "ZipCrypto Deflate", "AES-256 Deflate64", "LZMA:eos"… Boş (klasör) → true. Bilinmeyen → false (7zz ile çıkar).
    static func supportedByBsdtar(method: String) -> Bool {
        let tokens = method.split(separator: " ").map(String.init)
            .filter { $0 != "ZipCrypto" && !$0.hasPrefix("AES") }
        guard let m = tokens.first else { return true }
        let base = (m.split(separator: ":").first.map(String.init) ?? m).lowercased()
        return ["store", "deflate", "bzip2", "lzma", "ppmd", "xz"].contains(base)
    }
}
