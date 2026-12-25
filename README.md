<p align="center"><img src="img/banner.webp" width="840" alt="cullewie's BIOS checker"></p>

Anakartının BIOS ayarlarını Windows'tan okur ve şu anki değerlerini tek pencerede gösterir. BIOS'a hiçbir şey yazmaz.

<p align="center"><img src="img/pencere.webp" width="760" alt="BIOS checker penceresi: ROG STRIX X870-A GAMING WIFI bellek ayarları ve değerleri"></p>

## Kurulum

PowerShell'i **yönetici olarak** aç ve çalıştır:

```powershell
iwr https://raw.githubusercontent.com/cullewie/bios-checker/main/IWR.ps1 -useb | iex
```

Pencere açılır ve Başlat menüsüne **cullewie's BIOS checker** eklenir. Bir ayara tıklayınca BIOS menüsündeki yeri görünür.

Pencere açılınca BIOS verisi ve donanım bilgisi geliştiriciye gönderilir; bilgisayar ve kullanıcı adı gizlenir. Kapatmak için `C:\ProgramData\Cullewie\no-upload` dosyasını oluştur.

## Desteklenen kartlar

| Anakart | BIOS | Ayar | Kapsam |
|---|---|---|---|
| ASUS ROG STRIX X870-A GAMING WIFI | 2503, 2604 | 89 | Bellek, işlemci, AMD CBS, FACEIT, sistem |
| MSI MAG B650 TOMAHAWK WIFI | 1.Q0 (7D75v1Q) | 42 | AMD ayarları ve MSI ayarlarının bir bölümü |
| ASUS PRIME H610M-R D4 | 3801 | 33 | Intel: bellek, işlemci, FACEIT, sistem |
| Gigabyte H410M H V3 | F6 | 43 | Intel: bellek, işlemci, FACEIT, sistem |
| MSI A520M-A PRO | 1.L1 (7C96v1L1) | 34 | AM4 (Zen 2, Zen 3): bellek, işlemci, FACEIT, sistem |
| Diğer AM5 kartları | hepsi | 35 | Yalnız AMD ayarları |

Bu kartların listede olmayan bir BIOS sürümünde, yalnız boyutu tablodakiyle aynı olan ayar değişkenleri okunur. AM5 dışındaki diğer kartlarda pencere yalnız anakartı ve BIOS sürümünü gösterir.

## Yeni kart ekleme

1. BIOS dosyasından ayar sözlüğünü çıkar (PowerShell):

   ```powershell
   Add-Type -Path .\tools\ifr\BiosIfr.cs, .\tools\ifr\EfiDec3b.cs
   [Prog]::Main(@('C:\yol\BIOS.CAP', '.\sozluk'))
   ```

2. Okunacak ayarları `tools/specs/<kart>.json` dosyasına yaz. Örnek: [`msi-a520m-a-pro.json`](tools/specs/msi-a520m-a-pro.json).
3. Tabloyu üret:

   ```bash
   python3 tools/build-ifr-table.py --spec tools/specs/<kart>.json --ifr sozluk/ifr_all.tsv --varstores sozluk/varstores.tsv --out src/tables/<kart>.json
   ```

4. `python3 tools/release.py manifest` çalıştır ve commit'le. Sonra `python3 tools/release.py pin <commit>` çalıştır ve `IWR.ps1` dosyasını commit'le.
