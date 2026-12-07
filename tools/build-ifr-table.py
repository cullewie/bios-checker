#!/usr/bin/env python3
"""Builds a board table (src/tables/<board>.json) from a spec and the IFR of the board's BIOS file.

The spec (tools/specs/<board>.json) lists the settings to read: group, UEFI variable (as an alias defined in the spec's
"vars": variable name and GUID), offset, and optionally the shown name and value format. The IFR (BiosIfr.cs output
from cs2-bios-settings scripts/bios: ifr_all.tsv and varstores.tsv) gives each setting's size and option names, and
each variable's size. Only the listed settings go into the table, not the IFR.

  python3 tools/build-ifr-table.py --spec tools/specs/x.json --ifr out/ifr_all.tsv --varstores out/varstores.tsv \\
      --out src/tables/x.json

A listed setting the IFR does not have (wrong offset or prompt) stops the build.
"""
import argparse
import csv
import json
import os
import re
import sys

GROUPS = {'1-RAM': 'Bellek', '2-CPU': 'İşlemci', '3-Auto': 'Diğer', '4-FACEIT': 'FACEIT', '5-Sistem': 'Sistem',
          '6-CBS': 'AMD CBS'}


def option_names(text):
    """'255=Auto*; 0=Disable; 5=Level 5:Recommended for OC' -> {255: 'Auto', 0: 'Disable', 5: 'Level 5'}"""
    out = {}
    for part in text.split('; '):
        k, _, v = part.partition('=')
        if not k.strip().isdigit():
            return {}
        out[int(k)] = re.sub(r'[*~]+$', '', v.strip()).split(':')[0].strip()
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--spec', required=True)
    ap.add_argument('--ifr', required=True)
    ap.add_argument('--varstores', required=True)
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    spec = json.load(open(a.spec, encoding='utf-8'))
    # "include": other spec files (same folder) whose rows are added; a setting already listed is not added twice
    for inc in spec.get('include', []):
        extra = json.load(open(os.path.join(os.path.dirname(a.spec), inc), encoding='utf-8'))
        have = {(r['var'], r['off'].upper()) for r in spec['rows']}
        spec['rows'] += [r for r in extra['rows'] if (r['var'], r['off'].upper()) not in have]

    # (name, GUID) -> sizes; a BIOS can declare one variable with several sizes (one per CPU family form)
    sizes = {}
    with open(a.varstores, encoding='utf-8', newline='') as f:
        for v in csv.DictReader(f, delimiter='\t'):
            sizes.setdefault((v['Name'], v['Guid'].strip('{}').upper()), []).append(int(v['Size']))
    variables = {}
    blobs = {}
    for alias, v in spec['vars'].items():
        guid = v['guid'].strip('{}').upper()
        if (v['name'], guid) not in sizes:
            sys.exit(f"variable {v['name']} {guid} is not in the IFR")
        # "size": the variable's size in NVRAM, when the IFR declares it with more than one size
        size = v.get('size', sizes[(v['name'], guid)][-1])
        if size not in sizes[(v['name'], guid)]:
            sys.exit(f"variable {v['name']} {guid}: size {size} is not in the IFR ({sizes[(v['name'], guid)]})")
        variables[alias] = {'name': v['name'], 'guid': '{' + guid + '}', 'size': size}
        # "blob": only the IFR of the driver whose path contains this text (for example the CBS form of one CPU family)
        if v.get('blob'):
            blobs[alias] = v['blob']
    store = {v['name']: k for k, v in variables.items()}

    # (alias, offset) -> [(prompt, form path, size, names)]
    ifr = {}
    with open(a.ifr, encoding='utf-8', errors='replace', newline='') as f:
        for q in csv.DictReader(f, delimiter='\t'):
            alias = store.get(q['VarStore'])
            if alias and q['OffsetHex'] and blobs.get(alias, '') in q['Blob']:
                ifr.setdefault((alias, q['OffsetHex'].upper()), []).append(
                    (q['Prompt'].strip(), f"{q['Parent']} > {q['Form']}".strip(' >'), int(q['Size'] or 0),
                     option_names(q['Options']) if q['Options'] else {}))

    rows = []
    for s in spec['rows']:
        off = s['off'].upper().zfill(4)
        found = [x for x in ifr.get((s['var'], off), []) if x[0] == s['prompt']]
        if not found:
            sys.exit(f"{s['var']}@{off} '{s['prompt']}' is not in the IFR")
        prompt, menu, size, names = max(found, key=lambda x: len(x[3]))
        row = {'group': s['group'], 'menu': s.get('menu', menu), 'name': s.get('name', prompt), 'var': s['var'],
               'off': off, 'size': size, 'fmt': 'opt' if names else s.get('fmt', 'num')}
        if names:
            row['names'] = {str(k): v for k, v in sorted(names.items())}
        rows.append(row)

    table = {
        'schemaVersion': 2,
        'board': spec['board'], 'aliases': spec.get('aliases', []), 'maker': spec['maker'],
        'versions': spec['versions'], 'source': spec['source'],
        'groups': {g: GROUPS[g] for g in dict.fromkeys(r['group'] for r in rows)},
        'vars': variables, 'rows': rows,
    }
    if spec.get('generic'):
        # a table for any board: the variables are read whatever their size
        table['generic'] = True
        for v in variables.values():
            v['size'] = 0
    with open(a.out, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(table, f, ensure_ascii=False, indent=1)
        f.write('\n')
    print(f'{a.out}: {len(rows)} rows')


if __name__ == '__main__':
    main()
