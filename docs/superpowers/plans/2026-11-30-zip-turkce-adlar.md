# Windows ZIP'lerinde Türkçe Dosya Adları Uygulama Planı

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Windows'ta CP857 ile, UTF-8 bayrağı olmadan yazılmış ZIP adlarını MacRAR'da doğru göstermek ve tüm çıkartma yollarında doğru adla yazmak.

**Architecture (revize, yaklaşım B):** ZIP merkez dizinini okuyan saf bir Swift okuyucusu adları ham bayttan çözer, 7zz listelemesine sırayla eşlenir. 7zz eski kodlu baytları U+EF00+bayt olarak gösterip yazdığından çıkartma 7zz ile geçici klasöre yapılır, adlar `restore` ile Türkçe'ye çevrilir, üst düzey öğeler kipe (üzerine yaz / yeniden adlandır / atla) göre hedefe taşınır. Seçim/silme 7zz adlarıyla (Node.path), görüntü ve yerel yollar doğru adlarla (Node.name/key). bsdtar kullanılmaz.

**Tech Stack:** Swift 5 dil kipi (swiftc 6.4), AppKit, gömülü 7zz 26.04, sınama verisi için `/usr/bin/python3 -I`.

**Spec:** `docs/superpowers/specs/2026-11-30-zip-turkce-adlar-design.md`

## Global Constraints

- Dal: `yerel-duzeltmeler`. Sürüm `1.4.4.3`, `CFBundleVersion` `12`.
- Eski kodlu girdi tanımı: genel bayrak bit 11 kapalı, ek alan 0x7075 yok, ad baytlarından biri ≥ 0x80. Kod sayfası `CFStringEncodings.dosTurkish` (CP857).
- Yalnız tek dosyalı ZIP: 7zz başlığında `Type = zip` ve `Formats.isMultiVolume(path) == false`. ZIP64 / çok diskli / okunamayan merkez dizin → düzeltme yok (bugünkü davranış).
- Eşleşme koşulu: merkez dizin girdi sayısı == 7zz `Path` girdi sayısı (üstveri dahil) ve her eski kodlu girdi için `sevenZipForm(ad baytları) == 7zzAdı`; her diğer girdi için UTF-8 çözümü (NFC) == 7zz adı (NFC). Biri tutmazsa düzeltme yok.
- Aynı çözülmüş yola düşen iki girdi varsa düzeltme yok.
- 7zz ad biçimi: eski kodlu baytlar U+EF00+bayt (U+EF80…U+EFFF). `sevenZipForm(bytes)` ve tersi `restore(s)` bire bir.
- Yeni kullanıcı metinleri Türkçe anahtar + `L10n.en` İngilizce; yinelenen anahtar yok.
- Sınamalar yalnız `build/itest/` altına yazar.

## Review Focus

- Karışık arşiv (eski kodlu + sonradan eklenmiş UTF-8 girdiler): ikisi de doğru adla çıkmalı → Task 3 `mixedArchiveExtract`.
- Eski kodlu klasör seçilip çıkartılınca alt dosyaları da doğru adla gelmeli → Task 3 `selectLegacyFolder`.
- Hedefte aynı doğru adlı öğe varken yeniden adlandır / atla / üzerine yaz doğru öğeye uygulanmalı → Task 3 `modeRename/modeSkip/modeOverwriteMerges`.
- Aç / Göz At / sürükle, yerel yolu doğru adla kurmalı (7zz adıyla değil) → Task 4 `localPathUsesDecodedKey`.
- Çakışma sorusu hedefte doğru adları aramalı (7zz adlarını değil) → Task 4 `conflictTopsDecoded`.

---

### Task 1: ZIP merkez dizin okuyucusu ve ad çözme

**Files:**
- Create: `Sources/LegacyZipNames.swift` (yalnız Foundation)
- Create: `tests/fixtures/make_legacy_zips.py`
- Modify: `tests/integration/main.swift` (yardımcı `makeLegacyZips(_ dir: String)`)

**Interfaces:**
- Produces:
  - `struct ZipCentralEntry { let nameBytes: [UInt8]; let utf8Flag: Bool; let hasUnicodePathExtra: Bool }`
  - `enum LegacyZipNames {`
    - `static func readCentralDirectory(_ path: String) -> [ZipCentralEntry]?` — EOCD'yi dosya sonundaki son 65 557 baytta arar; disk numarası ≠ 0, ZIP64 işaretli alanlar (0xFFFF/0xFFFFFFFF) ya da sınır dışı okuma → nil.
    - `static func isLegacy(_ e: ZipCentralEntry) -> Bool`
    - `static func decode(_ e: ZipCentralEntry) -> String` — eski kodluysa CP857, değilse UTF-8; sondaki `/` atılır, `\` → `/`, sonuç NFC.
    - `static func asciiOnly(_ s: String) -> String` — CP857 baytlarından ≥0x80 olanları atar (7zz'nin gösterdiği ad).
    - `static func supportedByBsdtar(method: String) -> Bool` — Global Constraints'teki küme. `}`
  - `tests/fixtures/make_legacy_zips.py OUTDIR`: aşağıdaki dosyaları üretir (adlar CP857, bayrak kapalı, `create_system=0`): `win.zip` (`Öğrenci Listesi Şubat.xlsx`, `Resmi Yazılar/İzin Dilekçesi.docx`, `ascii.txt`, `Şube/` klasör girdisi), `utf.zip` (aynı adlar UTF-8 bayraklı), `dup.zip` (eski kodlu `Öğrenci.txt` + UTF-8 bayraklı `Öğrenci.txt`), `collide.zip` (eski kodlu `Öğrenci.txt` ve `Ğrenci.txt` — ikisi de 7zz'de `renci.txt`), `glob.zip` (`Ödev?.txt`, `Ödev1.txt`, `Ödev[a].txt`), `meta.zip` (`Öğrenci.txt`, `__MACOSX/._Öğrenci.txt`, `._x`). Şifreli ve Deflate64 olanlar için: 7zz ile ASCII yer tutucu adlarla (`ABCDEFGHIJK.txt` gibi, hedef adla aynı CP857 bayt uzunluğunda) oluşturulan ZIP'te yerel başlık ve merkez dizin adları ofsetlerinden yerinde değiştirilir, bit 11 temizlenir: `enc.zip` (ZipCrypto, şifre `secret`; sıra: `Açık.txt` şifresiz önce, `Gizli Not.txt` şifreli sonra), `enc2.zip` (aynısı, şifreli önce), `d64.zip` (Deflate64, `Büyük Dosya.txt` + Deflate `Küçük.txt`), `d64dup.zip` (Deflate64, `Öğrenci.txt` ve `Ğrenci.txt` — 7zz adı aynı). Betik her dosyayı `-I` ile çalıştırılacak biçimde yazılır.

- [ ] **Step 1: Sınamaları yaz** (`tests/integration/main.swift`, "Türkçe ZIP adları" bölümü)
```swift
let fx = tmpDir(); makeLegacyZips(fx)
let cd = LegacyZipNames.readCentralDirectory(fx + "/win.zip")!
expect(cd.map(LegacyZipNames.decode), ["Öğrenci Listesi Şubat.xlsx", "Resmi Yazılar/İzin Dilekçesi.docx", "ascii.txt", "Şube"], "decodeCP857")
expect(cd.map(LegacyZipNames.isLegacy), [true, true, false, true], "isLegacy")
expect(LegacyZipNames.readCentralDirectory(fx + "/utf.zip")!.contains(where: LegacyZipNames.isLegacy), false, "utf8NotLegacy")
expect(LegacyZipNames.asciiOnly("Öğrenci Listesi Şubat.xlsx"), "renci Listesi ubat.xlsx", "asciiOnlyMatches7zz")
expect(LegacyZipNames.readCentralDirectory(fx + "/ascii.txt") == nil, true, "notZipNil")   // betik bir ascii.txt da bırakır
expect(["Store","Deflate","ZipCrypto Deflate","AES-256 Deflate","LZMA:eos","BZip2","PPMd","xz"].allSatisfy(LegacyZipNames.supportedByBsdtar), true, "bsdtarMethods")
expect(["Deflate64","AES-256 Deflate64","ZSTD",""].map(LegacyZipNames.supportedByBsdtar), [false,false,false,true], "bsdtarUnsupported")
```
  (Boş yöntem = klasör girdisi → true.)
- [ ] **Step 2:** `sh tests/integration.sh` → derleme hatası (`LegacyZipNames` yok).
- [ ] **Step 3:** `LegacyZipNames.swift` ve betiği yaz.
- [ ] **Step 4:** sınamalar geçer; ayrıca betiğin ürettiği `win.zip`'in `bsdtar -tf --options hdrcharset=CP857` çıktısında `Öğrenci` görünür (betiğin doğruluğu).
- [ ] **Step 5:** `git commit -m "ZIP merkez dizin okuyucusu: CP857 adları çöz"`

### Task 2: Listelemede doğru adlar

**Files:** Modify: `Sources/RarEngine.swift` (ArchiveEntry, ArchiveInfo, parse7zListing, RarRunner.list), `Sources/LegacyZipNames.swift`, `Sources/ArchiveWindow.swift` (Node.buildTree). Test: `tests/integration/main.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces:
  - `ArchiveEntry.sevenZipName: String?` (7zz adı, doğru addan farklıysa), `ArchiveEntry.name` = doğru ad.
  - `ArchiveInfo.legacyNames: Bool`, `ArchiveInfo.sevenZipOrder: [String]`.
  - `LegacyZipNames.sevenZipForm(_ bytes: [UInt8]) -> String` (`asciiOnly` bunun yerine geçer), `LegacyZipNames.restore(_ s: String) -> String` (U+EF80…U+EFFF dizilerini CP857 ile çözer, diğer karakterleri korur, NFC).
  - `LegacyZipNames.apply(to:central:) -> Bool` (Global Constraints koşulları; tekil doğru adlar).
  - `Node.buildTree`: `key`/`name` doğru addan, `path` 7zz adından (bileşen sayıları eşit).
- [ ] Step 1: sınamalar — `listLegacy`, `listDecodedNames`, `listKeeps7zName` (= "\u{EF99}\u{EFA7}renci Listesi \u{EF9E}ubat.xlsx"), `asciiNo7zName`, `utfUnchanged`, `duplicateDecodedFallsBack`, `legacyMetaHidden`, `treeShowsDecoded`, `treePathIs7zName`, `collideDecoded`, `encDecoded`, `restoreRoundTrip` (her sınama ZIP'inin her girdisi: `restore(sevenZipName) == name`), `restoreMixed` ("Yeni Şube" + 7zz biçimli parça).
- [ ] Step 2: FAIL. Step 3: uygula. Step 4: tüm sınamalar geçer.
- [ ] Step 5: `git commit -m "Listeleme: Windows ZIP'lerinde Türkçe adları göster"`

### Task 3: Geçici klasörden hedefe — ad çevirme, kipler, karantina

**Files:** Modify: `Sources/Operations.swift`. Test: `tests/integration/main.swift`

**Interfaces:**
- Consumes: Task 2.
- Produces: `Ops.finishLegacyExtract(staging: String, dest: String, mode: OverwriteArg, quarantine: Data?, started: Date) -> [String]` — (1) staging'deki her öğe en derinden başlayarak, adında U+EF80…U+EFFF varsa `restore` edilmiş ada yeniden adlandırılır (hedef ad varsa dokunulmaz); (2) üst düzey öğeler hedefe: `.overwrite` dosya değiştir + klasör özyinelemeli birleştir, `.rename` varsa `uniquePath`, `.skip` varsa taşıma; (3) karantina; (4) staging silinir. Dönüş: taşınan üst düzey adlar.
- [ ] Step 1: sınamalar (7zz `extractStages(..., dest: staging, mode: .overwrite)` + `finishLegacyExtract`): `legacyExtractAll`, `selectLegacyFolder` (names = Node.path "Resmi Yaz\u{EF8D}lar"), `mixedArchiveExtract`, `d64Extract` (iki dosya, içerik doğru), `encExtract` (şifre secret), `modeRename`, `modeSkip`, `modeOverwriteMerges`, `legacyQuarantineApplied`, `stagingRemoved`.
- [ ] Step 2: FAIL. Step 3: uygula. Step 4: geçer.
- [ ] Step 5: `git commit -m "Türkçe adlı ZIP: geçici klasörde adları çevir, kipe göre taşı"`

### Task 4: Arayüz akışına bağlama

**Files:** Modify: `Sources/Operations.swift` (runExtract, topLevelNames), `Sources/ArchiveWindow.swift` (openNode, prepareQuickLook, sürükleme moveIntoPlace).
**Interfaces:**
- `Ops.topLevelNames(info:names:)`: `info.legacyNames` ise adlar `restore` edilir (çakışma sorusu doğru adları arar).
- `Ops.runExtract`: `legacyNames` ise 7zz'yi `CompressOptions.temporaryDirectory(near: dest)` içine `.overwrite` ile çalıştırır; iptal → staging silinir; yanlış şifre → staging silinir, yeniden sorulur; diğer → arka planda `finishLegacyExtract`, sonra bugünkü sonuç pencereleri (hata/uyarı). Karantina yalnız `finishLegacyExtract` içinde.
- Pencere: yerel yollar `node.path` yerine `node.key` ile kurulur (normal arşivlerde aynı dosyayı gösterir).
- [ ] Step 1: sınamalar: `conflictTopsDecoded` (`topLevelNames(win, names: [Node.path])` → doğru adlar), `localPathUsesDecodedKey` (win.zip ağacındaki düğümün `key`'i ile `tmp + key` dosyası finish sonrası var), `normalArchiveKeyEqualsPath` (./ önekli tar'da `tmp + key` dosyası var).
- [ ] Step 2: FAIL. Step 3: uygula. Step 4: `./build.sh` geçer.
- [ ] Step 5: `git commit -m "Türkçe adlı ZIP: pencere, Aç, Göz At, sürükle ve Finder komutlarında doğru adlar"`

### Task 5: Eklemede güncelleme koruması

**Files:** Modify: `Sources/Operations.swift` (add), `Sources/Localization.swift`. Test: `tests/integration/main.swift`
**Interfaces:**
- `enum AddPlan: Equatable { case add; case replaceFirst([String]); case refuse }`
- `Ops.addPlan(info: ArchiveInfo, items: [String]) -> AddPlan` — `legacyNames == false` → `.add`. Her öğe için `ad = lastPathComponent` (NFC): bir eski kodlu girdinin doğru tam adıyla (üst düzey) aynıysa: dosyaysa `.replaceFirst([o girdinin 7zz adı])`, klasörse ya da o ad altında eski kodlu girdiler varsa `.refuse`. Birden çok öğenin değiştirilecek adları birleşir; biri `.refuse` ise sonuç `.refuse`.
- `Ops.add`: `.refuse` → `Dialogs.error(L("Eklenemedi"), L("Arşivde aynı adlı, Windows'ta oluşturulmuş bir klasör var; üzerine eklemek adları karıştırır. Klasörü ayrı bir arşive ekleyin."))`; `.replaceFirst` → önce `deleteStages`, sonra ekleme.
- [ ] Step 1: sınamalar: `addSameDecodedReplaces`, `addUnrelated`, `addNonLegacyUnchanged`, `addFolderSameNameRefused`, `addReplaceEndToEnd` (sonra listede tek "Öğrenci Listesi Şubat.xlsx").
- [ ] Step 2: FAIL. Step 3: uygula (+ İngilizce metinler). Step 4: geçer.
- [ ] Step 5: `git commit -m "Türkçe adlı ZIP: aynı adlı dosya eklemek eski girdinin yerine geçsin"`

### Task 6: Sürüm, kurulum, gerçek uygulamada deneme

**Files:** Modify: `Info.plist`, `RELEASE_NOTES.md`
- [ ] Step 1: Sürüm `1.4.4.3` / `12`; sürüm notu.
- [ ] Step 2: `MACRAR_BUILD_DIR=~/Library/Caches/MacRAR-build ./build.sh install` (MacRAR kapalıyken).
- [ ] Step 3: Elle (`~/Desktop/Claude/macrar/build/tr-deneme/`, çalışma klasörü burası değil): `win.zip` pencerede doğru adlar; satır seç → Seçilenleri Buraya Çıkart; `--extract-folder`; `d64.zip`; `enc.zip`. Ayarlar geri alınır, deneme klasörü silinir.
- [ ] Step 4: `git commit -m "Sürüm 1.4.4.3: Windows ZIP'lerinde Türkçe adlar"`
