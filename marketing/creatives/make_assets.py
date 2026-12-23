#!/usr/bin/env python3
"""Render localized App Store creative assets from genuine Zoji UI captures.

Uses the existing Apple bezel and shipped Zoji illustrations. Screenshots are
referenced unchanged; all typography/composition is editable HTML/CSS.
"""
from __future__ import annotations

import argparse
import hashlib
import html
import json
from pathlib import Path
import struct
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[2]
CHROME = Path('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
BEZEL = ROOT / 'marketing/cards/assets/bezel-iphone-17-pro-max-silver.png'
ASSETS = ROOT / 'frontend/Zoji/Assets.xcassets'
ICON = ASSETS / 'AppIcon.appiconset/Zoji-AppIcon-v1.png'
PORTRAITS = [
    ASSETS / 'PetAvatars/PetAvatarToyPoodle.imageset/toy-poodle.jpg',
    ASSETS / 'PetAvatars/PetAvatarBritishShorthair.imageset/british-shorthair.jpg',
    ASSETS / 'PetAvatars/PetAvatarLovebirdYellowGreen.imageset/lovebird-yellow-green.jpg',
]
COPY = {
    'zh-Hans': {
        'brand': '爪记 Zoji',
        'header': ['把牵挂', '好好记下'],
        'header_sub': '陪伴狗狗、猫咪与小鹦鹉的每一天',
        'search': ['健康记录，照护提醒'],
        'search_sub': ['狗狗、猫咪、小鹦鹉，都能用心照顾'],
    },
    'en': {
        'brand': 'Zoji',
        'header': ['Little lives.', 'Lots of love.'],
        'header_sub': 'Everyday care for dogs, cats, and birds.',
        'search': ['Pet records & care reminders'],
        'search_sub': ['For dogs, cats, and birds. All in one place.'],
    },
}


def png_info(path):
    data = path.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError(f'Not PNG: {path}')
    w, h, depth, color = struct.unpack('>IIBB', data[16:26])
    return w, h, depth, color


def image(path, class_name='', alt=''):
    if not path.is_file():
        raise FileNotFoundError(path)
    return f'<img class="{class_name}" src="{path.as_uri()}" alt="{html.escape(alt)}">'


def device(raw, class_name):
    return f'<div class="device {class_name}">{image(raw, "screen", "Actual Zoji interface")}{image(BEZEL, "bezel", "Apple iPhone bezel")}</div>'


def document(run, locale, placement):
    c = COPY[locale]
    height = 1646 if placement == 'header' else 2560
    family = "'PingFang SC','Helvetica Neue',sans-serif" if locale == 'zh-Hans' else "-apple-system,BlinkMacSystemFont,'Helvetica Neue',sans-serif"
    brand = f'<div class="brand">{image(ICON, "app-icon")}<span>{c["brand"]}</span></div>'
    title = ''.join(f'<span>{html.escape(line)}</span>' for line in c[placement])
    if placement == 'header':
        content = f'''<div class="copy">{brand}<h1>{title}</h1><p>{c['header_sub']}</p></div>
        <div class="portraits">{''.join(image(p, f'portrait p{i}', 'Zoji pet avatar') for i, p in enumerate(PORTRAITS))}</div>'''
    else:
        raw = run / locale / 'raw'
        content = f'''<div class="copy">{brand}<h1>{title}</h1><p>{'<br>'.join(c['search_sub'])}</p>
        </div>
        {device(raw / 'dog-home.png', 'dog')}{device(raw / 'cat-reminders.png', 'cat')}{device(raw / 'bird-home.png', 'bird')}'''
    return f'''<!doctype html><html lang="{'zh-CN' if locale == 'zh-Hans' else 'en'}"><head><meta charset="utf-8"><style>
    *{{box-sizing:border-box}}html,body{{margin:0;width:3840px;height:{height}px;overflow:hidden}}
    body{{background:#F0FAF6;color:#175950;font-family:{family};-webkit-font-smoothing:antialiased}}
    .canvas{{position:relative;width:3840px;height:{height}px;overflow:hidden}}
    .copy{{position:absolute;z-index:3;left:300px}}
    .brand{{display:flex;align-items:center;gap:34px;font-size:92px;font-weight:650;letter-spacing:-2px;line-height:1.2}}
    .app-icon{{width:120px;height:120px;border-radius:27px}}
    h1{{margin:0;font-weight:650;letter-spacing:-9px;line-height:1.2}}h1 span{{display:block;white-space:nowrap}}
    p{{margin:0;color:#46736A;font-weight:400;letter-spacing:-1px}}
    .header .copy{{top:290px}}
    .header h1{{font-size:224px;margin-top:94px}}
    .header p{{font-size:61px;margin-top:77px;white-space:nowrap}}
    .portrait{{position:absolute;border-radius:50%;box-shadow:0 32px 72px #17595012;border:12px solid #F0FAF6}}
    .p0{{left:1840px;top:620px;width:730px;height:730px;z-index:2}}
    .p1{{left:2480px;top:320px;width:610px;height:610px}}
    .p2{{left:3020px;top:720px;width:550px;height:550px}}
    .header.en h1{{font-size:210px;letter-spacing:-9px}}
    .header.en p{{font-size:60px;letter-spacing:-1.5px}}
    .search .copy{{top:130px;left:300px}}
    .search h1{{font-size:174px;margin-top:60px;letter-spacing:-6px}}
    .search p{{font-size:66px;line-height:1.5;margin-top:35px}}
    .device{{position:absolute;filter:drop-shadow(0 35px 40px #17595020)}}
    .dog{{left:500px;top:740px;width:850px;height:1734.694px;z-index:3}}
    .cat{{left:1510px;top:820px;width:810px;height:1653.061px;z-index:2}}
    .bird{{left:2480px;top:900px;width:770px;height:1571.429px;z-index:1}}
    .screen{{position:absolute;left:5.102%;top:2.200%;width:89.796%;height:95.600%;border-radius:8.6% / 4.2%;object-fit:cover}}
    .bezel{{position:absolute;inset:0;width:100%;height:100%}}
    .search.en h1{{font-size:163px;letter-spacing:-4px;line-height:1.25}}
    .search.en p{{font-size:61px;letter-spacing:-1.7px}}
    </style></head><body><main class="canvas {placement} {locale}">{content}</main></body></html>'''


def render(page, output, width, height):
    command = [str(CHROME), '--headless', '--disable-gpu', '--hide-scrollbars',
        '--force-device-scale-factor=1', '--allow-file-access-from-files',
        '--no-first-run', '--no-default-browser-check', '--disable-background-networking',
        '--virtual-time-budget=2500', f'--window-size={width},{height}',
        f'--screenshot={output}', page.as_uri()]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode or not output.exists():
        raise RuntimeError(result.stderr[-2000:])
    info = png_info(output)
    if info[:2] != (width, height) or info[3] != 2:
        raise ValueError(f'Expected opaque RGB {width}x{height}, got {info}: {output}')


def review_html(run):
    sections = []
    for locale in COPY:
        rows = []
        for placement in ['header', 'search']:
            filename = f'{locale}/zoji-{placement}-{locale}.png'
            rows.append(f'<figure><img src="{filename}"><figcaption>{placement} / {locale}</figcaption></figure>')
        sections.append(f'<section><h2>{locale}</h2>{"".join(rows)}</section>')
    return '''<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><style>
    *{box-sizing:border-box}body{margin:0;padding:36px;background:#e3eee8;color:#175950;font:16px -apple-system,sans-serif}
    h1{margin:0 0 10px;font-size:30px}p{margin:0 0 24px;color:#46736a}h2{font-size:17px}
    main{display:grid;grid-template-columns:1fr 1fr;gap:30px}figure{margin:0 0 28px}img{width:100%;display:block;box-shadow:0 10px 25px #17595016}
    figcaption{font-size:14px;padding:12px 0}a{color:inherit}@media(max-width:800px){main{grid-template-columns:1fr}body{padding:18px}}
    </style></head><body><h1>Zoji · App Store creative assets</h1><p>Header 3840 × 1646 / Search 3840 × 2560 · 9:41 · 100% battery · Localized real UI</p><main>''' + ''.join(sections) + '</main></body></html>'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--date', required=True)
    args = parser.parse_args()
    run = ROOT / 'marketing/screenshots' / args.date / 'creative'
    manifest = {'date': args.date, 'status_bar': {'time': '9:41', 'battery': 100, 'charging': False, 'cellular': 'full', 'wifi': 'full'},
                'capture_data': 'Fictional, in-memory Debug marketing fixture', 'assets': [], 'sources': []}
    for locale in COPY:
        for raw in sorted((run / locale / 'raw').glob('*.png')):
            if png_info(raw)[:2] != (1320, 2868):
                raise ValueError(f'Wrong raw capture size: {raw}')
            manifest['sources'].append({'file': str(raw.relative_to(run)), 'sha256': hashlib.sha256(raw.read_bytes()).hexdigest()})
        for placement, height in [('header', 1646), ('search', 2560)]:
            page = run / locale / f'zoji-{placement}.html'
            page.write_text(document(run, locale, placement))
            output = run / locale / f'zoji-{placement}-{locale}.png'
            render(page, output, 3840, height)
            manifest['assets'].append({'file': str(output.relative_to(run)), 'width': 3840, 'height': height,
                'opaque': True, 'sha256': hashlib.sha256(output.read_bytes()).hexdigest()})
            print(output)
    upload = run / 'upload'
    upload.mkdir(exist_ok=True)
    for item in manifest['assets']:
        shutil.copy2(run / item['file'], upload / Path(item['file']).name)
    (run / 'manifest.json').write_text(json.dumps(manifest, indent=2, ensure_ascii=False))
    review = run / 'review.html'
    review.write_text(review_html(run))
    render(review, run / 'review.png', 1600, 1260)
    with zipfile.ZipFile(run / 'zoji-app-store-creative-assets.zip', 'w', zipfile.ZIP_DEFLATED) as archive:
        for item in manifest['assets']:
            archive.write(run / item['file'], item['file'])
        archive.write(run / 'manifest.json', 'manifest.json')
    print('Verified 4 opaque RGB assets; raw captures unchanged.')
    print(review)


if __name__ == '__main__':
    main()
