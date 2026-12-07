#!/usr/bin/env python3
"""Builds a board table (src/tables/<board>.json) from a target list in the cs2-bios-settings format.

The target list is a CSV with the columns Sira, Grup, Menu, Ayar, Hedef, Degisken, Ofset, Bayt, Hedef_ham, Tur,
IFR_Ad, Not (cullewie/cs2-bios-settings, config/bios-target-2503.csv). An optional second CSV, a BIOS state dump
(data/bios-final-state.csv: Form, Prompt, VarStore, Off, Size, Value, ValueHex, Option, ...), adds the option names
it saw, so a value other than the target can show its name.

  python3 tools/build-table.py --target bios-target-2503.csv [--state bios-final-state.csv] \
      --board "ROG STRIX X870-A GAMING WIFI" --maker ASUS --versions 2503,2604 --out src/tables/x.json

The variables (name, GUID, size) are given in VARS below, per board; add a board's variables there.
"""
import argparse
import csv
import json
import re

# the UEFI variables a board's settings live in: name, GUID and size (a different size means another layout)
VARS = {
    'ROG STRIX X870-A GAMING WIFI': {
        'OCMR': {'name': 'VARSTORE_OCMR_SETTINGS_NAME', 'guid': '{A3A3B874-7636-4182-BA1E-F52C584494E3}', 'size': 10398},
        'AOD': {'name': 'AodSetupRpl', 'guid': '{5ED15DC0-EDEF-4161-9151-6014C4CC630C}', 'size': 800},
        'CBS': {'name': 'AmdSetupRPL', 'guid': '{3A997502-647A-4C82-998E-52EF9486A247}', 'size': 2016},
        'SETUP': {'name': 'Setup', 'guid': '{EC87D643-EBA4-4BB5-A1E5-3F3E36B20DA9}', 'size': 359},
        'QFAN': {'name': 'AsusQFanSetupData', 'guid': '{EC87D643-EBA4-4BB5-A1E5-3F3E36B20DA9}', 'size': 343},
    },
}

GROUPS = {'1-RAM': 'Bellek', '2-CPU': 'İşlemci', '3-Auto': 'Diğer', '4-FACEIT': 'FACEIT', '5-Sistem': 'Sistem',
          '6-Fan': 'Fan ve pompa'}

# how a row is checked: ok (must match), opt (optional: a different value is no warning), mine (personal: fan curve)
KINDS = {'Opsiyonel': 'opt', 'Fan (kisisel)': 'mine'}

# option names known from measurements (cs2-bios-settings docs), beyond the target and the state dump
EXTRA_NAMES = {
    ('AOD', '00B6'): {1: 'All Cores'},
    ('CBS', '0029'): {0: 'Disabled'},
    ('SETUP', '00F1'): {0: 'Disabled'},
    ('SETUP', '00BF'): {1: 'Enabled'},
    ('SETUP', '0090'): {0: 'Disabled'},
    ('SETUP', '0091'): {0: 'Disabled'},
}


# targets that differ from the target list: cullewie's current BIOS (2604, read 2026-12-07).
# (variable, offset) -> (raw, text). Text None: the option name is not known, the page shows "değer N".
# Names for raw values not in the state dump are inferred from the option range or AMD's usual numbering.
TARGETS = {
    ('CBS', '0029'): (0, 'Disabled'),               # Global C-state Control
    ('AOD', '009B'): (0, None),                     # PBO Limits
    ('AOD', '00B6'): (1, 'All Cores'),              # Curve Optimizer
    ('AOD', '01B2'): (1, 'Enabled'),                # DDR5 Nitro Mode (inferred: 255 Auto, 0 Disabled, 1 Enabled)
    ('CBS', '03DE'): (1, 'Enabled'),                # Latency Under Load (inferred, same numbering)
    ('OCMR', '093A'): (5, 'Level 5'),               # CPU Load-line Calibration (inferred: 0 Auto, 1-8 Level 1-8)
    ('CBS', '02DE'): (1, 'Low Current Idle'),       # Power Supply Idle Control (inferred: 0 Typical Current Idle)
}
TARGET_NOTE = 'Hedef: güncel BIOS ayarı.'


def fmt_of(row):
    name, target = row['Ayar'], row['Hedef']
    if row['Degisken'] == 'OCMR' and 'Voltage' in name and re.fullmatch(r'\d+\.\d+', target):
        return 'volt'
    if name == 'Memory Frequency':
        return 'mts'
    if '(+)' in name:
        return 'plusmhz'
    if target.endswith('MHz'):
        return 'mhz'
    if '°C' in target:
        return 'temp'
    if 'Duty Cycle' in name:
        return 'pct'
    if re.fullmatch(r'\d+', target):
        return 'num'
    return 'opt'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--target', required=True)
    ap.add_argument('--state')
    ap.add_argument('--board', required=True)
    ap.add_argument('--maker', required=True)
    ap.add_argument('--versions', required=True)
    ap.add_argument('--source', default='cullewie/cs2-bios-settings')
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    variables = VARS[a.board]
    store = {v['name']: k for k, v in variables.items()}

    seen = {}
    if a.state:
        with open(a.state, encoding='utf-8-sig', newline='') as f:
            for s in csv.DictReader(f):
                var = store.get(s['VarStore'])
                if var and s['Option'] and s['Value'].isdigit():
                    seen.setdefault((var, s['Off'].upper().zfill(4)), {})[int(s['Value'])] = s['Option']

    rows = []
    with open(a.target, encoding='utf-8-sig', newline='') as f:
        for r in csv.DictReader(f):
            off = r['Ofset'].upper().zfill(4)
            key = (r['Degisken'], off)
            if key in TARGETS:
                raw_t, text_t = TARGETS[key]
                r['Hedef_ham'], r['Hedef'] = str(raw_t), text_t or f'değer {raw_t}'
                r['Not'] = TARGET_NOTE
            fmt = fmt_of(r)
            raw = int(r['Hedef_ham'])
            names = {}
            if fmt == 'opt':
                names.update(seen.get(key, {}))
                names.update(EXTRA_NAMES.get(key, {}))
                if key not in TARGETS or TARGETS[key][1]:
                    names[raw] = r['Hedef']
            # "Auto (255) da olur": that value is fine too
            alts = {int(m): 'Auto' for m in re.findall(r'Auto \((\d+)\) da olur', r['Not'])}
            names.update({k: v for k, v in alts.items() if k not in names})
            row = {
                'group': r['Grup'], 'menu': r['Menu'], 'name': r['Ayar'], 'var': r['Degisken'], 'off': off,
                'size': int(r['Bayt']), 'target': raw, 'targetText': r['Hedef'], 'fmt': fmt,
                'check': KINDS.get(r['Tur'], 'ok'), 'note': r['Not'],
            }
            if alts:
                row['alt'] = sorted(alts)
            if names:
                row['names'] = {str(k): v for k, v in sorted(names.items())}
            rows.append(row)

    table = {
        'schemaVersion': 1,
        'board': a.board, 'maker': a.maker, 'versions': a.versions.split(','), 'source': a.source,
        'groups': {g: GROUPS[g] for g in dict.fromkeys(r['group'] for r in rows)},
        'vars': variables, 'rows': rows,
    }
    with open(a.out, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(table, f, ensure_ascii=False, indent=1)
        f.write('\n')
    print(f'{a.out}: {len(rows)} rows')


if __name__ == '__main__':
    main()
