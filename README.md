# cullewie's BIOS checker

BIOS ayarlarını okur ve hedef değerlerle karşılaştırır. Yalnız okur: BIOS'a hiçbir şey yazmaz.

PowerShell'i **yönetici olarak** aç ve çalıştır:

```powershell
iwr https://raw.githubusercontent.com/cullewie/bios-checker/main/IWR.ps1 -useb | iex
```

Başlat menüsüne **cullewie's BIOS checker** eklenir.

## Desteklenen kartlar

| Anakart | BIOS | Hedefler |
|---|---|---|
| ASUS ROG STRIX X870-A GAMING WIFI | 2503, 2604 | [cs2-bios-settings](https://github.com/cullewie/cs2-bios-settings) |

Listede olmayan kartta pencere anakartı ve BIOS sürümünü gösterir; ayar listesi görünmez.

## Yeni kart tablosu

Tablolar `src/tables` klasöründedir. Hedef listesinden (cs2-bios-settings biçiminde bir CSV) üretilir:

```bash
python3 tools/build-table.py --target bios-target.csv --board "<anakart>" --maker <üretici> --versions <sürümler> --out src/tables/<ad>.json
```
