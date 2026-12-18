#!/usr/bin/env python3
"""حدود الجهاز داخل كلّ صورةٍ في assets/devices-images — يُعاد بعد إضافة أيّ صورة (اختبار device_image_fill_test يذكّر بذلك):

    /usr/bin/python3 tool/device_image_bounds.py

⇒ lib/screens/network_devices/widgets/device_image_bounds.dart (مولَّد). الخلفيّة = شفّافٌ (ألفا < 16) أو أبيض تقريباً
(كلّ قناةٍ ≥ 240)؛ تُمحى النقاط الصغيرة (فتحٌ صرفيّ ٣×٣) ثمّ يُؤخذ أصغر مستطيلٍ يحوي ما سواها، بهامش ١٫٥٪. صورةٌ بلا
خلفيّةٍ تُعرف ⇒ الصورة كلّها. «املأ المربّع بلا تشويه» (DeviceImage) يقصّ إلى هذا المستطيل ثمّ يقرّر: مربّعٌ تقريباً
⇒ يملأ المربّع، وإلّا عرض المربّع أو طوله وخلفه الصورة نفسها مضبّبة.
"""
import os, sys
from PIL import Image, ImageFilter

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
ASSETS = os.path.join(ROOT, 'assets', 'devices-images')
OUT = os.path.join(ROOT, 'lib', 'screens', 'network_devices', 'widgets', 'device_image_bounds.dart')
EXT = ('.png', '.webp', '.jpg', '.jpeg', '.gif')

def bounds(path):
    im = Image.open(path)
    im = im.convert('RGBA')
    w, h = im.size
    r, g, b, a = im.split()
    # أمامٌ = غير شفّاف وليس أبيض تقريباً
    alpha = a.point(lambda v: 255 if v >= 16 else 0)
    dark = Image.merge('RGB', (r, g, b)).point(lambda v: 255 if v < 240 else 0).convert('L').point(lambda v: 255 if v > 0 else 0)
    fg = Image.composite(dark, Image.new('L', (w, h), 0), alpha)
    fg = fg.filter(ImageFilter.MinFilter(3)).filter(ImageFilter.MaxFilter(3))
    bb = fg.getbbox()
    if not bb:
        return w, h, 0, 0, w, h
    m = int(round(0.015 * max(bb[2] - bb[0], bb[3] - bb[1])))
    return w, h, max(0, bb[0] - m), max(0, bb[1] - m), min(w, bb[2] + m), min(h, bb[3] + m)

def lit(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('$', '\\$') + '"'

rows = []
for dp, _, fs in os.walk(ASSETS):
    for f in fs:
        if not f.lower().endswith(EXT) or f.startswith('.'):
            continue
        full = os.path.join(dp, f)
        rel = os.path.relpath(full, ASSETS).replace(os.sep, '/')
        try:
            rows.append((rel, bounds(full)))
        except Exception as e:
            print('skip', rel, e, file=sys.stderr)
rows.sort()
with open(OUT, 'w', encoding='utf-8') as o:
    o.write('// ⚙️ **ملفٌّ مولَّد — لا يُحرَّر يدويّاً.** المولِّد: tool/device_image_bounds.py (أعِده بعد إضافة أيّ صورة).\n')
    o.write('//\n// لكلّ صورةٍ في assets/devices-images: [العرض، الطول، يسار، أعلى، يمين، أسفل] بالبكسل — مستطيل الجهاز داخلها بلا\n')
    o.write('// خلفيّته البيضاء أو الشفّافة. يقرؤه DeviceImage ليملأ المربّع بلا تشويه.\n')
    o.write(f'// {len(rows)} صورة.\nlibrary;\n\n')
    o.write('const Map<String, List<int>> kDeviceImageBounds = <String, List<int>>{\n')
    for rel, (w, h, l, t, r_, b) in rows:
        o.write(f'  {lit(rel)}: [{w}, {h}, {l}, {t}, {r_}, {b}],\n')
    o.write('};\n')
print(len(rows), 'images ->', os.path.relpath(OUT, ROOT))
