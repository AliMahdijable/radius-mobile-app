import '../api/sales_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الأفرع» في المخزون (١٩ ديسمبر — المالك: «أفرع مخزون بها أفرع» ⇒ قراره «أقسامٌ للموادّ»): دوالُّ نقيّة على الشجرة كما يرسلها
/// الخادم (كلّ فرعٍ بموادّه المباشرة). نسخة الويب lib/sales-categories.ts — السلوك نفسه حرفاً (الترتيب، المسار، الجمع، أماكن النقل).
class SaleCategoryTree {
  SaleCategoryTree._();

  static String get noCategory => tl('بلا فرع');

  static int _byOrder(SaleCategory a, SaleCategory b) {
    final s = a.sort.compareTo(b.sort);
    return s != 0 ? s : a.name.compareTo(b.name);
  }

  /// أبناء [parentId] (null = أعلى المستويات) مرتّبين بترتيبهم ثمّ أسمائهم.
  static List<SaleCategory> childrenOf(List<SaleCategory> cats, int? parentId) =>
      cats.where((c) => c.parentId == parentId).toList()..sort(_byOrder);

  /// مسار الفرع من الأعلى ([أجهزة، راوترات، TP-Link]) — فارغٌ لـnull أو فرعٍ مجهول، ولا يدور بحلقةٍ تالفة.
  static List<SaleCategory> pathOf(List<SaleCategory> cats, int? id) {
    if (id == null) return const [];
    final byId = {for (final c in cats) c.id: c};
    final out = <SaleCategory>[];
    final seen = <int>{};
    var cur = byId[id];
    while (cur != null && seen.add(cur.id)) {
      out.insert(0, cur);
      cur = cur.parentId == null ? null : byId[cur.parentId];
    }
    return out;
  }

  /// «أجهزة › راوترات › TP-Link» أو «بلا فرع».
  static String label(List<SaleCategory> cats, int? id, {String sep = ' › '}) {
    final p = pathOf(cats, id);
    return p.isEmpty ? noCategory : p.map((c) => c.name).join(sep);
  }

  /// الفرع وذرّيّته كلّها.
  static Set<int> descendantIds(List<SaleCategory> cats, int id) {
    final out = <int>{id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final c in cats) {
        if (c.parentId != null && out.contains(c.parentId) && out.add(c.id)) grew = true;
      }
    }
    return out;
  }

  /// موادّ الفرع مع ذرّيّته: عددها وكمّيّتها وقيمتها.
  static ({int items, num qty, num stockValue}) subtreeTotals(List<SaleCategory> cats, int id) {
    final ids = descendantIds(cats, id);
    var items = 0;
    num qty = 0, value = 0;
    for (final c in cats) {
      if (!ids.contains(c.id)) continue;
      items += c.items;
      qty += c.qty;
      value += c.stockValue;
    }
    return (items: items, qty: qty, stockValue: value);
  }

  /// عمق الفرع (أعلى المستويات = ١).
  static int depthOf(List<SaleCategory> cats, int id) => pathOf(cats, id).length;

  /// ارتفاع الفرع: هو وحده = ١، وبأبنائه = ١ + أعمقهم.
  static int heightOf(List<SaleCategory> cats, int id) {
    var h = 1;
    final seen = <int>{};
    void walk(int at, int d) {
      if (!seen.add(at)) return;
      if (d > h) h = d;
      for (final c in cats) {
        if (c.parentId == at) walk(c.id, d + 1);
      }
    }

    walk(id, 1);
    return h;
  }

  /// كلّ الأفرع بترتيب الشجرة مع مساراتها («أجهزة › راوترات») — لقائمة الاختيار.
  static List<({int id, String label, int depth})> options(List<SaleCategory> cats) {
    final out = <({int id, String label, int depth})>[];
    final seen = <int>{};
    void walk(int? parent, String prefix, int depth) {
      for (final c in childrenOf(cats, parent)) {
        if (!seen.add(c.id)) continue;
        final l = prefix.isEmpty ? c.name : '$prefix › ${c.name}';
        out.add((id: c.id, label: l, depth: depth));
        walk(c.id, l, depth + 1);
      }
    }

    walk(null, '', 1);
    return out;
  }

  /// أين يجوز وضع فرعٍ (جديدٍ حين [movingId] null): كلّ فرعٍ ليس من ذرّيّة المنقول ويتّسع عمقه لارتفاعه ([maxDepth] الكلّيّ).
  /// «أعلى المستويات» جائزٌ دائماً ويُضاف بالواجهة.
  static List<({int id, String label, int depth})> parentChoices(List<SaleCategory> cats, int maxDepth, {int? movingId}) {
    final own = movingId == null ? const <int>{} : descendantIds(cats, movingId);
    final h = movingId == null ? 1 : heightOf(cats, movingId);
    return options(cats).where((o) => !own.contains(o.id) && o.depth + h <= maxDepth).toList();
  }

  /// أين يصير ما في الفرع بعد حذفه (كالخادم): موادّه وأفرعه لأبيه — وللفرع الأعلى: موادّه «بلا فرع» وأفرعه أعلى المستويات.
  /// [done] الفعل الماضي («صارت») للتنبيه بعد الحذف، وإلّا المضارع («تصير») للتأكيد قبله.
  static String afterDeleteText(List<SaleCategory> cats, SaleCategory t, {bool done = false}) {
    final kids = cats.any((c) => c.parentId == t.id);
    if (t.parentId == null) {
      return done
          ? (kids
              ? tl('موادّه صارت «{0}» وأفرعه صارت في أعلى المستويات', [noCategory])
              : tl('موادّه صارت «{0}»', [noCategory]))
          : (kids
              ? tl('موادّه تصير «{0}» وأفرعه تصير في أعلى المستويات', [noCategory])
              : tl('موادّه تصير «{0}»', [noCategory]));
    }
    final up = label(cats, t.parentId);
    return done
        ? (kids ? tl('موادّه وأفرعه صارت في «{0}»', [up]) : tl('موادّه صارت في «{0}»', [up]))
        : (kids ? tl('موادّه وأفرعه تصير في «{0}»', [up]) : tl('موادّه تصير في «{0}»', [up]));
  }

  /// الكود كما يُقارن: بلا فراغاتٍ حوله وبلا حساسيّة الحالة (كفهرس الخادم utf8mb4_unicode_ci).
  static String normCode(String? s) => (s ?? '').trim().toLowerCase();

  /// المادّة بكودها (مطابقةٌ تامّة) من الموادّ المحمّلة كلّها — null حين لا كود أو لا مطابقة.
  static SaleItem? findByCode(List<SaleItem> items, String code) {
    final k = normCode(code);
    if (k.isEmpty) return null;
    for (final i in items) {
      if (normCode(i.code) == k) return i;
    }
    return null;
  }

  /// الكود داخل جملةٍ عربيّة: معزولٌ باتّجاهه ولا ينكسر السطر عند شرطته — لا «-MS» ثمّ «00013».
  static String codeInText(String code) => '\u2066${code.replaceAll('-', '-\u2060')}\u2069';
}
