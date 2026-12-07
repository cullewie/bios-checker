#!/usr/bin/env python3
"""Builds a board table (src/tables/<board>.json): which settings the checker reads, where they are, and the names of
their options. The page shows each setting's current value; there are no target values.

Inputs:
  --list   the settings to show, a CSV in the cs2-bios-settings format (config/bios-target-2503.csv). Only the columns
           Grup, Menu, Ayar, Degisken, Ofset, Bayt and Hedef (to tell the value format) are used.
  --ifr    the option names, a TSV from the BIOS file's IFR (BiosIfr.cs output, ifr_all.tsv: Prompt, VarStore,
           OffsetHex, Options). Only the options of the listed settings go into the table.
  --state  optional, a BIOS state dump (data/bios-final-state.csv): names it saw, for settings the IFR lacks.

  python3 tools/build-table.py --list bios-target-2503.csv --ifr ifr_all.tsv [--state bios-final-state.csv] \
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
          '6-CBS': 'AMD CBS'}
SKIP_GROUPS = {'6-Fan'}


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


def option_names(text):
    """'255=Auto*; 0=Disable; 5=Level 5:Recommended for OC' -> {255: 'Auto', 0: 'Disable', 5: 'Level 5'}"""
    out = {}
    for part in text.split('; '):
        k, _, v = part.partition('=')
        if not k.strip().isdigit():
            return {}
        v = re.sub(r'[*~]+$', '', v.strip()).split(':')[0].strip()
        out[int(k)] = v
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--list', required=True)
    ap.add_argument('--ifr', required=True)
    ap.add_argument('--state')
    ap.add_argument('--extra', action='append', default=[], help='a spec file (tools/specs) whose rows are added')
    ap.add_argument('--board', required=True)
    ap.add_argument('--maker', required=True)
    ap.add_argument('--versions', required=True)
    ap.add_argument('--source', default='cullewie/cs2-bios-settings')
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    variables = VARS[a.board]
    store = {v['name']: k for k, v in variables.items()}

    # IFR: (var, offset) -> [(prompt, names)]; one offset can show up in several forms (and, in loosely parsed
    # modules, with wrong strings), so the prompt that matches the listed setting wins
    ifr = {}
    with open(a.ifr, encoding='utf-8', errors='replace', newline='') as f:
        for q in csv.DictReader(f, delimiter='\t'):
            var = store.get(q['VarStore'])
            if var and q['OffsetHex'] and q['Options']:
                names = option_names(q['Options'])
                if names:
                    ifr.setdefault((var, q['OffsetHex'].upper().zfill(4)), []).append((q['Prompt'], names))

    seen = {}
    if a.state:
        with open(a.state, encoding='utf-8-sig', newline='') as f:
            for s in csv.DictReader(f):
                var = store.get(s['VarStore'])
                if var and s['Option'] and s['Value'].isdigit():
                    seen.setdefault((var, s['Off'].upper().zfill(4)), {})[int(s['Value'])] = s['Option']

    rows, nameless = [], []
    with open(a.list, encoding='utf-8-sig', newline='') as f:
        for r in csv.DictReader(f):
            if r['Grup'] in SKIP_GROUPS:
                continue
            off = r['Ofset'].upper().zfill(4)
            key = (r['Degisken'], off)
            fmt = fmt_of(r)
            prompt = re.sub(r' \(Ai Tweaker\)$', '', r['Ayar'])
            found = [n for p, n in ifr.get(key, []) if p == prompt]
            names = found[0] if found else seen.get(key, {})
            if fmt == 'opt' and not found:
                nameless.append(f"{r['Degisken']}@{off} {r['Ayar']}")
            row = {'group': r['Grup'], 'menu': r['Menu'], 'name': r['Ayar'], 'var': r['Degisken'], 'off': off,
                   'size': int(r['Bayt']), 'fmt': 'opt' if found else fmt}
            if names:
                row['names'] = {str(k): v for k, v in sorted(names.items())}
            rows.append(row)

    # extra rows from spec files, named by the IFR; a setting already listed is not added twice
    have = {(r['var'], r['off']) for r in rows}
    for path in a.extra:
        for s in json.load(open(path, encoding='utf-8'))['rows']:
            key = (s['var'], s['off'].upper().zfill(4))
            if key in have:
                continue
            found = [(p, n) for p, n in ifr.get(key, []) if p.strip() == s['prompt']]
            if not found:
                raise SystemExit(f"{key} '{s['prompt']}' is not in the IFR")
            row = {'group': s['group'], 'menu': s.get('menu', 'Advanced > AMD CBS'), 'name': s.get('name', s['prompt']),
                   'var': key[0], 'off': key[1], 'size': 1, 'fmt': 'opt',
                   'names': {str(k): v for k, v in sorted(found[0][1].items())}}
            rows.append(row)
            have.add(key)

    table = {
        'schemaVersion': 2,
        'board': a.board, 'maker': a.maker, 'versions': a.versions.split(','), 'source': a.source,
        'groups': {g: GROUPS[g] for g in dict.fromkeys(r['group'] for r in rows)},
        'vars': variables, 'rows': rows,
    }
    with open(a.out, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(table, f, ensure_ascii=False, indent=1)
        f.write('\n')
    print(f'{a.out}: {len(rows)} rows')
    for n in nameless:
        print('no IFR option names:', n)


if __name__ == '__main__':
    main()
