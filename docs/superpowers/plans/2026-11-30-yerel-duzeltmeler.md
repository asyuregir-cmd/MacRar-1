# MacRAR yerel düzeltmeler (1.4.4.1) Uygulama Planı

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Amaç:** MacRAR 1.4.4'te doğrulanan 5 ana ve 3 küçük hatayı düzeltip 1.4.4.1 olarak /Applications'a kurmak.

**Mimari:** Komut argümanı üreten kod küçük, saf yardımcılara (`ToolArgs`, `Ops.*Stages`) çekilir; böylece gerçek 7zz ile çalışan bir tümleşik sınama ikili dosyası aynı kodu çağırabilir. Arayüz akışları (pencere, diyalog) değişmez; yalnızca aldıkları argümanlar ve sonuç yorumu değişir.

**Teknoloji:** Swift 5 dil kipi (swiftc 6.4), AppKit, gömülü 7zz 26.04, zsh betikleri.

**Tasarım:** `docs/superpowers/specs/2026-11-30-yerel-duzeltmeler-design.md`

## Genel Kısıtlar

- Dal: `yerel-duzeltmeler`; uzak depo adı `upstream`. Her görev ayrı kayıt.
- Sürüm: `CFBundleShortVersionString` = `1.4.4.1`, `CFBundleVersion` = `10`.
- İmza: build.sh'nin ad-hoc yolu (Developer ID yok). Güncelleme denetimi açık kalır.
- Yeni kullanıcı metni Türkçe anahtar + `L10n.en` tablosunda İngilizce karşılık; tabloda yinelenen anahtar olmamalı (build.sh denetler).
- Sınamalar kullanıcının gerçek dosyalarına dokunmaz: yalnızca `build/itest/` altındaki geçici klasörler. `~/Library/Application Support/MacRAR` hiçbir sınamada kullanılmaz.
- **`-spd` her komuta konmaz:** 7zz'de `-spd`, `-xr!._*` dışlamasındaki jokeri de kapatır (denendi: `._y.txt` çıktı). Çıkartmada yalnızca seçilen adlarda `*`/`?` varsa kullanılır.

## İnceleme Odağı

- Şifreli başlıklı (`-mhe`) 7z'ye şifreyle ekleme: `-mhe=on` ve `-p<şifre>` korunmalı → Görev 1 sınaması `addEncryptedHeaders`.
- tar.gz sıkıştırma iptal edilince kaynak klasör yerinde kalmalı → Görev 5 sınaması `tgzKeepsSourcesUntilSuccess`.
- Doğru şifreyle açılan şifreli ZIP yine "şifre hatalı" sayılmamalı → Görev 4 sınaması `realWrongPasswordStillDetected` + `correctPasswordNotFlagged`.
- Jokerli ad seçilip çıkartılırken macOS üstverisi (`._x`) sızmamalı → Görev 3 sınaması `literalExtractStillSkipsMetadata`.
- Boru hattında son aşama erken kapanınca ilk aşamanın SIGPIPE'ı hata sayılmamalı → Görev 2 birim sınaması `signaledEarlierStageIgnored`.

---

### Görev 1: Tümleşik sınama düzeni + şifresiz arşive ekleme/silme

**Files:**
- Create: `tests/integration.sh`, `tests/integration/main.swift`, `tools/7zz`, `tools/7zip-license.txt` (tools/ git'e girmez, .gitignore'da)
- Create: `Sources/ToolArgs.swift`
- Modify: `Sources/Operations.swift:289-351` (add/delete), `build.sh:55-56`

**Interfaces:**
- Produces:
  - `enum ToolArgs { static func updatePassword7z(_ pw: String?) -> [String] }` — şifre yok/boşsa `[]`, varsa `["-p" + pw]`. (Okuma işlemleri `RarRunner.passwordArg7z` ile `-p` kullanmaya devam eder: boş `-p` orada "sorma" anlamına gelir.)
  - `Ops.addStages(info: ArchiveInfo, items: [String], password: String?) -> [Stage]`
  - `Ops.deleteStages(info: ArchiveInfo, names: [String], password: String?) -> [Stage]`
  - Sınama yardımcıları (tests/integration/main.swift): `expect(_:_:_:)`, `tmpDir() -> String`, `make7z(_ args: [String], cwd: String)`, `listInfo(_ path: String, pw: String? = nil) -> ArchiveInfo`, `runJobSync(_ stages: [Stage]) -> RarResult` (RarJob'ı başlatıp `RunLoop.main.run(until:)` ile tamamlanmasını bekler).

- [ ] **Adım 1: Araçları ve sınama düzenini kur**
  `tools/` yoksa `/Applications/MacRAR.app/Contents/Resources/7zz` ve `7zip-license.txt`'i `tools/`'a kopyala (aynı 26.04). `tests/integration.sh`: `Sources/*.swift` içinden `main.swift` hariç hepsini + `tests/integration/main.swift`'i `-framework AppKit -framework UniformTypeIdentifiers -framework Quartz -module-name MacRAR` ile `build/itest/run`'a derler, `tools/7zz`'yi `build/itest/`'e kopyalar (RarRunner.resourceDir ikili dosyanın yanına bakar), çalıştırır. build.sh'de `sh tests/run.sh`'den sonra `sh tests/integration.sh` eklenir.

- [ ] **Adım 2: Başarısız sınamaları yaz**
```swift
// addPlainZip / addPlain7z: src/b.txt içeren şifresiz arşiv, c.txt eklenir
let r = runJobSync(Ops.addStages(info: listInfo(zip), items: [c], password: nil))
expect(r.ok, true, "addPlainZip")            // aynısı .7z için "addPlain7z"
expect(listInfo(zip).entries.map(\.name).sorted(), ["b.txt", "c.txt"], "addPlainZip: entries")
// deletePlainZip
expect(runJobSync(Ops.deleteStages(info: listInfo(zip), names: ["b.txt"], password: nil)).ok, true, "deletePlainZip")
expect(listInfo(zip).entries.map(\.name), ["c.txt"], "deletePlainZip: entries")
// addEncryptedHeaders: -psecret -mhe=on ile yapılmış 7z
let info = listInfo(ench, pw: "secret")      // headersEncrypted=true olacak şekilde Ops.listInteractive mantığı: önce nil ile wrongPassword, sonra şifre
expect(runJobSync(Ops.addStages(info: info, items: [c], password: "secret")).ok, true, "addEncryptedHeaders")
expect(RarRunner.list(ench, password: nil).isWrongPassword, true, "addEncryptedHeaders: headers still encrypted")
```
  (`ListOutcome` için sınama dosyasında `isWrongPassword` uzantısı tanımlanır.) `addEncryptedHeaders`'ta `info.headersEncrypted = true` elle atanır.

- [ ] **Adım 3: Çalıştır, başarısız olduğunu gör**
  Run: `sh tests/integration.sh` — Expected: `Ops.addStages` tanımsız diye derleme hatası.

- [ ] **Adım 4: Uygula**
  `ToolArgs.swift` (yalnız Foundation). Ops.add/delete içindeki stage kurulumu `addStages`/`deleteStages`'e taşınır; `.other` dalında `RarRunner.passwordArg7z(pw)` yerine `ToolArgs.updatePassword7z(pw)`; `-mhe=on` yalnız şifre varsa eklenir. `.rar` dalı aynen taşınır.

- [ ] **Adım 5: Sına** — Run: `sh tests/integration.sh` → Expected: `all N checks passed`; `sh tests/run.sh` geçer.

- [ ] **Adım 6: Kaydet** — `git commit -m "Şifresiz ZIP/7z'ye ekleme ve silme: boş -p verme"` (+ tümleşik sınama düzeni)

### Görev 2: Boru hattında ilk aşamanın hatasını yutma

**Files:** Modify: `Sources/RarEngine.swift:188-214` (runStages), `:375-386` (RarJob terminationHandler); `Sources/Operations.swift:183-191` (test aşamaları). Test: `tests/integration/main.swift`

**Interfaces:**
- Produces:
  - `RarRunner.pipelineStatus(_ stages: [(status: Int32, signaled: Bool)]) -> Int32` — son aşama 0/1 değilse onun kodu; değilse sinyalle bitmemiş önceki aşamalardan ilk `status >= 2` olanın kodu; yoksa son aşamanın kodu.
  - `Ops.testStages(info: ArchiveInfo, password: String?) -> [Stage]`

- [ ] **Adım 1: Sınamaları yaz**
```swift
expect(RarRunner.pipelineStatus([(2, false), (0, false)]), 2, "pipe: first stage error wins")
expect(RarRunner.pipelineStatus([(0, false), (0, false)]), 0, "pipe: all ok")
expect(RarRunner.pipelineStatus([(13, true), (2, false)]), 2, "signaledEarlierStageIgnored")
expect(RarRunner.pipelineStatus([(0, false), (1, false)]), 1, "pipe: last warning kept")
// badTarGz: geçerli tar.gz'nin 150000. baytı 0xFF yapılır (a.bin 300 KB rastgele)
expect(runJobSync(Ops.testStages(info: listInfo(bad), password: nil)).ok, false, "badTarGz: test fails")
expect(RarRunner.runStages(Ops.testStages(info: listInfo(bad), password: nil)).ok, false, "badTarGz: sync runner")
expect(runJobSync(Ops.extractStages(info: listInfo(bad), names: nil, dest: d, password: nil, mode: .rename)).ok, false, "badTarGz: extract fails")
expect(runJobSync(Ops.testStages(info: listInfo(good), password: nil)).ok, true, "goodTarGz: test passes")
```
- [ ] **Adım 2:** `sh tests/integration.sh` → derleme hatası / badTarGz FAIL.
- [ ] **Adım 3: Uygula.** `runStages`: tüm süreçleri bekledikten sonra `pipelineStatus` (`signaled` = `terminationReason == .uncaughtSignal`). RarJob terminationHandler: hâlâ çalışanları `terminate()`, **sonra tümüne `waitUntilExit()`** (çalışan süreçte `terminationStatus` okumak çöker), ardından `pipelineStatus`. `runTest` stage kurulumunu `testStages`'e taşı.
- [ ] **Adım 4:** sınamalar geçer.
- [ ] **Adım 5:** `git commit -m "Boru hattı: önceki aşamanın hata kodunu hesaba kat (bozuk tar.gz artık başarılı sayılmıyor)"`

### Görev 3: `?` ve `*` içeren adlar joker sayılmasın

**Files:** Modify: `Sources/ToolArgs.swift`, `Sources/RarEngine.swift` (ArchiveInfo, parse7zListing flush), `Sources/Operations.swift` (extractStages, addStages, deleteStages), `Sources/Dialogs.swift:493-498` (sevenZipCommon). Test: `tests/integration/main.swift`

**Interfaces:**
- Consumes: Görev 1 `addStages`/`deleteStages`.
- Produces:
  - `ToolArgs.literalNames = "-spd"`, `ToolArgs.hasWildcards(_ names: [String]) -> Bool` (`*` veya `?` içeren ad var mı)
  - `ArchiveInfo.metadataNames: [String]` — listelemede atlanan `__MACOSX`/`._` girdilerinin ham adları (parse7zListing flush'ta toplanır).
- Kural: ekleme, silme ve sıkıştırma (7zz) her zaman `-spd` alır (dışlama kullanmazlar). Çıkartma (düz ve tar iç aşaması) yalnızca `names` jokerliyse `-spd` alır ve o durumda `-xr!` desenleri yerine seçilen adların altındaki her `metadataNames` girdisi için `-x!<ad>` verilir.

- [ ] **Adım 1: Sınamalar**
```swift
// wild.zip: a1.txt, a?.txt, a2.txt  (+ ._a?.txt AppleDouble girdisi)
expect(runJobSync(Ops.deleteStages(info: listInfo(wild), names: ["a?.txt"], password: nil)).ok, true, "literalDelete ok")
expect(listInfo(wild).entries.map(\.name).sorted(), ["a1.txt", "a2.txt"], "literalDelete: only a?.txt removed")
// literalExtract (yeni wild.zip): names ["a?.txt"] → hedefte yalnızca "a?.txt"
expect(try! FileManager.default.contentsOfDirectory(atPath: d).sorted(), ["a?.txt"], "literalExtractStillSkipsMetadata")
// literalAdd: diskte a1.txt ve a?.txt var, items [".../a?.txt"] → arşivde yalnız "a?.txt"
// plainExtractSkipsMetadata: meta.zip (x.txt, __MACOSX/._x.txt, ._y.txt), names nil → hedefte yalnız ["x.txt"]
```
- [ ] **Adım 2:** sınamalar FAIL (silmede a1/a2 de gider).
- [ ] **Adım 3:** Kuralı uygula.
- [ ] **Adım 4:** sınamalar + Görev 1–2 sınamaları geçer.
- [ ] **Adım 5:** `git commit -m "Adında ? veya * olan dosyalar joker olarak eşleşmesin (-spd)"`

### Görev 4: Şifre hatası dosya adlarında aranmasın

**Files:** Modify: `Sources/RarEngine.swift:63-67`. Test: `tests/integration/main.swift`

**Interfaces:**
- Produces: `static func RarResult.isWrongPassword(code: Int32, output: String) -> Bool`; `wrongPassword` bunu çağırır.
- Kural (satır satır, `\u{8}` temizlenmiş): kod 11 (rar aracı) → true. Bir satır sayılır eğer: (a) `ERROR:`'dan önceki kısım boş ya da yalnız yüzde (`^\s*(\d{1,3}%)?\s*$`) ve `ERROR:` sonrası (kırpılmış) `Wrong password : ` ile başlıyor ya da `Cannot open encrypted archive. Wrong password?` ile bitiyor; veya (b) satır `Incorrect password` ya da `The specified password is incorrect` ile başlıyor (rar). Diğer her şey (`- ad`, `Path = ad`) sayılmaz.

- [ ] **Adım 1: Sınamalar**
```swift
expect(RarResult.isWrongPassword(code: 0, output: "- Wrong password notlari.txt\nEverything is Ok"), false, "nameInExtractLog")
expect(RarResult.isWrongPassword(code: 0, output: "Path = Wrong password notlari.txt"), false, "nameInListing")
expect(RarResult.isWrongPassword(code: 2, output: "  0%    ERROR: Wrong password : src/b.txt"), true, "7zz wrong file password")
expect(RarResult.isWrongPassword(code: 2, output: "ERROR: e.7z : Cannot open encrypted archive. Wrong password?"), true, "7zz encrypted headers")
expect(RarResult.isWrongPassword(code: 11, output: ""), true, "rar code 11")
// realWrongPasswordStillDetected: enc.zip (-psecret), extractStages pw "yanlis" → runJobSync(...).wrongPassword == true
// correctPasswordNotFlagged: aynı, pw "secret" → ok == true, wrongPassword == false
// listingNotFlagged: "Wrong password notlari.txt" içeren zip → RarRunner.list(..., nil) .ok döner
```
- [ ] **Adım 2:** `nameInExtractLog`, `nameInListing`, `listingNotFlagged` FAIL.
- [ ] **Adım 3:** Uygula. **Adım 4:** geçer.
- [ ] **Adım 5:** `git commit -m "Şifre hatasını yalnız hata satırlarında ara (dosya adındaki 'Wrong password' sonsuz soruya sokmasın)"`

### Görev 5: tar.gz/xz/bz2 — kaynaklar iş bitmeden silinmesin, geçici tar hedef diskte

**Files:** Modify: `Sources/Dialogs.swift:529-538` (buildSteps tar ailesi), `Sources/Operations.swift:261-285` (compress/runSteps). Test: `tests/integration/main.swift`

**Interfaces:**
- Produces: `CompressOptions.sourcesToRemoveAfterSuccess(items: [String]) -> [String]` — format `.tgz/.txz/.tbz2` ve `deleteAfter` ise `items`, değilse `[]`.
- Kural: tar ailesinin 1. adımı `-sdel` almaz; geçici tar `"<arşivin klasörü>/.MacRAR-<UUID>.tar"`. `Ops.compress`, tüm adımlar başarıyla bitince `sourcesToRemoveAfterSuccess` listesini `FileManager.trashItem` ile Çöp'e taşır (geri alınabilir; tasarımda "silinir" denmişti, Çöp benim tercihim). Başarısızlık/iptalde dokunmaz.

- [ ] **Adım 1: Sınamalar**
```swift
var o = CompressOptions(archivePath: dir + "/x.tar.gz"); o.format = .tgz; o.deleteAfter = true
let steps = o.buildSteps(items: [src])
expect(steps.flatMap(\.args).contains("-sdel"), false, "tgzNoSdel")
expect(((steps[0].args.last { $0.hasSuffix(".tar") }! ) as NSString).deletingLastPathComponent, dir, "tgzTempTarBesideArchive")
expect(o.sourcesToRemoveAfterSuccess(items: [src]), [src], "tgzRemovalList")
// tgzKeepsSourcesUntilSuccess: steps[0]'ı runJobSync ile çalıştır, steps[1]'i çalıştırma (iptal benzetimi) → src hâlâ var
expect(FileManager.default.fileExists(atPath: src), true, "tgzKeepsSourcesUntilSuccess")
o.format = .zip; expect(o.sourcesToRemoveAfterSuccess(items: [src]), [], "zipUsesSdelInstead")
```
- [ ] **Adım 2:** FAIL. **Adım 3:** Uygula. **Adım 4:** geçer.
- [ ] **Adım 5:** `git commit -m "tar.gz/xz/bz2: kaynakları yalnız iş başarıyla bitince Çöp'e taşı; geçici tar hedef klasörde"`

### Görev 6: Sıkıştırmada atlanan dosyalar uyarı olarak gösterilsin

**Files:** Modify: `Sources/Operations.swift:266-285`, `Sources/Localization.swift`. Test: `tests/integration/main.swift`

**Interfaces:**
- `runSteps` her adımda `r.code == 1` ise `r.errorSummary`'yi biriktirir; zincir başarıyla bitince boş değilse `Dialogs.info(L("Sıkıştırma uyarılarla tamamlandı"), özet)` gösterir, sonra completion. İngilizce: `"Compression finished with warnings"`.

- [ ] **Adım 1: Sınama** (arayüz değil, dayandığı veri)
```swift
// unreadable: u/ok.txt + u/gizli.txt (chmod 000), zip buildSteps → runJobSync
expect(r.code, 1, "compressWarningCode"); expect(r.ok, true, "compressWarningStillOk")
expect(r.errorSummary.contains("Permission denied"), true, "compressWarningSummary")
```
- [ ] **Adım 2:** Sınama ilk çalıştırmada geçebilir (mevcut davranışı sabitler); değişiklik arayüzde, Görev 8'de elle doğrulanır.
- [ ] **Adım 3:** Uygula. **Adım 4:** `sh build.sh` çeviri denetimi geçer.
- [ ] **Adım 5:** `git commit -m "Sıkıştırmada okunamayan dosyaları uyarıyla bildir"`

### Görev 7: RAR aracı yeniden kurulumu eskisini yenisi doğrulanmadan silmesin

**Files:** Modify: `Sources/RarTools.swift:47-63, 124-170`. Test: `tests/integration/main.swift`

**Interfaces:**
- Produces: `RarTools.version(at url: URL) -> String?` (mevcut `version` bunu `rarURL` ile çağırır); `RarTools.install(from url: URL, into dir: String = installDir) throws`.
- Kural: dosyalar `dir + ".yeni"` klasörüne kopyalanır, karantina orada kaldırılır, `version(at: <yeni>/rar)` doğrulanır; geçerse eski `dir` silinip `.yeni` yerine taşınır, `RarPath` temizlenir. Geçmezse `.yeni` silinir, eski `dir` olduğu gibi kalır, hata fırlatılır.

- [ ] **Adım 1: Sınamalar** (yalnız `build/itest/` altında)
```swift
// good: "#!/bin/sh\necho 'RAR 7.00   Copyright'" (chmod 755); bad: "#!/bin/sh\nexit 1"
try! RarTools.install(from: URL(fileURLWithPath: goodDir + "/rar"), into: inst)
expect(RarTools.version(at: URL(fileURLWithPath: inst + "/rar")), "RAR 7.00", "installGood")
expect((try? RarTools.install(from: URL(fileURLWithPath: badDir + "/rar"), into: inst)) == nil, true, "installBadThrows")
expect(RarTools.version(at: URL(fileURLWithPath: inst + "/rar")), "RAR 7.00", "installBadKeepsOld")
expect(FileManager.default.fileExists(atPath: inst + ".yeni"), false, "installBadCleansTemp")
```
- [ ] **Adım 2:** `installBadKeepsOld` FAIL (ya da `into:` tanımsız).
- [ ] **Adım 3:** Uygula. **Adım 4:** geçer.
- [ ] **Adım 5:** `git commit -m "RAR aracı kurulumu: yenisi doğrulanmadan eskisini silme"`

### Görev 8: Sürüm, derleme, kurulum, gerçek uygulamada deneme

**Files:** Modify: `Info.plist:63,65`, `RELEASE_NOTES.md` (Unreleased altına Türkçe kısa liste)

- [ ] **Adım 1:** Sürümü `1.4.4.1` / `10` yap; sürüm notunu ekle.
- [ ] **Adım 2:** `./build.sh` → Expected: birim + tümleşik sınamalar geçer, `✔ Derlendi: build/MacRAR.app`.
- [ ] **Adım 3:** MacRAR'ın kapalı olduğunu doğrula (`pgrep -x MacRAR` boş), `./build.sh install` → `✔ Kuruldu`. `codesign -dv /Applications/MacRAR.app` ad-hoc, sürüm 1.4.4.1.
- [ ] **Adım 4: Elle deneme** (computer-use, MacRAR penceresi; dosyalar `build/itest/elle/` altında):
  1. Şifresiz ZIP aç → Ekle ile dosya ekle → listede görünür. Bir dosyayı sil → kaybolur.
  2. Bozuk tar.gz → Test → "Test başarısız".
  3. `a?.txt` seç → Sil → `a1.txt`, `a2.txt` yerinde.
  4. "Wrong password notlari.txt" içeren ZIP → açılır, Buraya Çıkart şifre sormadan biter.
  5. Okunamayan dosya içeren klasörü ZIP'e sıkıştır → "Sıkıştırma uyarılarla tamamlandı".
  6. Klasörü tar.gz + "kaynakları sil" ile sıkıştır → arşiv oluşur, klasör Çöp'te.
  7. Finder sağ tık menüsünde MacRAR komutları görünür.
- [ ] **Adım 5:** `git commit -m "Sürüm 1.4.4.1"`
