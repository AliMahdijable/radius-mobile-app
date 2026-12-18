#!/usr/bin/env python3
"""حدود الجهاز داخل كلّ صورةٍ في assets/devices-images — يُعاد بعد إضافة أيّ صورة (اختبار device_image_fill_test يذكّر بذلك):

    /usr/bin/python3 tool/device_image_bounds.py

⇒ lib/screens/network_devices/widgets/device_image_bounds.dart (مولَّد). الخلفيّة = شفّافٌ (ألفا < 16) أو أبيض تقريباً
(كلّ قناةٍ ≥ 240)؛ تُمحى النقاط الصغيرة (فتحٌ صرفيّ ٣×٣) ثمّ يُؤخذ أصغر مستطيلٍ يحوي ما سواها، بهامش ١٫٥٪. صورةٌ بلا
خلفيّةٍ تُعرف ⇒ الصورة كلّها. «املأ المربّع بلا تشويه» (DeviceImage) يقصّ إلى هذا المستطيل ثمّ يقرّر: مربّعٌ تقريباً
⇒ يملأ المربّع، وإلّا عرض المربّع أو طوله وخلفه الصورة نفسها مضبّبة.

والصورة العريضة/الطويلة يُحسب لها «مضبّبها» هنا لا بالجهاز: معدّل ألوان نافذة الغطاء (مربّع وسط المستطيل بضلع أقصر
ضلعيه — ما يظهر حين تغطّي المربّع) على شبكة ٣×٣، بمتوسّط صندوقٍ بألوانٍ مضروبةٍ بالشفافيّة (RGBa) — كما يطلبها
ImageDescriptor.raw(rgba8888). يمدّها DeviceImage على المربّع فتبدو مضبّبة، بلا طبقة تغبيشٍ حيّة (saveLayer + تمريرتا
تغبيش لكلّ صورةٍ بكلّ إطار تمرير — ثقيلةٌ على وحدات الرسم الضعيفة، ١٨ ديسمبر).
"""
import os, sys
from PIL import Image, ImageFilter

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
ASSETS = os.path.join(ROOT, 'assets', 'devices-images')
OUT = os.path.join(ROOT, 'lib', 'screens', 'network_devices', 'widgets', 'device_image_bounds.dart')
EXT = ('.png', '.webp', '.jpg', '.jpeg', '.gif')
SQ_LO, SQ_HI = 0.8, 1.25  # = DeviceImageFill.squareish — مربّعٌ تقريباً ⇒ بلا خلفيّة
K = 3  # = DeviceImageBlur.side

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
        box = (w, h, 0, 0, w, h)
    else:
        m = int(round(0.015 * max(bb[2] - bb[0], bb[3] - bb[1])))
        box = (w, h, max(0, bb[0] - m), max(0, bb[1] - m), min(w, bb[2] + m), min(h, bb[3] + m))
    return box, blur(im, *box[2:])

def blur(im, l, t, r, b):
    """K×K ألواناً مضروبةً بالشفافيّة (0xRRGGBBAA) لنافذة الغطاء، أو None للمربّع تقريباً."""
    cw, ch = r - l, b - t
    if SQ_LO <= cw / ch <= SQ_HI:
        return None
    side = min(cw, ch)
    x0, y0 = l + (cw - side) / 2, t + (ch - side) / 2
    small = im.convert('RGBa').resize((K, K), Image.Resampling.BOX, box=(x0, y0, x0 + side, y0 + side))
    return [(R << 24) | (G << 16) | (B << 8) | A for R, G, B, A in small.getdata()]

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
            box, bl = bounds(full)
            rows.append((rel, box, bl))
        except Exception as e:
            print('skip', rel, e, file=sys.stderr)
rows.sort()
with open(OUT, 'w', encoding='utf-8') as o:
    o.write('// ⚙️ **ملفٌّ مولَّد — لا يُحرَّر يدويّاً.** المولِّد: tool/device_image_bounds.py (أعِده بعد إضافة أيّ صورة).\n')
    o.write('//\n// لكلّ صورةٍ في assets/devices-images: [العرض، الطول، يسار، أعلى، يمين، أسفل] بالبكسل — مستطيل الجهاز داخلها بلا\n')
    o.write('// خلفيّته البيضاء أو الشفّافة. يقرؤه DeviceImage ليملأ المربّع بلا تشويه.\n')
    o.write(f'// {len(rows)} صورة.\nlibrary;\n\n')
    o.write('const Map<String, List<int>> kDeviceImageBounds = <String, List<int>>{\n')
    for rel, (w, h, l, t, r_, b), _ in rows:
        o.write(f'  {lit(rel)}: [{w}, {h}, {l}, {t}, {r_}, {b}],\n')
    o.write('};\n')
    blurs = [(rel, bl) for rel, _, bl in rows if bl]
    o.write('\n// خلفيّة الصورة العريضة/الطويلة: معدّل ألوان نافذة الغطاء ٣×٣ (صفّاً صفّاً)، كلّ لونٍ 0xRRGGBBAA مضروبٌ بالشفافيّة.\n')
    o.write(f'// {len(blurs)} صورة (ما ليس مربّعاً تقريباً).\n')
    o.write('const Map<String, List<int>> kDeviceImageBlur = <String, List<int>>{\n')
    for rel, bl in blurs:
        o.write(f"  {lit(rel)}: [{', '.join(f'0x{v:08X}' for v in bl)}],\n")
    o.write('};\n')
print(len(rows), 'images ->', os.path.relpath(OUT, ROOT))
