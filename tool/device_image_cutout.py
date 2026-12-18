#!/usr/bin/env python3
"""خلفيّة صورة الجهاز البيضاء/الفاتحة ⇒ شفّافة (المتّصلة بحافّة الصورة وحدها) — لا مربّعٌ أبيض بالوضع الداكن.

    /usr/bin/python3 tool/device_image_cutout.py <مسار داخل assets/devices-images> [...]
    /usr/bin/python3 tool/device_image_cutout.py --check      # ما بقي بخلفيّةٍ فاتحةٍ أو ملوّنةٍ معتمة
    /usr/bin/python3 tool/device_image_cutout.py --composite <مسار>  # صورة تسويقيّة (وهج/أيقونات/شارة) ⇒ الجهاز وحده

ثمّ: /usr/bin/python3 tool/device_image_bounds.py — وصورةٌ كانت JPG تصير WebP بالاسم نفسه (JPG بلا شفافيّة): حدّث مراجعها.

الطريقة (١٨ ديسمبر، طلب المالك «اي ويها»): ملءٌ من حافّة الصورة عبر بكسلاتٍ فاتحةٍ قليلة التشبّع يتبع التدرّج (فرقٌ ≤ delta
بين الجار وجاره)، ولا يعبر حافّةً حادّة (تباينٌ محلّيّ ≥ edge، موسَّعٌ بكسلاً). ثمّ تُمحى الجزر الصغيرة، وحافّة الجهاز
ناعمة (شفافيّةٌ من بُعد اللون عن الخلفيّة المحلّيّة وفكّ المزج). اختيار الطريقة لكلّ صورة (`auto`):
- حافّةٌ بيضاء صافية (≥ 90%) أو ملءٌ عاديٌّ يأكل أكثر من الصارم بـ ≥ 3% من الصورة (تسرّبٌ إلى جسمٍ أبيض) ⇒ الصارم
  (أبيض صافٍ وحده: الجهاز الأبيض يبقى)؛
- وإلّا العاديّ بسقف سطوع = أفتح بكسل على الحافّة (جهازٌ أبيض على خلفيّةٍ متدرّجة أفتح منها فلا يُؤكل).
روجعت النتائج كلّها بالعين على خلفيّةٍ داكنة وأرجوانيّة. صور C-Data التسويقيّة (وهجٌ سماويّ وأيقونات وشارة الطراز)
⇒ `--composite`: الجهاز وحده (`extract`). وتُترك: صورة مشهد، ووحدتا «عصا» فضّيّتان على وهج (انظر الاختبار).
"""
import io, os, sys, json
from collections import deque
from PIL import Image, ImageFilter, ImageChops

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
ASSETS = os.path.join(ROOT, 'assets', 'devices-images')
EXT = ('.png', '.webp', '.jpg', '.jpeg', '.gif')


def cutout(im, delta=6, light=200, sat=40, edge=14, band=2, cap='auto', defringe=0):
    im = im.convert('RGBA')
    w, h = im.size
    px = im.load()
    if cap == 'auto':
        ring = [px[x, y] for x in range(w) for y in (0, h - 1)] + [px[x, y] for y in range(h) for x in (0, w - 1)]
        lum = sorted(min(c[:3]) for c in ring if c[3] >= 200)
        cap = lum[int(len(lum) * 0.99)] + 2 if lum else None
    L = im.convert('RGB').convert('L')
    contrast = ImageChops.subtract(L.filter(ImageFilter.MaxFilter(3)), L.filter(ImageFilter.MinFilter(3)))
    barrier = contrast.point(lambda v: 255 if v >= edge else 0).filter(ImageFilter.MaxFilter(3)).load()
    bg = bytearray(w * h)

    def cand(x, y):
        r, g, b, a = px[x, y]
        if a < 16:
            return True
        if a < 200 or barrier[x, y]:
            return False
        lo, hi = min(r, g, b), max(r, g, b)
        return lo >= light and hi - lo <= sat and (cap is None or lo <= cap)

    dq = deque()
    for x in range(w):
        for y in (0, h - 1):
            if not bg[y * w + x] and cand(x, y):
                bg[y * w + x] = 1
                dq.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            if not bg[y * w + x] and cand(x, y):
                bg[y * w + x] = 1
                dq.append((x, y))
    while dq:
        x, y = dq.popleft()
        c = px[x, y]
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < w and 0 <= ny < h and not bg[ny * w + nx] and cand(nx, ny):
                d = px[nx, ny]
                if c[3] < 16 or d[3] < 16 or (abs(d[0] - c[0]) <= delta and abs(d[1] - c[1]) <= delta and abs(d[2] - c[2]) <= delta):
                    bg[ny * w + nx] = 1
                    dq.append((nx, ny))

    # despeckle: small opaque islands surrounded by background
    seen = bytearray(w * h)
    min_area = max(12, int(0.0005 * w * h))
    for sy in range(h):
        for sx in range(w):
            i0 = sy * w + sx
            if bg[i0] or seen[i0]:
                continue
            comp = [i0]
            seen[i0] = 1
            k = 0
            while k < len(comp):
                i = comp[k]
                k += 1
                x, y = i % w, i // w
                for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                    if 0 <= nx < w and 0 <= ny < h:
                        j = ny * w + nx
                        if not bg[j] and not seen[j]:
                            seen[j] = 1
                            comp.append(j)
            if len(comp) <= min_area:
                for i in comp:
                    bg[i] = 1

    out = im.copy()
    op = out.load()
    removed = 0
    for y in range(h):
        for x in range(w):
            if bg[y * w + x]:
                op[x, y] = (0, 0, 0, 0)
                removed += 1
    # soft edge: pixels within `band` of the background get alpha from their distance to the local background colour
    for y in range(h):
        for x in range(w):
            if bg[y * w + x]:
                continue
            acc = [0, 0, 0]
            n = 0
            for yy in range(max(0, y - band), min(h, y + band + 1)):
                for xx in range(max(0, x - band), min(w, x + band + 1)):
                    if bg[yy * w + xx]:
                        c = px[xx, yy]
                        if c[3] >= 16:
                            acc[0] += c[0]; acc[1] += c[1]; acc[2] += c[2]; n += 1
            if not n:
                continue
            bgc = (acc[0] / n, acc[1] / n, acc[2] / n)
            r, g, b, a = px[x, y]
            diff = max(abs(r - bgc[0]), abs(g - bgc[1]), abs(b - bgc[2]))
            al = min(1.0, max(0.0, (diff - 4) / 36))
            if al >= 1:
                continue
            if al <= 0.02:
                op[x, y] = (0, 0, 0, 0)
                continue
            un = [min(255, max(0, round(bgc[i] + ((r, g, b)[i] - bgc[i]) / al))) for i in range(3)]
            op[x, y] = (un[0], un[1], un[2], round(a * al))
    if defringe:
        for _ in range(defringe):
            kill = []
            for y in range(h):
                for x in range(w):
                    r, g, b, a = op[x, y]
                    if a == 0 or min(r, g, b) < 225 or max(r, g, b) - min(r, g, b) > 24:
                        continue
                    t = 0
                    for yy in (y - 1, y, y + 1):
                        for xx in (x - 1, x, x + 1):
                            if (xx, yy) != (x, y) and (not (0 <= xx < w and 0 <= yy < h) or op[xx, yy][3] == 0):
                                t += 1
                    if t >= 5:
                        kill.append((x, y))
            for x, y in kill:
                op[x, y] = (0, 0, 0, 0)
    return out, removed / (w * h)


STRICT = dict(delta=1, light=250, sat=8, edge=5, band=5, defringe=2)


def ring_pure_white(im):
    im = im.convert('RGBA'); w, h = im.size; px = im.load()
    ring = [px[x, y] for x in range(w) for y in (0, h - 1)] + [px[x, y] for y in range(h) for x in (0, w - 1)]
    op = [c for c in ring if c[3] >= 200]
    return sum(1 for c in op if min(c[:3]) >= 250 and max(c[:3]) - min(c[:3]) <= 6) / max(1, len(op))


def auto(im):
    """Pick strict or default. Strict (pure white only) when the ring is pure white, or when the default fill removes
    clearly more than strict on a mostly-white ring (it leaked into a white device body). Else gradient-aware default."""
    pw = ring_pure_white(im)
    d_out, d_frac = cutout(im)
    if pw < 0.6:
        return d_out, d_frac, 'default', pw
    s_out, s_frac = cutout(im, **STRICT)
    if pw >= 0.9 or d_frac - s_frac >= 0.03:
        return s_out, s_frac, 'strict', pw
    return d_out, d_frac, 'default', pw


def device_box(im, close=5):
    """مستطيل أكبر كتلةٍ «جهاز» متّصلة (داكنة ≤ 110 أو بنفسجيّة، لا شارةٌ برتقاليّة) بعد إغلاقٍ صرفيّ."""
    rgb = im.convert('RGB'); w, h = rgb.size; px = rgb.load()
    m = Image.new('L', (w, h), 0); mp = m.load()
    for y in range(h):
        for x in range(w):
            r, g, b = px[x, y]
            lo, hi = min(r, g, b), max(r, g, b)
            lum = 0.299 * r + 0.587 * g + 0.114 * b
            orange = r > 200 and g < 170 and b < 120
            purple = b - g >= 40 and r >= g - 10
            if (lum <= 110 or purple) and not orange:
                mp[x, y] = 255
    m = m.filter(ImageFilter.MaxFilter(close)).filter(ImageFilter.MinFilter(close))
    mp = m.load(); seen = bytearray(w * h); best = None
    for sy in range(h):
        for sx in range(w):
            if mp[sx, sy] == 0 or seen[sy * w + sx]:
                continue
            q = deque([(sx, sy)]); seen[sy * w + sx] = 1; n = 0; x0 = x1 = sx; y0 = y1 = sy
            while q:
                x, y = q.popleft(); n += 1
                x0, x1, y0, y1 = min(x0, x), max(x1, x), min(y0, y), max(y1, y)
                for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                    if 0 <= nx < w and 0 <= ny < h and mp[nx, ny] and not seen[ny * w + nx]:
                        seen[ny * w + nx] = 1; q.append((nx, ny))
            if best is None or n > best[0]:
                best = (n, (x0, y0, x1 + 1, y1 + 1))
    return best[1] if best else None


def extract(im):
    """صورةٌ تسويقيّة (C-Data: لوحةٌ بنفسجيّة على وهجٍ سماويّ، وأيقونات، وشارةٌ برتقاليّة باسم الطراز) ⇒ الجهاز وحده:
    أكبر كتلةٍ داكنة/بنفسجيّة، قصٌّ ضيّق حولها، تشفيف الخلفيّة الفاتحة، حذف الشارة والوهج والبقايا الرقيقة، وأكبر قطعة."""
    box = device_box(im)
    w, h = im.size
    mg = 6
    box = (max(0, box[0] - mg), max(0, box[1] - mg), min(w, box[2] + mg), min(h, box[3] + mg))
    crop = im.convert('RGBA').crop(box)
    out, frac = cutout(crop, sat=110, light=170)
    # the orange marketing pill with the model name sits on the device's top edge: drop orange pixels, the white
    # text inside it then falls off as a separate piece below
    op0 = out.load()
    for y in range(out.height):
        for x in range(out.width):
            r, g, b, a = op0[x, y]
            if a and r > 170 and 60 <= g <= 190 and b < 140 and r - b > 70:
                op0[x, y] = (0, 0, 0, 0)
    # thin light leftovers (the pill's outline, glow specks): light pixels with >= 4 transparent neighbours, 3 passes
    for _ in range(3):
        kill = []
        for y in range(out.height):
            for x in range(out.width):
                r, g, b, a = op0[x, y]
                if a == 0 or min(r, g, b) < 140 or max(r, g, b) - min(r, g, b) > 140:
                    continue
                t = sum(1 for yy in (y - 1, y, y + 1) for xx in (x - 1, x, x + 1) if (xx, yy) != (x, y) and (
                    not (0 <= xx < out.width and 0 <= yy < out.height) or op0[xx, yy][3] == 0))
                if t >= 4:
                    kill.append((x, y))
        for x, y in kill:
            op0[x, y] = (0, 0, 0, 0)
    # sky-blue glow streaks touching the device (the panel is purple: green <= red + 10; the glow: green >> red)
    for _ in range(4):
        kill = []
        for y in range(out.height):
            for x in range(out.width):
                r, g, b, a = op0[x, y]
                if a == 0 or min(r, g, b) < 110 or b - r < 40 or g - r < 20:
                    continue
                t = sum(1 for yy in (y - 1, y, y + 1) for xx in (x - 1, x, x + 1) if (xx, yy) != (x, y) and (
                    not (0 <= xx < out.width and 0 <= yy < out.height) or op0[xx, yy][3] == 0))
                if t >= 3:
                    kill.append((x, y))
        for x, y in kill:
            op0[x, y] = (0, 0, 0, 0)
    # keep the largest opaque component (the device); drop stray streak fragments
    cw, ch = out.size; op = out.load(); seen = bytearray(cw * ch); comps = []
    for sy in range(ch):
        for sx in range(cw):
            if op[sx, sy][3] == 0 or seen[sy * cw + sx]:
                continue
            q = deque([(sx, sy)]); seen[sy * cw + sx] = 1; pts = []
            while q:
                x, y = q.popleft(); pts.append((x, y))
                for nx in (x - 1, x, x + 1):
                    for ny in (y - 1, y, y + 1):
                        if 0 <= nx < cw and 0 <= ny < ch and op[nx, ny][3] and not seen[ny * cw + nx]:
                            seen[ny * cw + nx] = 1; q.append((nx, ny))
            comps.append(pts)
    comps.sort(key=len, reverse=True)
    for pts in comps[1:]:
        for x, y in pts:
            op[x, y] = (0, 0, 0, 0)
    # أولتاتٌ صناديق: فتحٌ صرفيّ 5×5 على القناع يقصّ كلّ بروزٍ أنحف من 5 بكسل ملتصقٍ بالجهاز (شَرطة/خطّ وهج/بقيّة الشارة)
    # والصندوق يبقى؛ ثمّ ألفا الحافّة = الأصغر بينها ومتوسّطها 3×3 (تنعيمٌ بنصف قطر 1 بلا هالةٍ سوداء خارج الجهاز).
    alpha = out.getchannel('A')
    solid = alpha.point(lambda v: 255 if v else 0)
    opened = solid.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(5))
    soft = ImageChops.darker(alpha, opened)
    soft = ImageChops.darker(soft, soft.filter(ImageFilter.BoxBlur(1)))
    out.putalpha(soft)
    op = out.load()
    for y in range(out.height):
        for x in range(out.width):
            if op[x, y][3] == 0:
                op[x, y] = (0, 0, 0, 0)
    return out, box, frac


def ring_stats(im):
    """(نسبة الحافّة المعتمة الفاتحة، نسبة الحافّة المعتمة بلونٍ واحد) — كما يقيسها test/device_image_backgrounds_test.dart."""
    im = im.convert('RGBA'); w, h = im.size; px = im.load()
    ring = [px[x, y] for x in range(w) for y in (0, h - 1)] + [px[x, y] for y in range(h) for x in (0, w - 1)]
    n = len(ring)
    light = sum(1 for c in ring if c[3] >= 200 and min(c[:3]) >= 200 and max(c[:3]) - min(c[:3]) <= 60) / n
    op = [c[:3] for c in ring if c[3] >= 200]
    if not op:
        return light, 0.0
    counts = {}
    for c in op:
        k = (c[0] // 8, c[1] // 8, c[2] // 8)
        counts[k] = counts.get(k, 0) + 1
    m = max(counts, key=counts.get)
    uni = sum(1 for c in op if abs(c[0] // 8 - m[0]) <= 1 and abs(c[1] // 8 - m[1]) <= 1 and abs(c[2] // 8 - m[2]) <= 1) / n
    return light, uni


def encode(out, ext):
    if ext == 'png':
        q = out.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
        a, b = io.BytesIO(), io.BytesIO()
        q.save(a, 'PNG', optimize=True)
        out.save(b, 'PNG', optimize=True)
        return min(a.getvalue(), b.getvalue(), key=len), 'png'
    b = io.BytesIO()
    out.save(b, 'WEBP', quality=90, alpha_quality=100, method=6)
    return b.getvalue(), 'webp'


def main(argv):
    if argv == ['--check']:
        bad = []
        for dp, _, fs in os.walk(ASSETS):
            for f in fs:
                if f.lower().endswith(EXT) and not f.startswith('.'):
                    p = os.path.join(dp, f)
                    light, uni = ring_stats(Image.open(p))
                    if light >= 0.5 or uni >= 0.9:
                        bad.append((os.path.relpath(p, ASSETS), round(light, 2), round(uni, 2)))
        for b in sorted(bad):
            print(*b)
        return 0
    composite = argv[:1] == ['--composite']
    if composite:
        argv = argv[1:]
    for rel in argv:
        src = os.path.join(ASSETS, rel)
        if composite:
            out, box, frac = extract(Image.open(src))
            mode = 'composite %s' % (box,)
        else:
            out, frac, mode, pw = auto(Image.open(src))
        ext = rel.rsplit('.', 1)[1].lower()
        data, kind = encode(out, 'png' if ext == 'png' else 'webp')
        dst = src if kind == ext else src.rsplit('.', 1)[0] + '.' + kind
        with open(dst, 'wb') as o:
            o.write(data)
        if dst != src:
            os.remove(src)
            print('⚠️ أُعيدت تسميته — حدّث مراجعه:', rel, '⇒', os.path.relpath(dst, ASSETS))
        print(json.dumps({'file': rel, 'mode': mode, 'removed': round(frac, 3), 'bytes': len(data)}, ensure_ascii=False))
    print('ثمّ: /usr/bin/python3 tool/device_image_bounds.py')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
