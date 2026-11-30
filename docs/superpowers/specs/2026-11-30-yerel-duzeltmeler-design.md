# MacRAR yerel düzeltmeler (1.4.4.1) — kısa tasarım

## Amaç
Kullanıcının günlük kullandığı MacRAR 1.4.4'teki doğrulanmış hataları kendi kopyasında düzeltmek.
Yazarın deposu `upstream` olarak bağlı kalır; düzeltmeler `yerel-duzeltmeler` dalında ayrı kayıtlardır,
yeni sürüm çıkınca bu dal yeni sürümün üzerine taşınır.

## Yaklaşımlar
- **Seçilen:** git dalı + upstream bağlantısı. Yeni sürüme taşıma tek `git rebase`.
- Elle yama/klasör kopyası: her sürümde düzeltmeleri yeniden bulmak gerekir.
- Yazara PR: kullanıcı kendi kopyasını seçti (ileride yapılabilir).

## Kapsam
Ana hatalar:
1. Şifresiz ZIP/7z'ye ekleme/silme: şifre yoksa 7zz'ye `-p` verilmez (boş `-p` → "Break signaled", kod 255).
2. tar.gz/xz/bz2 + "kaynakları sil": `-sdel` 1. adımdan kaldırılır; kaynaklar ancak son adım başarıyla bitince silinir.
3. Boru hattında yalnız son aşamanın çıkış koduna bakılması: ilk aşama hata verirse sonuç hata sayılır.
4. `?` `*` içeren adlar joker sayılıyor: ad listesi veren 7zz çağrılarına `-spd`.
5. Şifre hatası tüm çıktıda aranıyor: yalnız dosya adı olmayan satırlarda (ERROR/uyarı satırları) aranır.

Küçükler:
6. Sıkıştırmada kod 1 (atlanan dosya) sessiz başarı → uyarı gösterilir.
7. RAR aracı yeniden kurulumu: yeni kopya geçici yerde doğrulanır, sonra eskisinin yerine konur.
8. Geçici tar sistem diski yerine arşivin hedef klasöründe oluşturulur.

Kapsam dışı: arka planda listeleme, şifrenin `ps`'te görünmesi.

## Kısıtlar
- İmza ad-hoc (Developer ID yok). Sürüm `1.4.4.1`; güncelleme denetimi açık kalır.
- Doğrulama: her hata için önce başarısız olan sınama, sonra düzeltme; mevcut birim testleri;
  sonunda `./build.sh install` ve kurulu uygulamada deneme.
