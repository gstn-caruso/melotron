#!/usr/bin/env python3
"""Build the complete selector registry from pinned ISO codes and local labels."""
import hashlib
import json
import pathlib
import sys

ISO_HASH = 'f01b812b57fba9f31ff621bf33e7c7570a01964dbeb5be2167e94decf538c89f'
# Factual common names for ISO elements that have no Natural Earth shape.
MISSING_LABELS = {
    'BV': ('Isla Bouvet', 'Bouvet Island'),
    'CC': ('Islas Cocos (Keeling)', 'Cocos (Keeling) Islands'),
    'CV': ('Cabo Verde', 'Cabo Verde'),
    'CX': ('Isla de Navidad', 'Christmas Island'),
    'GF': ('Guayana Francesa', 'French Guiana'),
    'HM': ('Islas Heard y McDonald', 'Heard Island and McDonald Islands'),
    'MS': ('Montserrat', 'Montserrat'),
    'NF': ('Isla Norfolk', 'Norfolk Island'),
    'RE': ('Reunión', 'Réunion'),
    'SJ': ('Svalbard y Jan Mayen', 'Svalbard and Jan Mayen'),
    'UM': ('Islas menores alejadas de Estados Unidos', 'United States Minor Outlying Islands'),
    'YT': ('Mayotte', 'Mayotte'),
}


def build(iso_path, world_path):
    raw = pathlib.Path(iso_path).read_bytes()
    if hashlib.sha256(raw).hexdigest() != ISO_HASH:
        raise ValueError('Unexpected ISO codes source hash')
    codes = {row['alpha_2'] for row in json.loads(raw)['3166-1']}
    if len(codes) != 249:
        raise ValueError('Incomplete ISO 3166-1 registry')
    world = {row['code']: row for row in json.loads(pathlib.Path(world_path).read_text()) if row['code']}
    result = []
    for code in sorted(codes | {'XK'}):
        if code in world:
            es, en = world[code]['es'], world[code]['en']
        else:
            es, en = MISSING_LABELS[code]
        result.append({'code': code, 'es': es, 'en': en})
    return result


if __name__ == '__main__':
    iso, world, destination = sys.argv[1:]
    pathlib.Path(destination).write_text(json.dumps(build(iso, world), ensure_ascii=False, separators=(',', ':')) + '\n', encoding='utf-8')
