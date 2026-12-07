"""Render the existing TrailPixelArt companion as opaque Apple app icons."""
import json
from pathlib import Path
import re
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'native/iOS/TrailMapView.swift').read_text()
rows = re.findall(r'"([.gtDlw]+)"', source.split('static let buddy = [', 1)[1].split(']', 1)[0])
palette = {key: tuple(round(v * 255) for v in rgb) for key, rgb in {
    'g': (.43, .70, .40), 't': (.12, .69, .72),
    'D': (.08, .32, .30), 'l': (.49, .82, .73), 'w': (1, 1, 1),
}.items()}
image = Image.new('RGB', (1024, 1024), '#f2f3e9')
draw = ImageDraw.Draw(image)
unit, origin = 42, 176
for y, row in enumerate(rows):
    for x, pixel in enumerate(row):
        if pixel in palette:
            left, top = origin + x * unit, origin + y * unit
            draw.rectangle((left, top, left + unit - 1, top + unit - 1), fill=palette[pixel])

for platform in ('iOS', 'Watch'):
    catalog = ROOT / 'native' / platform / 'Assets.xcassets'
    target = catalog / 'AppIcon.appiconset'
    target.mkdir(parents=True, exist_ok=True)
    (catalog / 'Contents.json').write_text(json.dumps({'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')
    if platform == 'iOS':
        entries = [{'filename': 'AppIcon.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}]
        image.save(target / 'AppIcon.png')
    else:
        entries = []
        slots = [('24x24', '2x', 'notificationCenter', '38mm'), ('27.5x27.5', '2x', 'notificationCenter', '42mm'),
                 ('29x29', '2x', 'companionSettings', None), ('29x29', '3x', 'companionSettings', None),
                 ('40x40', '2x', 'appLauncher', '38mm'), ('44x44', '2x', 'appLauncher', '40mm'),
                 ('46x46', '2x', 'appLauncher', '41mm'), ('50x50', '2x', 'appLauncher', '44mm'),
                 ('51x51', '2x', 'appLauncher', '45mm'), ('54x54', '2x', 'appLauncher', '49mm'),
                 ('86x86', '2x', 'quickLook', '38mm'), ('98x98', '2x', 'quickLook', '42mm'),
                 ('108x108', '2x', 'quickLook', '44mm'), ('117x117', '2x', 'quickLook', '45mm'),
                 ('129x129', '2x', 'quickLook', '49mm')]
        for size, scale, role, subtype in slots:
            pixels = round(float(size.split('x')[0]) * int(scale[0]))
            filename = f'AppIcon-{pixels}.png'
            image.resize((pixels, pixels), Image.Resampling.NEAREST).save(target / filename)
            entry = dict(filename=filename, idiom='watch', size=size, scale=scale, role=role)
            if subtype:
                entry['subtype'] = subtype
            entries.append(entry)
        image.save(target / 'AppIcon.png')
        entries.append(dict(filename='AppIcon.png', idiom='watch-marketing', size='1024x1024', scale='1x'))
    (target / 'Contents.json').write_text(json.dumps({'images': entries, 'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n')
