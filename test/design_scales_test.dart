import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// حارس سلالم نظام التصميم.
///
/// بعد توحيد 410 مقاس خطّ و201 نصف قطر، هذا الاختبار يمنع الانحراف:
/// أيّ قيمة جديدة خارج السلّم تُسقطه فوراً بدل أن تتسرّب وتتراكم حتى
/// تصير كلّ شاشة عالماً قائماً بذاته — وهي الحالة التي بدأنا منها.
void main() {
  Iterable<File> dartFiles() sync* {
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is File && e.path.endsWith('.dart')) yield e;
    }
  }

  test('لا نصف قطر مكتوب بالرقم — كلّها توكنات R', () {
    // القيم الخام تُخفي النيّة: `circular(4)` على ارتفاع 4px كبسولة
    // كاملة لا زاوية ناعمة، و`circular(20)` قد تكون كارتاً أو حبّة.
    final raw = RegExp(r'BorderRadius\.circular\(\s*[0-9]');
    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/theme/')) continue; // تعريف السلّم نفسه
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('//')) continue;
        if (raw.hasMatch(lines[i])) {
          offenders.add('$path:${i + 1}  ${lines[i].trim()}');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'استعمل توكناً من R (sm·chip·md·icon·lg·button·card·xl·'
            'hero·sheet·pill):\n${offenders.join('\n')}');
  });

  test('مقاسات الخطّ على سلّم المخطّط', () {
    // السلّم مشتقّ من المخطّط ومعاير لـCairo (أعرض من IBM Plex الذي
    // رُسم به). المقاسان 28 و30 مستثنيان: نصّ البطل في شاشتَي البداية
    // والدخول، خارج سلّم الواجهة عمداً.
    const scale = <String>{
      '9.5',
      '10.5',
      '11',
      '11.5',
      '12.5',
      '13',
      '13.5',
      '14',
      '15',
      '15.5',
      '16',
      '17',
      '19',
      '20',
      '22',
      '24',
      '28',
      '30',
    };
    final sizeRe = RegExp(r'fontSize: ([0-9]+(?:\.[0-9]+)?)');
    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/theme/')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('//')) continue;
        for (final m in sizeRe.allMatches(lines[i])) {
          if (!scale.contains(m.group(1))) {
            offenders.add('$path:${i + 1}  ${m.group(0)}');
          }
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'مقاس خارج السلّم — استعمل AppType أو قرّب لأقرب درجة:\n'
            '${offenders.join('\n')}');
  });

  test('لا وزن أثقل من w700 — المخطّط لا يعرف w800/w900', () {
    final heavy = RegExp(r'FontWeight\.w[89]00');
    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('//')) continue;
        if (heavy.hasMatch(lines[i])) {
          offenders.add('$path:${i + 1}  ${lines[i].trim()}');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'سلّم الوزن ثلاث درجات: w500 الخافت · w600 السائد · '
            'w700 القيم والعناوين.\n${offenders.join('\n')}');
  });

  test('كلّ شيت يحدّد barrierColor — لا أسود Material الافتراضي', () {
    // `Colors.black54` الافتراضي يبتلع حواف الشيت ليلاً بدل أن يفصلها،
    // و`AppColors.scrim` مبنيّ على #121614 ويُرفع في الوضع الداكن.
    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      final src = f.readAsStringSync();
      // ‏`showAppSheet` (٢٣ أكتوبر) يفتح كلّ ورقة: ورقةً على الهاتف ونافذةً على الحاسبة.
      final call = RegExp(r'\b(showModalBottomSheet|showAppSheet)\b');
      if (!call.hasMatch(src)) continue;
      final lines = src.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (!call.hasMatch(lines[i])) continue;
        // أسطر التوثيق تذكر الاسم ولا تستدعيه.
        final t = lines[i].trimLeft();
        if (t.startsWith('//') || t.startsWith('///')) continue;
        var depth = lines[i].split('(').length - lines[i].split(')').length;
        final buf = StringBuffer(lines[i]);
        var j = i + 1;
        while (j < lines.length && depth > 0) {
          buf.writeln(lines[j]);
          depth += lines[j].split('(').length - lines[j].split(')').length;
          j++;
        }
        if (!buf.toString().contains('barrierColor')) {
          offenders.add('$path:${i + 1}');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'أضِف `barrierColor: AppColors.scrim` إلى:\n'
            '${offenders.join('\n')}');
  });

  test('كل نمط خطّ بمقاس يصرّح بارتفاع سطره', () {
    // Cairo صندوقه أطول من افتراضي Flutter، فـ`TextStyle(fontSize: …)`
    // بلا `height` يترك التباعد لمقاييس الخطّ لا للتصميم. هكذا بدت
    // شاشات الأجهزة وتلغرام فضفاضة رغم أنّ مقاساتها مطابقة للسلّم —
    // الفرق كان في السطر لا في الحرف.
    //
    // `AppType` يصرّح دائماً، فالاستدعاء عبره يمرّ تلقائيّاً. هذا
    // الاختبار يحرس الأنماط الخام التي تُكتب مباشرةً.
    //
    // الاستثناء الوحيد: مولّدات PDF — `pw.TextStyle` من حزمة `pdf`
    // لها مقاييسها الخاصّة ولا تفهم `height` بمعنى Flutter.
    const pdfGenerators = {
      'lib/services/print_service.dart',
      'lib/screens/reports/widgets/report_export.dart',
    };

    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/theme/') || pdfGenerators.contains(path)) {
        continue;
      }
      final src = f.readAsStringSync();
      for (final m in RegExp(r'TextStyle\(').allMatches(src)) {
        // تخطَّ `pw.TextStyle`
        if (m.start >= 3 && src.substring(m.start - 3, m.start) == 'pw.') {
          continue;
        }
        var depth = 1, i = m.end;
        while (depth > 0 && i < src.length) {
          if (src[i] == '(') depth++;
          if (src[i] == ')') depth--;
          i++;
        }
        final body = src.substring(m.end, i - 1);
        if (!body.contains('fontSize') || body.contains('height:')) continue;
        final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
        offenders.add('$path:$line');
      }
    }
    expect(offenders, isEmpty,
        reason: 'أنماط بمقاس بلا ارتفاع سطر — استعمل AppType أو صرّح '
            'بـheight من سلّمه:\n${offenders.join('\n')}');
  });


  test('نمط نصّ الزرّ يذكر الخطّ — TextStyle بلا fontFamily يُسقط خطّ التطبيق عن الزرّ إلى خطّ الهاتف', () {
    // `textStyle` بـstyleFrom يحلّ محلّ نمط الثيم كلّه ولا يُدمج معه: ما لا يذكره يضيع. زرّ «حفظ بيانات الدخول» ظهر هكذا بخطّ
    // الهاتف وحده بين أزرار التطبيق (المالك ٤ نوفمبر: «لازم الكل نفس تنسيق الخط» — و٢٦ ديسمبر). الدواء: AppType.button().
    final bare = RegExp(r'textStyle:\s*(?:const\s+)?(?:(?:WidgetStatePropertyAll|WidgetStateProperty\.all)(?:<[^>]*>)?\(\s*(?:const\s+)?)?TextStyle\(');
    final offenders = <String>[];
    var seen = 0;
    for (final f in dartFiles()) {
      final src = f.readAsStringSync();
      seen += RegExp(r'textStyle:').allMatches(src).length;
      for (final m in bare.allMatches(src)) {
        var depth = 0, i = m.end - 1;
        for (; i < src.length; i++) {
          if (src[i] == '(') depth++;
          if (src[i] == ')' && --depth == 0) break;
        }
        if (src.substring(m.end, i).contains('fontFamily')) continue;
        offenders.add('${f.path.replaceAll(r'\\', '/')}:${src.substring(0, m.start).split('\n').length}');
      }
    }
    expect(seen, greaterThan(20), reason: 'الحارس لا يرى أزراراً — تغيّر شكل الكود؟');
    expect(offenders, isEmpty, reason: 'استعمل AppType.button() (أو اذكر fontFamily: AppType.family):\n${offenders.join('\n')}');
  });

  test('كلّ مقبض شيت بمقاس الطقم — 42 × H.grabber', () {
    // المقبض هو أوّل ما تلمسه العين حين يصعد الشيت. اختلاف عرضه بين
    // شيت وآخر لا يُقرأ كتنوّع بل كعطل، لأنّ المستخدم يرى شيتين أو
    // ثلاثة في الجلسة الواحدة ويقارنها لا شعوريّاً.
    final decl = RegExp(r'width: (\d+),\s*\n\s*height: H\.grabber,');
    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      final src = f.readAsStringSync();
      for (final m in decl.allMatches(src)) {
        if (m.group(1) == '42') continue;
        final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
        offenders.add('$path:$line — عرض ${m.group(1)}');
      }
    }
    expect(offenders, isEmpty,
        reason: 'مقابض بعرض مخالف:\n${offenders.join('\n')}');
  });


  test('لا محاذاة غير اتّجاهيّة على ويدجت — التطبيق عربيّ أوّلاً', () {
    // بلاغ 2026-08-30: ترويسة الداشبورد بدت «مبعثرة» — التحيّة وشارة
    // واتساب انزاحتا يساراً بينما اسم المدير بقي يميناً. السبب
    // `Alignment.topLeft` داخل `Align`: غير اتّجاهيّ، أي اليسار
    // **الحرفي** لا «البداية». في واجهة عربيّة هذا عكس المقصود تماماً،
    // والمحلّل لا يراه لأنّه نوع صحيح تماماً.
    //
    // `begin`/`end` في التدرّجات مستثناة: اتّجاه التدرّج قرار بصريّ لا
    // نصّي، ولا معنى لعكسه مع اللغة.
    final bad = RegExp(r'alignment:\s*Alignment\.(top|center|bottom)(Left|Right)');
    const allowed = <String, String>{
      'lib/screens/subscribers/sheets/location_picker_screen.dart':
          'طبقة فوق خريطة خارجيّة — تُوضع بإحداثيّات الخريطة لا بالنصّ',
    };

    final offenders = <String>[];
    for (final f in dartFiles()) {
      final path = f.path.replaceAll(r'\', '/');
      if (allowed.containsKey(path)) continue;
      final src = f.readAsStringSync();
      for (final m in bad.allMatches(src)) {
        // `pw.Alignment` من حزمة pdf نظام إحداثيّات آخر
        final at = m.start;
        if (at >= 3 && src.substring(at - 3, at).contains('pw.')) continue;
        final line = '\n'.allMatches(src.substring(0, at)).length + 1;
        offenders.add('$path:$line — ${m.group(0)}');
      }
    }
    expect(offenders, isEmpty,
        reason: 'استعمل AlignmentDirectional.*Start/*End:\n'
            '${offenders.join('\n')}');
  });

}
