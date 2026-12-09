import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassIconButton, GlassQuality, LiquidGlassWidgets;
import 'package:rad_mysvcs/screens/top_actions.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';

/// تجمّد الإقلاع على هواتف PowerVR (٩ ديسمبر ٢٠٢٦ — فيديو المالك: الشعار ثمّ «لا يستجيب»، وإعادة التثبيت تنفع مرّة ولا تنفع مرّة):
/// منذ 3.0.34 كان الإقلاع يحمّل مظلّلات «الزجاج السائل» لكلّ مستخدم، وImpeller على أندرويد يترجمها على خيط الرسم قبل أوّل إطار
/// (Crashlytics ANR 32eed8da… وعائلته — Infinix Hot 30 Play وGalaxy A04e، صفرٌ قبل 203). على أندرويد: لا تحميل ولا مظلّل أبداً
/// (الجودة الدنيا = ضبابٌ بلا مظلّلٍ مخصّص)، وبقيّة المنصّات كما كانت حرفاً.
void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    AppColors.setStyle(AppStyle.classic);
  });

  test('أندرويد وحده بلا مظلّلات: الجودة الدنيا ولا تحميل — والآيفون والماك والويندوز كما كانت (افتراض المكتبة)', () {
    for (final p in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = p;
      final android = p == TargetPlatform.android;
      expect(GlassShaders.allowed, !android, reason: '$p');
      expect(GlassShaders.quality, android ? GlassQuality.minimal : isNull, reason: '$p');
    }
  });

  test('الإقلاع: تحميل المظلّلات مشروطٌ بـGlassShaders.allowed — نداءٌ واحد ولا غيره', () {
    final src = File('lib/main.dart').readAsStringSync();
    expect(RegExp(r'LiquidGlassWidgets\.initialize\(').allMatches(src).length, 1);
    expect(src, contains('if (GlassShaders.allowed) LiquidGlassWidgets.initialize('));
    // ولا تحميل بمكانٍ آخر من التطبيق
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      if (f.path.endsWith('lib/main.dart')) continue;
      final s = f.readAsStringSync();
      expect(s.contains('LiquidGlassWidgets.initialize('), isFalse, reason: f.path);
      expect(RegExp(r'\b(preWarm|precacheShaders|preload)\(').hasMatch(s) && s.contains('liquid_glass_widgets'), isFalse,
          reason: '${f.path}: تحميل مظلّلات الزجاج خارج الإقلاع المشروط');
    }
  });

  test('كلّ شريطٍ وزرٍّ زجاجيّ بالتطبيق يمرّر GlassShaders.quality', () {
    final ctor = RegExp(r'\b(GlassTabBar\.\w+|GlassTabBar|GlassIconButton|GlassButton|GlassContainer|GlassCard|GlassSwitch|'
        r'GlassSlider|GlassSegmentedControl|GlassPage|GlassBottomBar|GlassAppBar|ProgressiveBlur|LiquidGlassLayer)\(');
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      if (!src.contains('liquid_glass_widgets')) continue;
      for (final m in ctor.allMatches(src)) {
        // قائمة الوسائط حتى القوس المقابل
        final open = m.end - 1;
        var depth = 0;
        var i = open;
        for (; i < src.length; i++) {
          if (src[i] == '(') depth++;
          if (src[i] == ')' && --depth == 0) break;
        }
        hits.add('${f.path} ${m.group(1)}');
        expect(src.substring(open, i + 1), contains('quality: GlassShaders.quality'), reason: '${f.path} ${m.group(1)}');
      }
    }
    // الشريط السفليّ و«+» والبحث وأزرار الرأس — لو انكسر النمط لا يمرّ الفحص صامتاً
    expect(hits.length, greaterThanOrEqualTo(4), reason: hits.join('\n'));
  });

  for (final p in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('زرّ الرأس بـ«زجاجي» على ${p.name}: ${p == TargetPlatform.android ? 'الجودة الدنيا' : 'افتراض المكتبة'}', (t) async {
      debugDefaultTargetPlatformOverride = p;
      AppColors.setStyle(AppStyle.glass);
      await t.pumpWidget(MaterialApp(
        home: LiquidGlassWidgets.wrap(
          child: Scaffold(
            body: Center(child: TopActionChip(icon: Icons.notifications, label: 'إشعارات', onTap: () {})),
          ),
        ),
      ));
      final b = t.widget<GlassIconButton>(find.byType(GlassIconButton));
      expect(b.quality, p == TargetPlatform.android ? GlassQuality.minimal : isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
