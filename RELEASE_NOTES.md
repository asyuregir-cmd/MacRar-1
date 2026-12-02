## MacRAR 1.4.4.5 (yerel düzeltmeler)

**Düzeltmeler**
- Adında Türkçe harf (Ş, Ç, Ğ, İ, Ö, Ü) olan dosyaya çift tıklayınca hiçbir şey olmuyordu; Göz At, Finder'a sürükleme, seçileni çıkartma ve silme de bu dosyalarda çalışmıyordu. macOS komut satırına verilen adlardaki Türkçe harfleri ayrıştırdığı için 7zz dosyayı arşivde bulamıyordu. Seçilen adlar artık 7zz'ye UTF-8 liste dosyasıyla veriliyor (yazarın 1.4.4 sürümünde de vardı).
- Açılmak istenen dosya herhangi bir nedenle çıkartılamazsa artık sessiz kalınmıyor, uyarı gösteriliyor.

## MacRAR 1.4.4.4 (yerel düzeltmeler)

**Düzeltmeler** (Windows'ta oluşturulmuş, Türkçe adlı ZIP'ler)
- "Yeniden Adlandır" ve "Atla" artık dosya dosya uygulanıyor: var olan klasörün içine giriliyor, yalnız çakışan dosya "ad_1.uzantı" olarak yazılıyor ya da atlanıyor (diğer arşivlerdeki gibi). Önceden klasörün tamamı "Klasör 2" olarak çıkıyor ya da hiç çıkmıyordu.
- Yalnızca büyük-küçük harfle ayrılan iki dosya ("ÖDEV.txt" ve "ödev.txt") artık ikisi de doğru adla çıkıyor; ikincisi "_1" ekini alıyor. Önceden biri bozuk adla kalıyordu.
- Açıklamasında ZIP imzası geçen ya da sonunda fazladan bayt olan ZIP'lerde de adlar düzeltiliyor.
- Çok büyük (bozuk ya da kötü niyetli) merkez dizin değerinde arşiv belleğe okunmuyor.

## MacRAR 1.4.4.3 (yerel düzeltmeler)

**Yeni**
- Windows'ta oluşturulmuş ZIP'lerde Türkçe dosya adları artık doğru: pencerede, çıkartmada, Göz At, Aç, Finder'a sürükleme ve sağ tık komutlarında "Öğrenci Listesi Şubat.xlsx" gibi görünür ve yazılır. Önceden harfler bozuk çıkıyordu.
- Böyle bir ZIP'e aynı adlı dosya eklemek eski dosyanın yerine geçiyor (yanına ikinci bir kopya yazılmıyor).

## MacRAR 1.4.4.2 (yerel düzeltmeler)

**Düzeltmeler**
- tar.gz/xz/bz2 için geçici tar artık arşivle aynı diskteki sistem geçici klasöründe; çökme ya da zorla kapatmada arkada gizli dosya kalmıyor, sistem temizliyor.
- tar.gz içindeki gzip başlığına geçici dosyanın adı değil arşivin adı yazılıyor (yedek.tar.gz → yedek.tar).
- Adında ? veya * olan klasör çıkartılırken macOS üstverisi dışlaması liste dosyasıyla veriliyor; çok sayıda dosyada komut satırı sınırına takılmıyor.
- Şifreli başlıklı 7z, bilinen şifreyle yeniden listelendiğinde "şifreli başlık" bilgisini kaybetmiyor.

## MacRAR 1.4.4.1 (yerel düzeltmeler)

**Düzeltmeler**
- Şifresiz ZIP/7z arşivine dosya ekleme ve arşivden silme çalışmıyordu ("Break signaled"); düzeldi.
- tar.gz/xz/bz2 + "kaynak dosyaları sil": kaynaklar artık yalnız iş başarıyla bitince Çöp'e taşınıyor. Önceden iptal ya da hata durumunda hem kaynaklar hem arşiv kayboluyordu.
- Bozuk tar.gz/xz/bz2 testte "başarılı" görünüyor ve hatasız çıkartılıyordu; artık hata veriyor.
- Adında `?` veya `*` olan dosya seçilince benzer adlı başka dosyalar da siliniyor/çıkartılıyordu; artık yalnız seçilen işleniyor (RAR aracıyla yapılan işlemler hariç).
- Adında "Wrong password" geçen dosya içeren arşiv açılmıyor, sonsuz şifre sorusuna giriyordu; düzeldi.
- Sıkıştırmada okunamayan dosyalar sessizce atlanıyordu; artık uyarı gösteriliyor.
- RAR aracı yeniden kurulurken, yenisi çalışmazsa eski kurulum artık korunuyor.
- tar.gz/xz/bz2 için geçici tar sistem diski yerine arşivin klasöründe oluşturuluyor.

## MacRAR 1.4.4

**Fixes**
- "Extract Here" on a tar.gz whose entries start with `./` no longer shows a false "already exists" warning; selecting items inside such archives extracts them (#3, reported by ahmetturk, fixed by IACBI).
- Creating or adding to a RAR archive no longer silently skips files whose names differ only in Unicode normalisation (typically Turkish and other accented names): `rar` is run without `-r`, so it adds exactly the chosen items instead of matching them by name (#9, reported by ilkerdrb, analysis by remrearas).
- File Associations: unticking a type (for example DMG) now hands it back to the app that had it before, instead of leaving MacRAR as its handler.
- Application bundles (.app, .framework, .pkg bundles…) inside an archive appear as a single item with the app icon, like in Finder, instead of an expandable folder. Extraction still copies the whole bundle.
- macOS metadata in archives (`__MACOSX` folders and `._` AppleDouble files) is hidden in the window and skipped on extraction, as Archive Utility does.
- Documentation: Finder Quick Actions (GitHub edition) and app services (App Store edition) are enabled in different System Settings panes; README and SUPPORT now describe both, including the macOS 13–14 location (#6, reported by IACBI).
- `release.sh publish` attaches only this version's section of RELEASE_NOTES.md to the GitHub release (#7, reported by IACBI).

Thanks to ahmetturk, IACBI, ilkerdrb and remrearas.

## MacRAR 1.4.3

Signed with Developer ID and notarized by Apple: open the DMG, drag MacRAR to Applications, done. Or `brew install --cask mstcvk/tap/macrar`.

**Finder and first launch**
- Fixed a broken type declaration in Info.plist: CAB, ARJ, LZH, ZST, CPIO, WIM, DEB, RPM, MSI, CHM, VHD and other 7-Zip formats now show the right-click commands and appear in the File Associations dialog.
- When launched from the DMG, Downloads or the Desktop, MacRAR offers to move itself to Applications and relaunch, since the Finder menu and file associations only work from there.
- The first-launch File Associations prompt and the update alert no longer pop up on top of an open password or progress dialog.
- Old-style multi-volume sets (`name.rar` + `name.r00`…, `name.zip` + `name.z01`…) selected together are processed once.

**Other fixes**
- "Download" in the update alert fetches the DMG directly.
- Dropping a mixed selection onto an open archive adds every dropped item (archive files were silently skipped).
- Opening an unreadable file no longer closes a window you already had open.
- New Help menu: user guide, release notes, report a problem.

**Requirements:** macOS 13+ (Apple Silicon and Intel). Creating RAR archives needs RARLAB's RAR for macOS (paid, 40-day trial); everything else is free.

Also on the Mac App Store as **Easy Mac Archiver**.
