"""Run python tools/generate_emoji_catalog.py to refresh the offline picker.

The Unicode 18.0 emoji test data supplies RGI sequences, names and display
order. CLDR 49 supplies English search terms. Both use the Unicode License v3
in assets/emoji/LICENSE.txt. Only the generator needs a network connection.
"""

from hashlib import sha256
import json
from pathlib import Path
import re
from urllib.request import urlopen


CLDR = 'https://raw.githubusercontent.com/unicode-org/cldr-json/49.0.0/cldr-json'
OUTPUT = Path(__file__).resolve().parents[1] / 'assets/emoji/catalog.json'


def download(url, digest):
    with urlopen(url, timeout=45) as response:
        data = response.read()
    if sha256(data).hexdigest() != digest:
        raise ValueError(f'Unexpected data from {url}')
    return data.decode('utf-8')


def catalog():
    emoji = download(
        'https://www.unicode.org/Public/18.0.0/emoji/emoji-test.txt',
        '8f3735cda1f92a779d78af67cf86066bb1f07143dc22f2ac29394d9bc57ab21a',
    )
    base = download(
        f'{CLDR}/cldr-annotations-full/annotations/en/annotations.json',
        '6b6b6e0e5f211bc31cf3fa39f385d80dea6cd19ee19bbc6db9071fce3ae5d360',
    )
    derived = download(
        f'{CLDR}/cldr-annotations-derived-full/annotationsDerived/en/annotations.json',
        '7aad034f689cb6553f8d7366bfee8c4ea2818c7776907bc5118aab575223dea3',
    )
    annotations = json.loads(base)['annotations']['annotations']
    annotations.update(json.loads(derived)['annotationsDerived']['annotations'])

    entries = []
    for line in emoji.splitlines():
        if line.startswith('# group: '):
            group = line.removeprefix('# group: ')
        elif line.startswith('# subgroup: '):
            subgroup = line.removeprefix('# subgroup: ')
        elif match := re.search(r'; (?:fully-qualified|component) +# (\S+) E[\d.]+ (.+)$', line):
            value, name = match.groups()
            # CLDR omits presentation selectors. Keep them in the inserted text.
            annotation = annotations.get(value) or annotations[value.replace('\ufe0f', '')]
            keywords = ' '.join(annotation['default'])
            entries.append([value, name, group, subgroup, keywords])
    if len(entries) != 3972 or len({row[0] for row in entries}) != len(entries):
        raise ValueError('Expected 3,972 distinct Unicode 18.0 RGI emoji')
    return entries


if __name__ == '__main__':
    rows = [json.dumps(row, ensure_ascii=False, separators=(',', ':')) for row in catalog()]
    OUTPUT.write_bytes(('[\n' + ',\n'.join(rows) + '\n]\n').encode('utf-8'))
