# Windows ZIP'lerinde Türkçe Dosya Adları Uygulama Planı

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Windows'ta CP857 ile, UTF-8 bayrağı olmadan yazılmış ZIP adlarını MacRAR'da doğru göstermek ve tüm çıkartma yollarında doğru adla yazmak.

**Architecture:** ZIP merkez dizinini okuyan saf bir Swift okuyucusu adları ham bayttan çözer, 7zz listelemesine sırayla eşlenir. Bu arşivlerde çıkartma `/usr/bin/bsdtar` ile geçici klasöre yapılır, bsdtar'ın açamadığı girdiler 7zz `x -so` ile yazılır, sonra üst düzey öğeler kipe (üzerine yaz / yeniden adlandır / atla) göre hedefe taşınır. Test/silme/ekleme 7zz'de kalır; silme ve ekleme 7zz adlarıyla, çakışma korumalarıyla yapılır.

**Tech Stack:** Swift 5 dil kipi (swiftc 6.4), AppKit, gömülü 7zz 26.04, macOS `/usr/bin/bsdtar` (libarchive 3.7.4), sınama verisi için `/usr/bin/python3 -I`.

**Spec:** `docs/superpowers/specs/2026-11-30-zip-turkce-adlar-design.md`

## Global Constraints

- Dal: `yerel-duzeltmeler`. Sürüm `1.4.4.3`, `CFBundleVersion` `12`.
- Eski kodlu girdi tanımı: genel bayrak bit 11 kapalı, ek alan 0x7075 yok, ad baytlarından biri ≥ 0x80. Kod sayfası `CFStringEncodings.dosTurkish` (CP857).
- Yalnız tek dosyalı ZIP: 7zz başlığında `Type = zip` ve `Formats.isMultiVolume(path) == false`. ZIP64 / çok diskli / okunamayan merkez dizin → düzeltme yok (bugünkü davranış).
- Eşleşme koşulu: merkez dizin girdi sayısı == 7zz `Path` girdi sayısı (üstveri dahil) ve her eski kodlu girdi için `asciiOnly(decoded) == 7zzAdı`; her diğer girdi için UTF-8 çözümü (NFC) == 7zz adı (NFC). Biri tutmazsa düzeltme yok.
- Aynı çözülmüş yola düşen iki girdi varsa düzeltme yok.
- bsdtar desteklediği yöntemler (denendi): `Store`, `Deflate`, `BZip2`, `LZMA`, `PPMd`, `xz` (büyük/küçük harf duyarsız, `:` sonrası atılır, `ZipCrypto` / `AES-*` belirteçleri atılır). Diğer her yöntem (Deflate64 dahil) → 7zz `x -so`.
- bsdtar desenleri NFD ve `\ * ? [ ]` kaçışlı; desenler `-T <liste dosyası>` ile verilir (denendi: NFD, klasör deseni, `\?`, `\[` çalışıyor).
- bsdtar her zaman `--options hdrcharset=CP857 --exclude ._* --exclude __MACOSX` ile; arşivde şifreli girdi varsa her zaman `--passphrase <şifre ya da "macrar-yer-tutucu">`. Parolasız bsdtar şifreli arşivde sonsuz döngüye girer — hiçbir yol buna izin vermemeli.
- Yeni kullanıcı metinleri Türkçe anahtar + `L10n.en` İngilizce; yinelenen anahtar yok.
- Sınamalar yalnız `build/itest/` altına yazar.

## Review Focus

- Karışık arşiv (eski kodlu + sonradan eklenmiş UTF-8 girdiler): ikisi de doğru adla çıkmalı → Task 3 `mixedArchiveExtract`.
- Eski kodlu klasör adı seçilip çıkartılınca (ör. `Şube`) alt dosyaları da gelmeli → Task 3 `selectLegacyFolder`.
- Şifreli girdisi olan arşivde şifresiz bir öğe seçilince şifre sorulmadan ve asılmadan çıkmalı; şifreli girdi önce ya da sonra gelsin → Task 3 `placeholderPassphraseNoHang`.
- Adında `?` / `[` olan Türkçe ad yalnız kendisini çıkartmalı → Task 3 `legacyGlobCharsLiteral`.
- Aç / Göz At / sürükle, çözülmüş (NFC) yolu `tmp + node.path` diye birleştirir; bsdtar NFD yazar → dosya bulunmalı → Task 4 `nfcPathFindsNfdFile`.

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

**Files:** Modify: `Sources/RarEngine.swift` (ArchiveEntry, ArchiveInfo, parse7zListing, RarRunner.list). Test: `tests/integration/main.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces:
  - `ArchiveEntry.sevenZipName: String?` — 7zz'nin gördüğü ad, çözülmüş addan farklıysa; değilse nil. `ArchiveEntry.name` artık çözülmüş ad.
  - `ArchiveInfo.legacyNames: Bool` — en az bir girdi düzeltildiyse true; çıkartma yolu buna bakar.
  - `ArchiveInfo.sevenZipOrder: [String]` — parse7zListing'in gördüğü tüm `Path` değerleri, üstveri dahil, sırayla (eşleştirme için).
  - `static func LegacyZipNames.apply(to info: inout ArchiveInfo, central: [ZipCentralEntry]) -> Bool` — Global Constraints'teki koşullar; tutarsa entries (üstveri hariç, sıra korunarak) ve `metadataNames` çözülmüş adlara çevrilir, `sevenZipName` doldurulur; tutmazsa info'ya dokunmaz, false.
  - `RarRunner.list`: `.ok` dönmeden önce, `Type = zip` (details "ZIP" ile başlar) ve tek parçaysa `readCentralDirectory` + `apply` çağrılır.

- [ ] **Step 1: Sınamalar**
```swift
let w = listInfo(fx + "/win.zip")
expect(w.legacyNames, true, "listLegacy")
expect(w.entries.map(\.name).sorted(), ["Resmi Yazılar/İzin Dilekçesi.docx", "ascii.txt", "Öğrenci Listesi Şubat.xlsx", "Şube"].sorted(), "listDecodedNames")
expect(w.entries.first { $0.name == "Öğrenci Listesi Şubat.xlsx" }?.sevenZipName, "renci Listesi ubat.xlsx", "listKeeps7zName")
expect(w.entries.first { $0.name == "ascii.txt" }?.sevenZipName, nil, "asciiNo7zName")
expect(listInfo(fx + "/utf.zip").legacyNames, false, "utfUnchanged")
expect(listInfo(fx + "/dup.zip").legacyNames, false, "duplicateDecodedFallsBack")
expect(listInfo(fx + "/meta.zip").entries.map(\.name), ["Öğrenci.txt"], "legacyMetaHidden")
expect(Node.buildTree(w.entries).children.map(\.name).contains("Şube"), true, "treeShowsDecoded")
// collide.zip: çözülmüş adlar farklı (Öğrenci/Ğrenci) → düzeltme uygulanır
expect(listInfo(fx + "/collide.zip").entries.map(\.name).sorted(), ["Öğrenci.txt", "Ğrenci.txt"].sorted(), "collideDecoded")
```
- [ ] **Step 2:** FAIL. **Step 3:** uygula. **Step 4:** tüm sınamalar (eski 144 dahil) geçer.
- [ ] **Step 5:** `git commit -m "Listeleme: Windows ZIP'lerinde Türkçe adları göster"`

### Task 3: bsdtar ile çıkartma aşaması

**Files:** Modify: `Sources/RarEngine.swift` (RarTool, url, RarJob.parse, RarResult.isWrongPassword), `Sources/ToolArgs.swift`, `Sources/Operations.swift`. Test: `tests/integration/main.swift`

**Interfaces:**
- Consumes: Task 2 (`legacyNames`, `sevenZipName`, `compression`).
- Produces:
  - `RarTool.bsdtar` → `URL(fileURLWithPath: "/usr/bin/bsdtar")`.
  - `ToolArgs.bsdtarPattern(_ name: String) -> String` — NFD + `\` `*` `?` `[` `]` önüne `\`.
  - `ToolArgs.passphrasePlaceholder = "macrar-yer-tutucu"`.
  - `Ops.legacyExtractStages(info: ArchiveInfo, names: [String]?, staging: String, password: String?) -> [Stage]` — tek aşama: `["-x", "-v", "-f", info.path, "-C", staging, "--options", "hdrcharset=CP857", "--exclude", "._*", "--exclude", "__MACOSX"]` + (şifreli girdi varsa `["--passphrase", password ?? placeholder]`) + bsdtar'ın açamadığı her girdi için `["--exclude", bsdtarPattern(ad)]` + (names varsa `["-T", <TempDirs altında NFD desen listesi>]`).
  - RarJob: `monitoredTool == .bsdtar` iken `x <ad>` satırı `.file(ad)` olayı; yüzde yok.
  - `RarResult.isWrongPassword`: `x ` ile başlamayan ve `: Incorrect passphrase` içeren satır → true.
  - bsdtar sonucu: `RarResult.code` 0 → 0, ≠0 → 2 (bsdtar 1'i her hata için kullanır; uyarı değildir). Bu eşleme `legacyExtractStages`'i çalıştıran yerde değil, RarJob/runStages'te son aşama `.bsdtar` iken yapılır.

- [ ] **Step 1: Sınamalar** (her biri `runJobTimed(..., timeout: 10)` ile, staging = `tmpDir()`)
```swift
// tümü
expect(dirContents(s), ["Resmi Yazılar", "ascii.txt", "Öğrenci Listesi Şubat.xlsx", "Şube"].map(nfd).sorted(), "legacyExtractAll")
// selectLegacyFolder: names ["Resmi Yazılar"] → yalnız o klasör ve "İzin Dilekçesi.docx"
// mixedArchiveExtract: win.zip kopyasına 7zz ile "Yeni Şube.txt" eklenir; tümü → üç adın üçü de doğru
// legacyGlobCharsLiteral: glob.zip, names ["Ödev?.txt"] → yalnız "Ödev?.txt"; names ["Ödev[a].txt"] → yalnız o
// legacyMetaExcluded: meta.zip tümü → yalnız "Öğrenci.txt"
// placeholderPassphraseNoHang: enc.zip ve enc2.zip, names ["Açık.txt"], password nil → r != nil, ok, yalnız "Açık.txt"
// legacyWrongPassword: enc.zip tümü, "yanlis" → wrongPassword true; "secret" → ok, iki dosya
// legacyProgressEvents: runJobTimed'a olay toplayıcı eklenir; win.zip tümü → .file olayları "Öğrenci Listesi Şubat.xlsx"'in NFD hâlini içerir
// bsdtarErrorIsNotOk: d64.zip'te Deflate64 girdisi dışlanmadan (doğrudan bsdtar argümanlarıyla) → ok == false
// d64Excluded: legacyExtractStages(d64.zip) → ok, yalnız "Küçük.txt" (Deflate64 girdisi dışlandı)
```
  `nfd(_:)` sınama yardımcısı: `decomposedStringWithCanonicalMapping`.
- [ ] **Step 2:** FAIL. **Step 3:** uygula. **Step 4:** geçer; `ps` ile asılı bsdtar kalmadığı doğrulanır (`ps -A | grep -c "[/]usr/bin/bsdtar"` → 0).
- [ ] **Step 5:** `git commit -m "Türkçe adlı ZIP: bsdtar ile çıkartma aşaması"`

### Task 4: Geçici klasörden hedefe — açılamayan girdiler, kipler, karantina

**Files:** Modify: `Sources/Operations.swift`, `Sources/RarEngine.swift` (yardımcı). Test: `tests/integration/main.swift`

**Interfaces:**
- Consumes: Task 3.
- Produces:
  - `RarRunner.extractEntry(archive: String, sevenZipName: String, password: String?, to file: String) -> RarResult` — 7zz `["x", "-so", "-spd", passwordArg7z(pw), "--", archive, sevenZipName]`, stdout doğrudan `FileHandle(forWritingAtPath:)`'e (belleğe alınmaz), stderr çıktıya.
  - `struct LegacyFinish { var moved: [String]; var notExtracted: [String] }`
  - `Ops.finishLegacyExtract(info: ArchiveInfo, names: [String]?, staging: String, dest: String, mode: OverwriteArg, password: String?, quarantine: Data?, started: Date) -> LegacyFinish`:
    1. Seçime giren ve `supportedByBsdtar == false` olan her dosya girdisi: 7zz adı arşivde tekse `extractEntry` ile `staging/<çözülmüş ad>` (ara klasörler oluşturularak); değilse `notExtracted`'e eklenir.
    2. `staging` içindeki her üst düzey öğe (readdir ile) hedefe taşınır: `.overwrite` → dosya değiştirilir, klasör özyinelemeli birleştirilir; `.rename` → hedefte varsa `uniquePath`; `.skip` → hedefte varsa taşınmaz. Taşınanların son adları `moved`.
    3. `quarantine` varsa `Quarantine.apply(q, dest:, tops: moved, since: started)`.
    4. `staging` silinir.
- [ ] **Step 1: Sınamalar**
```swift
// d64Fallback7zz: d64.zip tümü → hedefte "Büyük Dosya.txt" (içerik doğru) ve "Küçük.txt"; notExtracted boş
// d64NonUniqueReported: d64dup.zip → notExtracted == ["Öğrenci.txt","Ğrenci.txt"] (sıralı karşılaştır), hedefte ikisi de yok
// modeRename: hedefte "Şube" klasörü varken → "Şube 2" oluşur, eski dokunulmaz
// modeSkip: hedefte "ascii.txt" (içerik "eski") varken → içerik "eski" kalır
// modeOverwriteMerges: hedefte "Resmi Yazılar/eski.txt" varken → hem eski.txt hem İzin Dilekçesi.docx
// legacyQuarantineApplied: win.zip kopyasına com.apple.quarantine verilir → taşınan "Öğrenci Listesi Şubat.xlsx"'te öznitelik var
// stagingRemoved: işlem sonrası staging yok
// nfcPathFindsNfdFile: FileManager.fileExists(dest + "/" + "Öğrenci Listesi Şubat.xlsx" (NFC)) == true
```
- [ ] **Step 2:** FAIL. **Step 3:** uygula. **Step 4:** geçer.
- [ ] **Step 5:** `git commit -m "Türkçe adlı ZIP: açılamayan girdiler 7zz ile, kipler, karantina"`

### Task 5: Arayüz akışına bağlama

**Files:** Modify: `Sources/Operations.swift` (runExtract), `Sources/Localization.swift`. Test: elle (Task 7) + mevcut sınamalar.

**Interfaces:**
- Consumes: Task 3–4.
- `Ops.runExtract`: `info.legacyNames` ise: staging = `CompressOptions.temporaryDirectory(near: dest)`; `runJob(stages: legacyExtractStages(...))`; sonra:
  - `r.cancelled` → staging silinir, `completion(false)`.
  - `r.wrongPassword` → staging silinir, şifre sorulur, yeniden.
  - diğer: arka planda `finishLegacyExtract`; ana kuyrukta: `notExtracted` boş değilse `Dialogs.info(L("Bazı dosyalar çıkartılamadı"), liste)`; `!r.ok` ise `Dialogs.error(L("Çıkartma başarısız"), r.errorSummary, details: r.output)` (taşınanlar hedefte kalır); `completion(r.ok && notExtracted.isEmpty, pw)`.
  - Değilse bugünkü 7zz yolu, değişmeden.
  - İngilizce: "Bazı dosyalar çıkartılamadı" → "Some files could not be extracted", ve açıklama metni "Bu dosyaların adı arşivde başka bir dosyayla aynı göründüğü için çıkartılamadı:\n%@" → "These files could not be extracted because their names look the same as another file in the archive:\n%@".
- [ ] **Step 1:** Uygula (arayüz kodu; davranış Task 3–4 sınamalarıyla kapsanır).
- [ ] **Step 2:** `./build.sh` (çeviri denetimi + tüm sınamalar) geçer.
- [ ] **Step 3:** `git commit -m "Türkçe adlı ZIP: pencere, Aç, Göz At, sürükle ve Finder komutlarında doğru adlar"`

### Task 6: Silme ve ekleme korumaları

**Files:** Modify: `Sources/Operations.swift` (delete, add), `Sources/ArchiveWindow.swift` (yalnız çağrı yerleri gerekiyorsa), `Sources/Localization.swift`. Test: `tests/integration/main.swift`

**Interfaces:**
- Produces:
  - `Ops.sevenZipDeleteNames(info: ArchiveInfo, selected: [String]) -> [String]?` — `legacyNames == false` ise `selected` aynen. Değilse: seçilen yolların kapsadığı (ad == yol ya da `yol + "/"` önekli) her girdinin `sevenZipName ?? name` değeri; bu değerlerden biri kapsam dışındaki bir girdinin 7zz adıyla aynıysa nil.
  - `enum AddPlan: Equatable { case add; case replaceFirst([String]); case refuse(String) }`
  - `Ops.addPlan(info: ArchiveInfo, items: [String]) -> AddPlan` — `legacyNames == false` → `.add`. Her öğe için `ad = lastPathComponent` (NFC): (a) bir eski kodlu girdinin 7zz adıyla aynıysa ve çözülmüş adı farklıysa → `.refuse`; (b) bir eski kodlu girdinin çözülmüş adıyla aynıysa: öğe dosyaysa ve o girdinin 7zz adı tekse → `.replaceFirst([7zz adı])`, öğe klasörse ya da 7zz adı tek değilse → `.refuse`. Birden çok öğe için değiştirilecek adlar birleştirilir; herhangi biri `.refuse` ise sonuç `.refuse`.
  - `Ops.delete`: `sevenZipDeleteNames` nil → `Dialogs.error(L("Silinemedi"), L("Seçilen dosyanın adı arşivde başka bir dosyayla aynı göründüğü için güvenle silinemiyor."))`. `Ops.add`: `.refuse(neden)` → hata penceresi; `.replaceFirst(adlar)` → önce `deleteStages(names: adlar)`, başarılıysa ekleme.
- [ ] **Step 1: Sınamalar** (gerçek 7zz ile, `collide.zip` ve `win.zip` kopyaları)
```swift
expect(Ops.sevenZipDeleteNames(info: listInfo(collide), selected: ["Öğrenci.txt"]), nil, "deleteCollisionRefused")
expect(Ops.sevenZipDeleteNames(info: listInfo(win), selected: ["Resmi Yazılar"]), ["Resmi Yazlar/zin Dilekesi.docx"], "deleteFolderMapsTo7z")
// deleteLegacyKeepsOthers: win.zip'ten "Öğrenci Listesi Şubat.xlsx" silinir (deleteStages + sevenZipDeleteNames) → kalanlar doğru adlarla listelenir
expect(Ops.addPlan(info: listInfo(win), items: [d + "/renci Listesi ubat.xlsx"]), .refuse(<metin>), "addSameAs7zNameRefused")
expect(Ops.addPlan(info: listInfo(win), items: [d + "/Öğrenci Listesi Şubat.xlsx"]), .replaceFirst(["renci Listesi ubat.xlsx"]), "addSameDecodedReplaces")
expect(Ops.addPlan(info: listInfo(win), items: [d + "/yeni.txt"]), .add, "addUnrelated")
expect(Ops.addPlan(info: listInfo(utf), items: [d + "/Öğrenci Listesi Şubat.xlsx"]), .add, "addNonLegacyUnchanged")
// addReplaceEndToEnd: replaceFirst + addStages → listede tek "Öğrenci Listesi Şubat.xlsx", legacyNames hâlâ geçerli ya da false ama ad doğru
```
  (`.refuse` metni sınamada `if case .refuse = ...` ile karşılaştırılır.)
- [ ] **Step 2:** FAIL. **Step 3:** uygula (+ İngilizce metinler). **Step 4:** geçer.
- [ ] **Step 5:** `git commit -m "Türkçe adlı ZIP: silme ve eklemede ad çakışması korumaları"`

### Task 7: Sürüm, kurulum, gerçek uygulamada deneme

**Files:** Modify: `Info.plist`, `RELEASE_NOTES.md`

- [ ] **Step 1:** Sürüm `1.4.4.3` / `12`; sürüm notuna Türkçe madde.
- [ ] **Step 2:** `MACRAR_BUILD_DIR=~/Library/Caches/MacRAR-build ./build.sh install` (MacRAR kapalıyken) → `✔ Kuruldu`.
- [ ] **Step 3: Elle** (`~/Desktop/Claude/macrar/build/tr-deneme/` altında `make_legacy_zips.py` çıktıları; çalışma klasörü burası değil):
  1. `win.zip` çift tıkla → pencerede `Öğrenci Listesi Şubat.xlsx`, `Resmi Yazılar/İzin Dilekçesi.docx`.
  2. Satır seç → Dosya > Seçilenleri Buraya Çıkart → Finder'da doğru ad.
  3. `--extract-folder` (Finder komutunun yolu) → `win/` altında doğru adlar.
  4. `d64.zip` Buraya Çıkart → iki dosya doğru adla.
  5. `enc.zip` → yalnız `Açık.txt` seçip çıkart: şifre sorulmaz; tümü: şifre sorulur.
  6. Değiştirilen ayarlar `defaults delete` ile geri alınır; deneme klasörü silinir.
- [ ] **Step 4:** `git commit -m "Sürüm 1.4.4.3: Windows ZIP'lerinde Türkçe adlar"`
