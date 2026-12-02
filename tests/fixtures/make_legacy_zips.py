"""Windows'un yerleşik ZIP aracı gibi adları CP857 ile, UTF-8 bayrağı olmadan yazan sınama ZIP'leri üretir.

Kullanım: python3 -I make_legacy_zips.py ÇIKIŞ_KLASÖRÜ 7ZZ_YOLU
"""
import os
import struct
import subprocess
import sys
import zipfile

OUT, SEVENZ = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
os.makedirs(OUT, exist_ok=True)
os.chdir(OUT)

BODY = ("satır metin\n" * 20000).encode()


def legacy_zip(fn, names, utf8=False, utf8_names=()):
    """Python zipfile ile; utf8=False ise adlar CP857, bayrak kapalı, yapan sistem FAT (Windows).
    utf8_names: aynı arşivde UTF-8 bayraklı yazılacak adlar (sonradan eklenmiş girdiler gibi).
    Not: zipfile'ın "a" (ekleme) kipi mevcut adları yeniden kodladığı için kullanılmaz."""
    orig = zipfile.ZipInfo._encodeFilenameFlags
    if not utf8:
        def enc(self):
            if self.filename in utf8_names:
                return self.filename.encode("utf-8"), self.flag_bits | 0x800
            return self.filename.encode("cp857"), self.flag_bits & ~0x800
        zipfile.ZipInfo._encodeFilenameFlags = enc
    try:
        with zipfile.ZipFile(fn, "w") as zf:
            for n in names:
                zi = zipfile.ZipInfo(n)
                zi.create_system = 0
                if n.endswith("/"):
                    zi.external_attr = 0x10
                    zf.writestr(zi, b"")
                else:
                    zf.writestr(zi, ("veri " + n).encode())
    finally:
        zipfile.ZipInfo._encodeFilenameFlags = orig


def patch_names(fn, mapping):
    """7zz ile ASCII yer tutucu adlarla yapılmış ZIP'te adları yerinde CP857 baytlarıyla değiştirir (aynı uzunluk),
    yerel başlık ve merkez dizinde UTF-8 bayrağını temizler."""
    data = bytearray(open(fn, "rb").read())
    eocd = data.rfind(b"PK\x05\x06")
    count, size, offset = struct.unpack_from("<HII", data, eocd + 10)
    p = offset
    for _ in range(count):
        assert data[p:p + 4] == b"PK\x01\x02"
        flags = struct.unpack_from("<H", data, p + 8)[0]
        nlen, elen, clen = struct.unpack_from("<HHH", data, p + 28)
        local = struct.unpack_from("<I", data, p + 42)[0]
        name = bytes(data[p + 46:p + 46 + nlen]).decode("ascii")
        if name in mapping:
            new = mapping[name].encode("cp857")
            assert len(new) == nlen, (name, mapping[name])
            data[p + 46:p + 46 + nlen] = new
            struct.pack_into("<H", data, p + 8, flags & ~0x800)
            struct.pack_into("<H", data, p + 4, (struct.unpack_from("<H", data, p + 4)[0] & 0x00FF))  # yapan sistem: FAT
            assert data[local:local + 4] == b"PK\x03\x04"
            lflags = struct.unpack_from("<H", data, local + 6)[0]
            struct.pack_into("<H", data, local + 6, lflags & ~0x800)
            data[local + 30:local + 30 + nlen] = new
        p += 46 + nlen + elen + clen
    open(fn, "wb").write(data)


def sevenz(*args):
    subprocess.run([SEVENZ, *args], check=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)


def make_file(name, body=BODY):
    with open(name, "wb") as f:
        f.write(body)


legacy_zip("win.zip", ["Öğrenci Listesi Şubat.xlsx", "Resmi Yazılar/İzin Dilekçesi.docx", "ascii.txt", "Şube/"])
legacy_zip("utf.zip", ["Öğrenci Listesi Şubat.xlsx", "Resmi Yazılar/İzin Dilekçesi.docx", "ascii.txt", "Şube/"], utf8=True)
legacy_zip("collide.zip", ["Öğrenci.txt", "Ğrenci.txt"])
legacy_zip("glob.zip", ["Ödev?.txt", "Ödev1.txt", "Ödev[a].txt"])
legacy_zip("meta.zip", ["Öğrenci.txt", "__MACOSX/._Öğrenci.txt", "._x"])
# dup.zip: eski kodlu Öğrenci.txt + sonradan eklenmiş UTF-8 bayraklı Öğrenci.txt (aynı ad, iki kodlama).
# İkinci girdi UTF-8 bayraklı yer tutucu adla yazılıp baytları aynı uzunluktaki UTF-8 "Öğrenci.txt" ile değiştirilir.
legacy_zip("dup.zip", ["Öğrenci.txt", "PPPPPPPPPPPPP"], utf8_names=("PPPPPPPPPPPPP",))
_d = open("dup.zip", "rb").read()
assert len("Öğrenci.txt".encode("utf-8")) == 13
open("dup.zip", "wb").write(_d.replace(b"PPPPPPPPPPPPP", "Öğrenci.txt".encode("utf-8")))

# mixeddir.zip: eski kodlu klasör içinde sonradan eklenmiş UTF-8 bayraklı dosya (aynı Türkçe klasör adı)
legacy_zip("mixeddir.zip", ["Resmi Yazılar/İzin Dilekçesi.docx", "Resmi Yazılar/Rapor – Ekim.docx"],
           utf8_names=("Resmi Yazılar/Rapor – Ekim.docx",))

# utfsel.zip: UTF-8 bayraklı Türkçe adlar ve başında boşluk olan ASCII ad (seçerek çıkartma/silme)
legacy_zip("utfsel.zip", [" lead.txt", "Şube Listesi.txt", "düz.txt", "Klasör/İçerik.txt"], utf8=True)
# case.zip: yalnızca büyük-küçük harfle ayrılan iki ad (Mac'in harf duyarsız diskinde çakışır)
legacy_zip("case.zip", ["ÖDEV.txt", "ödev.txt"])
# long.zip: Türkçe harfi çok, çok uzun adlar (7zz biçimi gerçek adla aynı karakter sayısında)
legacy_zip("long.zip", ["ş" * 100 + ".txt", "Klasör" + "ğ" * 90 + "/iç.txt"])
# comment.zip: açıklamasında EOCD imzası (PK\5\6) geçen Windows ZIP'i
legacy_zip("comment.zip", ["Öğrenci.txt"])
# Açıklama elle eklenir (zipfile "a" kipi adları yeniden kodlar ve sahte imzaya takılır)
_c = b"PK\x05\x06" + b"\x00" * 30
_d = bytearray(open("comment.zip", "rb").read())
assert _d[-22:-18] == b"PK\x05\x06"
struct.pack_into("<H", _d, len(_d) - 2, len(_c))
open("comment.zip", "wb").write(bytes(_d) + _c)

# Şifreli ve Deflate64 olanlar 7zz ile yapılıp adları yerinde değiştirilir
work = "_yap"
os.makedirs(work, exist_ok=True)
os.chdir(work)
for n in ["Acik.txt", "Gizli Not.txt", "Buyuk Dosya.txt", "Kucuk.txt", "Ogrenci.txt", "Grenci.txt"]:
    make_file(n)
# enc.zip: şifresiz Açık.txt önce, şifreli Gizli Not.txt sonra
sevenz("a", "-y", "-tzip", "../enc.zip", "Acik.txt")
sevenz("a", "-y", "-tzip", "-psecret", "-mem=ZipCrypto", "../enc.zip", "Gizli Not.txt")
# enc2.zip: şifreli önce
sevenz("a", "-y", "-tzip", "-psecret", "-mem=ZipCrypto", "../enc2.zip", "Gizli Not.txt")
sevenz("a", "-y", "-tzip", "../enc2.zip", "Acik.txt")
# encsel.zip: Türkçe adlı şifreli dosya (yalnız o seçilince şifre sorulmalı)
make_file("Sifreli Not.txt")
sevenz("a", "-y", "-tzip", "-psecret", "-mem=ZipCrypto", "../encsel.zip", "Sifreli Not.txt")
sevenz("a", "-y", "-tzip", "../encsel.zip", "Kucuk.txt")
sevenz("a", "-y", "-tzip", "-mm=Deflate64", "../d64.zip", "Buyuk Dosya.txt")
sevenz("a", "-y", "-tzip", "-mm=Deflate", "../d64.zip", "Kucuk.txt")
sevenz("a", "-y", "-tzip", "-mm=Deflate64", "../d64dup.zip", "Ogrenci.txt", "Grenci.txt")
os.chdir("..")
patch_names("enc.zip", {"Acik.txt": "Açık.txt"})
patch_names("enc2.zip", {"Acik.txt": "Açık.txt"})
patch_names("d64.zip", {"Buyuk Dosya.txt": "Büyük Dosya.txt", "Kucuk.txt": "Küçük.txt"})
patch_names("encsel.zip", {"Sifreli Not.txt": "Şifreli Not.txt", "Kucuk.txt": "Küçük.txt"})
patch_names("d64dup.zip", {"Ogrenci.txt": "Öğrenci.txt", "Grenci.txt": "Ğrenci.txt"})
make_file("Buyuk.icerik", BODY)
make_file("ascii.txt", b"zip degil")
