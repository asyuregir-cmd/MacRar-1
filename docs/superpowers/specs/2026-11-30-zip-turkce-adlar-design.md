# Windows ZIP'lerinde Türkçe dosya adları — tasarım

## Amaç ve neden
Kullanıcı (okul müdür yardımcısı) MacRAR'ı çoğunlukla e-postayla gelen arşivleri açmak için kullanıyor;
arşivi **çift tıklayıp pencerede** açıyor. Veli, öğretmen ve resmi kurumlardan gelen ZIP'lerin çoğu
Windows'un yerleşik "Sıkıştırılmış klasör" aracıyla yapılıyor. Bu araç adları eski OEM kod sayfasında
(Türkçe Windows'ta **CP857**) ve UTF-8 bayrağı olmadan yazar.

Bugünkü durum (deneyle doğrulandı, 7-Zip 26.04 macOS):
- 7zz bu adlardaki ASCII dışı baytları **atıyor**: `Öğrenci Listesi Şubat.xlsx` → `renci Listesi ubat.xlsx`,
  `Resmi Yazılar/İzin Dilekçesi.docx` → `Resmi Yazlar/zin Dilekesi.docx`. Bilgi geri getirilemez.
- 7zz'nin `-mcp=857` seçeneği macOS sürümünde etkisiz.
- macOS'un Arşiv İzlencesi (ditto) de bozuyor (`ôßrenci`, `Yazçlar`).
- `/usr/bin/bsdtar --options hdrcharset=CP857` adları **doğru** çıkartıyor.

Başarı: Windows'tan gelen Türkçe adlı ZIP pencerede doğru adlarla görünür; tümünü çıkart, seçilenleri
çıkart, Göz At (Hızlı Bakış), Aç (çift tık) ve Finder'a sürükleme dosyaları doğru adlarla yazar.
Kullanıcı hiçbir ayar yapmaz.

## Hedefler
- UTF-8 bayrağı olmayan, ASCII dışı baytlı ZIP girdi adlarını CP857 (CFStringEncodings.dosTurkish) olarak çözmek.
- Penceredeki ağaç, durum satırı, çakışma sorusu, ilerleme penceresi doğru adları gösterir.
- Çıkartma yolları (tümü / seçilenler / Aç / Göz At / sürükle) bu arşivlerde bsdtar ile yapılır.
- Finder hızlı eylemleri (Buraya / Klasöre / Şuraya Çıkart) aynı yoldan geçtiği için doğru adlarla çıkartır.

## Hedef olmayanlar
- Başka kod sayfaları (Rusça CP866 vb.) için seçim arayüzü. Türkçe dışı OEM adlar Türkçe gibi çözülür;
  bugün zaten baytlar atıldığı için bu, mevcut durumdan kötü değildir.
- ZIP dışı biçimler (RAR, 7z, tar Unicode/UTF-8 adlar kullanır; sorun yok).
- Çok parçalı ZIP (`.z01`, `.zip.001`) ve kendiliğinden açılan ZIP: bu yol devreye girmez, bugünkü gibi çalışır.
- Türkçe adlı yeni ZIP oluşturma (MacRAR zaten UTF-8 yazar).

## Anti-hedefler (çalışsa bile başarısızlık sayılır)
- Doğru (UTF-8 bayraklı ya da ASCII) ZIP'lerin davranışının değişmesi.
- Bir dosyanın yanlış adla yazılması ya da başka bir dosyanın üzerine yazılması.
- bsdtar'ın parola için sonsuz döngüye girmesi (stdin boşken "Enter passphrase:" diye sonsuz yazıyor —
  denendi). bsdtar şifreli bir arşivde parolasız asla çalıştırılmamalı.
- Silme/ekleme işleminin, adları 7zz'de aynı görünen iki girdiden yanlışını etkilemesi.

## Kısıtlar ve doğrulanmış gerçekler
- bsdtar macOS'ta yerleşik: `/usr/bin/bsdtar` (libarchive 3.7.4). Ek bağımlılık yok.
- bsdtar adları NFD (ayrışık) yazar ve **seçim desenlerini NFD bekler** (NFC "Öğrenci.txt" → "Not found";
  NFD → bulundu). Klasör deseni alt öğeleri kapsar; `--exclude '._*' --exclude '__MACOSX'` çalışır.
- bsdtar desenleri glob'dur: `* ? [ ] \` adlarda kaçışlanmalı.
- bsdtar `-v` her dosya için stderr'e `x <ad>` yazar; yüzde vermez.
- bsdtar parola: `--passphrase <pw>`; ZipCrypto ve AES okur. Yanlış parola: satırda `Incorrect passphrase`,
  çıkış 1. Boş parola: "Empty passphrase is unacceptable" (asılmaz).
- bsdtar `..` ve mutlak yolları varsayılan olarak reddeder; MacRAR'ın kendi `hasUnsafePaths` denetimi
  çözülmüş adlarla aynen çalışır.
- 7zz bu arşivlerde silme ve eklemede diğer girdilerin özgün baytlarını korur; eklenen yeni girdi UTF-8
  bayraklı yazılır → aynı arşivde karışık adlar olabilir, çözme girdi başına yapılmalı.
- 7zz `d`, kendi gördüğü (baytları atılmış) adla eşleşir: "Öğrenci.txt" ve "Ğrenci.txt" ikisi de
  "renci.txt" olur, silme ikisini birden etkileyebilir.
- Uygulamanın mevcut düzeni korunur: 7zz listeleme (`l -slt`) boyut/tarih/CRC/şifre bilgisi için kalır;
  test (`t`) 7zz'de kalır (CRC denetimi adlardan bağımsız).

## Yaklaşımlar
- **A (seçilen):** ZIP'in merkez dizinini MacRAR kendisi okuyup adları ham bayttan CP857 ile çözer; diğer
  bilgiler 7zz listelemesinden gelir; çıkartma yolları bu arşivlerde bsdtar'a gider; test/silme/ekleme 7zz'de kalır.
- B: 7zz ile çıkartıp sonradan yeniden adlandırmak — 7zz harfleri attığı için yalnız Türkçe harfle ayrışan
  adlar çakışır, hangi dosyanın hangisi olduğu bilinemez. Reddedildi.
- C: MacRAR'a kendi ZIP açıcısını yazmak — şifreleme ve sıkıştırma yöntemleri sıfırdan; büyük ve riskli,
  A'ya göre kazancı yok. Reddedildi.
Kullanıcı A'yı seçti.

## Kullanıcının verdiği kararlar
- Arşivler çoğunlukla e-postadan geliyor ve pencerede açılıyor → pencere akışlarının hepsi kapsanır.
- Yaklaşım A.

## Tasarım (benim önerilerim, kullanıcıya bildirilecek)
1. **Algılama:** yalnız tek dosyalı `.zip` (ve uzantısı ne olursa olsun 7zz'nin `Type = zip` dediği arşiv) için
   merkez dizin okunur. Bir girdi şu koşullarda "eski kodlu" sayılır: genel bayrağın 11. biti (UTF-8) kapalı,
   Info-ZIP Unicode Path ek alanı (0x7075) yok, ad baytlarından en az biri ≥ 0x80. Arşivde en az bir eski
   kodlu girdi varsa arşiv "Türkçe kod sayfalı ZIP" olarak işaretlenir.
2. **Ad eşleştirme:** merkez dizindeki sıra ile 7zz `-slt` girdi sırası bire bir eşlenir (macOS üstverisi
   atlanmadan önce). Sayılar tutmazsa ya da bir girdinin 7zz adı, çözülmüş adın ASCII dışı harfleri atılmış
   hâliyle uyuşmazsa düzeltme yapılmaz, arşiv bugünkü gibi davranır (güvenli geri dönüş).
3. **Görüntü:** ağaç ve tüm metinler çözülmüş (NFC) adları kullanır. Her girdi için 7zz'nin gördüğü ad da
   saklanır (test/silme için).
4. **Çıkartma (bu arşivlerde):** bsdtar, önce hedefle aynı diskteki bir geçici klasöre
   (`itemReplacementDirectory`) çıkartır; sonra üst düzey öğeler hedefe taşınır. Üzerine yaz / yeniden adlandır /
   atla kararı bu taşımada uygulanır: üzerine yaz = dosyaları değiştir, klasörleri birleştir; yeniden adlandır =
   çakışan üst düzey öğeye `uniquePath` ile " 2" eki; atla = çakışan üst düzey öğe taşınmaz. İptal ya da hata
   olursa geçici klasör silinir, hedefe yarım dosya düşmez. Karantina, taşınan öğelere bugünkü gibi uygulanır.
   Seçim desenleri NFD'ye çevrilip glob karakterleri kaçışlanır; üstveri `--exclude` ile dışlanır.
5. **Parola:** arşivde şifreli girdi varsa bsdtar yalnız `--passphrase <şifre>` ile çalıştırılır; şifre yoksa
   önce sorulur (mevcut `needsPassword` mantığı). `Incorrect passphrase` satırı yanlış şifre sayılır ve şifre
   yeniden sorulur.
6. **İlerleme:** bsdtar `x <ad>` satırları dosya adı olarak gösterilir; çubuk dosya sayısına göre ilerler.
7. **Silme:** seçilen girdinin 7zz adı arşivde başka bir girdiyle aynıysa silme reddedilir ve nedeni söylenir;
   değilse 7zz adıyla silinir.
8. **Ekleme:** bugünkü gibi 7zz. Eklenen bir dosyanın adı, mevcut eski kodlu bir girdinin 7zz adıyla aynıysa
   ekleme reddedilir (7zz o girdinin yerine yazardı).
9. **Ayar yok:** davranış otomatiktir.
10. **bsdtar'ın açamadığı girdiler (benim kararım).** bsdtar (libarchive 3.7.4) Deflate64'ü desteklemiyor
    (denendi: `Unsupported ZIP compression method (9: deflation-64-bit)`, diğer girdileri çıkartıp 1 ile çıkıyor);
    Windows büyük dosyalarda Deflate64 kullanabiliyor. Listelemede 7zz'nin `Method` alanından bsdtar'ın
    desteklemediği yöntemli girdiler önceden belirlenir. Bu girdiler 7zz ile, kendi 7zz adlarıyla stdout'a
    (`x -so`) çıkartılıp geçici klasörde çözülmüş adla yazılır. 7zz adı arşivde tek değilse o girdi çıkartılamaz:
    diğerleri hedefe taşınır ve hangi dosyaların çıkmadığı uyarıyla söylenir. Gerekçe: kullanıcının amacı
    dosyaların gelmesi; "hiçbir şey çıkmaz" bugünkünden kötü olurdu. bsdtar'ın diğer hataları (bozuk veri vb.)
    bugünkü 7zz davranışı gibi: başarıyla çıkanlar taşınır, hata ayrıntısıyla bildirilir; yanlış şifre ayrıca
    yakalanıp şifre yeniden sorulur. "Hata olursa hedefe hiçbir şey düşmez" kuralı yalnız iptal içindir.
11. **Aynı çözülmüş adlı iki girdi (benim kararım).** Arşivde iki girdi aynı çözülmüş yola düşüyorsa (örneğin
    daha önce bu özellik yokken eklenmiş UTF-8 `Öğrenci.txt` + eski kodlu `Öğrenci.txt`), düzeltme o arşivde hiç
    uygulanmaz; arşiv bugünkü gibi 7zz ile açılır. Gerekçe: bir dosyanın sessizce diğerinin üzerine yazılması
    anti-hedef; durum nadir. **Eklemede:** eklenen dosyanın adı eski kodlu bir girdinin çözülmüş adıyla aynıysa
    bu "güncelleme" sayılır: eski girdi (7zz adı tekse) önce 7zz adıyla silinir, sonra dosya eklenir (normal
    arşivlerde aynı adlı eklemenin üzerine yazma davranışıyla aynı). 7zz adı tek değilse ekleme reddedilir.
12. **Şifre kapsamı (benim kararım).** Bugünkü davranış korunur: yalnız seçilen öğelerde şifreli girdi varsa
    şifre sorulur. Arşivde herhangi bir şifreli girdi varsa bsdtar her zaman `--passphrase` ile çalıştırılır:
    şifre biliniyorsa o, bilinmiyorsa yer tutucu bir değer (seçim şifreli girdi içermediğinden kullanılmaz).
    Böylece bsdtar hiçbir sırada parola sormaya kalkamaz. Yer tutucu yüzünden `Incorrect passphrase` gelirse
    (beklenmedik) şifre sorulur. Sınama: şifreli girdi seçimden önce ve sonra gelecek iki sıra.

## Kurucuya kalanlar
- Merkez dizin okuyucusunun yapısı (EOCD arama, ZIP64 desteği; ZIP64'te geri dönüş de kabul).
- bsdtar için RarJob/RarTool'a nasıl ekleneceği (yeni araç türü, çıktı ayrıştırma).
- Node/ArchiveEntry'de iki adın (görüntü / 7zz) nasıl taşınacağı.
- Sınamalar: tümleşik sınama düzeninde, Python ile CP857 adlı (bayraksız, FAT) ZIP üretilerek
  (`zipfile.ZipInfo._encodeFilenameFlags` yaması ile) gerçek 7zz ve bsdtar'a karşı.

## Revizyon (2026-12-01): yaklaşım B'ye geçildi

Uygulama sırasında ortaya çıktı: macOS 7zz ASCII dışı baytları **atmıyor**, her baytı U+EF00+bayt özel
karakterine çeviriyor (terminal bunları boş gösterdiği için tasarımda "atılıyor" sanıldı). Bu ad biçimi tekil ve
geri çevrilebilir: `Öğrenci.txt` → `\u{EF99}\u{EFA7}renci.txt`, `Ğrenci.txt` → `\u{EFA6}renci.txt`. 7zz
çıkartırken diske de bu adları yazıyor; Deflate64 ve şifreli girdileri sorunsuz açıyor (denendi).

B'nin reddedilme gerekçesi ("adlar çakışır") geçersiz kaldı. Kullanıcı B'yi onayladı. Yeni yol:
- Algılama ve doğru adlar aynı (merkez dizin, CP857). Eşleştirme koşulu: eski kodlu girdinin 7zz adı ==
  `sevenZipForm(ad baytları)` (bayt < 0x80 → aynı karakter, ≥ 0x80 → U+EF00+bayt).
- Çıkartma **7zz** ile, hedefle aynı diskteki geçici klasöre; sonra her öğenin adındaki U+EF80…U+EFFF dizileri
  CP857 ile çözülerek yeniden adlandırılır (`restore`), üst düzey öğeler kipe göre hedefe taşınır.
- bsdtar kullanılmaz. Tasarım maddeleri 4–6 (bsdtar), 10 (Deflate64) ve 12 (bsdtar parolası) geçersiz;
  ilerleme, şifre, joker ve karantina bugünkü 7zz yolundan gelir.
- Madde 7 (silme koruması) gereksiz: 7zz adları her zaman tekil. Silme bugünkü gibi 7zz adlarıyla.
- Madde 8 ve 11 (ekleme) geçerli: eklenen dosyanın adı eski kodlu bir girdinin doğru adıyla aynıysa
  "güncelleme" sayılır, eski girdi önce silinir. Klasörse reddedilir.
- Madde 11'in ilk yarısı (aynı doğru ada düşen iki girdi → düzeltme yok) geçerli.

## Ek (2026-12-01, 1.4.4.4): ertelenen küçükler

- Kipler artık dosya dosya (7zz -aou/-aos gibi): var olan klasöre girilir; yeniden adlandır = çakışan dosyaya
  7zz'nin verdiği "ad_1.uzantı" adı, atla = yalnız çakışan dosya taşınmaz. Yukarıdaki 4. maddedeki üst düzey
  davranışın yerine geçer.
- Yalnızca büyük-küçük harfle ayrılan adlar geçici klasörde çakışırsa ikincisi "_1" alır.
- EOCD: açıklama uzunluğu dosya sonuna denk gelen kayıt seçilir (yoksa sona en çok yaklaşan); merkez dizin 64 MB'ı
  aşarsa düzeltme yapılmaz.
- Uzun adlar sorun değil: macOS dosya sistemleri adı karakterle sayar, 7zz biçimi gerçek adla aynı karakter sayısında
  (long.zip sınaması).
- runLegacyExtract'in sonuç adımı concludeLegacyExtract'e ayrıldı ve sınandı (iptal, yanlış şifre, yarım kalma).
