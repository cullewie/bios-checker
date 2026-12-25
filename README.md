<p align="center"><img src="img/banner.webp" width="900" alt="cullewie's BIOS checker"></p>

BIOS ayarlarını okur ve şu anki değerlerini gösterir. Yalnız okur: BIOS'a hiçbir şey yazmaz.

PowerShell'i **yönetici olarak** aç ve çalıştır:

```powershell
iwr https://raw.githubusercontent.com/cullewie/bios-checker/main/IWR.ps1 -useb | iex
```

Başlat menüsüne **cullewie's BIOS checker** eklenir.

## Desteklenen kartlar

| Anakart | BIOS | Ayar listesi |
|---|---|---|
| ASUS ROG STRIX X870-A GAMING WIFI | 2503, 2604 | [cs2-bios-settings](https://github.com/cullewie/cs2-bios-settings) |
| MSI MAG B650 TOMAHAWK WIFI | 1.Q0 (7D75v1Q) | BIOS dosyasının IFR'si; yalnız AMD ayarları ve tek kopyalı MSI ayarları |
| ASUS PRIME H610M-R D4 | 3801 | BIOS dosyasının IFR'si; Intel ayarları |
| Gigabyte H410M H V3 | F6 | BIOS dosyasının IFR'si; Intel ayarları |
| MSI A520M-A PRO | 1.L1 (7C96v1L1) | BIOS dosyasının IFR'si; AM4 (Zen 2/Zen 3) ayarları |
| Diğer AM5 kartları | hepsi | yalnız AMD ayarları (genel tablo) |

Listede olmayan kartta pencere anakartı ve BIOS sürümünü gösterir; ayar listesi görünmez.

## Yeni kart tablosu

Tablolar `src/tables` klasöründedir. Ayar listesinden (cs2-bios-settings biçiminde bir CSV) ve BIOS dosyasının IFR dökümünden (cs2-bios-settings `scripts/bios/BiosIfr.cs` çıktısı, `ifr_all.tsv`) üretilir. Tabloya yalnız listedeki ayarların seçenek adları girer:

```bash
python3 tools/build-table.py --list ayarlar.csv --ifr ifr_all.tsv --board "<anakart>" --maker <üretici> --versions <sürümler> --out src/tables/<ad>.json
```
