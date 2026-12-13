/// السحب بالفأرة يمرّر صفحة الجهاز كالموبايل (١٣ ديسمبر ٢٠٢٦ — المالك: «اي سوي السحب بالماوس يمرّر مثل الموبايل»، بعد أن قيل له
/// إنّ السحب على الحاسبة يحدّد النصّ في كلّ المتصفّحات وإنّ هذا يُلغي تحديد النصّ ونسخه).
///
/// سكربتٌ يُحقن في الصفحة وكلّ إطاراتها قبل سكربتاتها ([deviceWebDragScript]) — في متصفّح النظام (الماك والآيفون وأندرويد:
/// `initialUserScripts`) وفي Edge المدمج بويندوز (`addScriptToExecuteOnDocumentCreated`). يعمل للفأرة وحدها (`pointerType` =
/// mouse) فاللمس كما هو؛ والضغطة تبقى نقرةً ما لم تتحرّك [deviceWebDragThreshold] نقاط.
///
/// - السحب يمرّر أقرب ما يتمرّر تحت المؤشّر باتّجاه السحب (إطارٌ داخليّ، جدولٌ عريض) وإلّا الصفحة كلّها، ثمّ يكمل بقذفٍ يخفت
///   كالموبايل؛ عجلةٌ أو ضغطةٌ جديدة توقف القذف.
/// - لا يُلمس: خانات الكتابة والقوائم والمنزلقات والوسائط والإطارات وما يُسحب بطبعه، وشريط التمرير نفسه، وعنصرٌ يتولّى السحب
///   بنفسه (يمنع الافتراضيّ عند الضغط — خريطة، منزلق).
/// - بعد سحبٍ لا يُعدّ الإفلات نقرة (زرٌّ أو رابطٌ بدأ السحب منه لا يُفتح)، ولا يبقى نصٌّ محدَّد.
library;

/// نقاطٌ قبل أن تصير الضغطة سحباً — أقلّ منها نقرةٌ كما كانت.
const int deviceWebDragThreshold = 6;

/// السكربت نفسه — نصٌّ ثابت بلا قيمٍ من خارجه.
const String deviceWebDragScript = r'''
(function () {
  if (window.__mysvcsDragScroll) return;
  window.__mysvcsDragScroll = true;
  var TH = 6;
  var FRICTION = 0.95;
  var st = null, eatClick = false, raf = 0, styled = false;
  var SKIP = 'input,textarea,select,option,[contenteditable=""],[contenteditable="true"],video,audio,canvas,iframe,embed,object,[draggable="true"],[role="slider"],[role="scrollbar"]';

  function root() { return document.scrollingElement || document.documentElement; }

  function markDragging(on) {
    var de = document.documentElement;
    if (!de) return;
    if (on && !styled) {
      styled = true;
      var s = document.createElement('style');
      s.textContent = 'html.__mysvcs-drag,html.__mysvcs-drag *{-webkit-user-select:none!important;user-select:none!important;cursor:grabbing!important}';
      (document.head || de).appendChild(s);
    }
    if (on) de.classList.add('__mysvcs-drag'); else de.classList.remove('__mysvcs-drag');
  }

  function scrollerFor(t, dx, dy) {
    var horizontal = Math.abs(dx) > Math.abs(dy);
    for (var el = t; el && el.nodeType === 1; el = el.parentElement) {
      if (el === document.body || el === document.documentElement) break;
      var cs = getComputedStyle(el);
      var o = horizontal ? cs.overflowX : cs.overflowY;
      var room = horizontal ? el.scrollWidth > el.clientWidth + 1 : el.scrollHeight > el.clientHeight + 1;
      if (room && (o === 'auto' || o === 'scroll' || o === 'overlay')) return el;
    }
    return root();
  }

  function skip(e) {
    var t = e.target;
    if (!t || t.nodeType !== 1) return true;
    if (t.closest && t.closest(SKIP)) return true;
    var de = document.documentElement;
    if (de && (e.clientX >= de.clientWidth || e.clientY >= de.clientHeight)) return true;
    if (t.clientWidth && (e.offsetX > t.clientWidth || e.offsetY > t.clientHeight)) return true;
    return false;
  }

  function stopFling() {
    if (raf) { cancelAnimationFrame(raf); raf = 0; }
  }

  function fling(el, vx, vy) {
    if (Math.abs(vx) < 0.2 && Math.abs(vy) < 0.2) return;
    var last = 0;
    function step(ts) {
      var dt = last ? Math.min(48, ts - last) : 16;
      last = ts;
      var bx = el.scrollLeft, by = el.scrollTop;
      el.scrollLeft = bx + vx * dt;
      el.scrollTop = by + vy * dt;
      var k = Math.pow(FRICTION, dt / 16);
      vx *= k; vy *= k;
      var stuck = el.scrollLeft === bx && el.scrollTop === by;
      if (stuck || (Math.abs(vx) < 0.02 && Math.abs(vy) < 0.02)) { raf = 0; return; }
      raf = requestAnimationFrame(step);
    }
    raf = requestAnimationFrame(step);
  }

  function end(withFling) {
    var s = st;
    st = null;
    if (!s) return;
    markDragging(false);
    if (!s.drag) return;
    eatClick = true;
    if (withFling) fling(s.el, s.vx, s.vy);
  }

  addEventListener('pointerdown', function (e) {
    stopFling();
    eatClick = false;
    st = null;
    if (e.pointerType !== 'mouse' || e.button !== 0 || e.defaultPrevented || skip(e)) return;
    st = { sx: e.clientX, sy: e.clientY, x: e.clientX, y: e.clientY, t: e.target, el: null, drag: false, vx: 0, vy: 0, lt: 0 };
  });

  addEventListener('mousedown', function (e) {
    if (st && e.defaultPrevented) st = null;
  });

  addEventListener('dragstart', function (e) {
    if (st) e.preventDefault();
  }, true);

  addEventListener('selectstart', function (e) {
    if (st) e.preventDefault();
  }, true);

  addEventListener('pointermove', function (e) {
    if (!st || e.pointerType !== 'mouse') return;
    if (!(e.buttons & 1)) { end(false); return; }
    if (!st.drag) {
      var mx = e.clientX - st.sx, my = e.clientY - st.sy;
      if (Math.abs(mx) < TH && Math.abs(my) < TH) return;
      st.drag = true;
      st.el = scrollerFor(st.t, mx, my);
      markDragging(true);
      try { var sel = getSelection(); if (sel) sel.removeAllRanges(); } catch (_) {}
    }
    var dx = e.clientX - st.x, dy = e.clientY - st.y;
    st.x = e.clientX; st.y = e.clientY;
    st.el.scrollLeft -= dx;
    st.el.scrollTop -= dy;
    var dt = st.lt ? Math.max(1, e.timeStamp - st.lt) : 16;
    st.lt = e.timeStamp;
    st.vx = 0.7 * (-dx / dt) + 0.3 * st.vx;
    st.vy = 0.7 * (-dy / dt) + 0.3 * st.vy;
    e.preventDefault();
  }, { passive: false });

  addEventListener('pointerup', function (e) {
    if (!st || e.pointerType !== 'mouse') return;
    end(!!st.lt && e.timeStamp - st.lt < 90);
  });

  addEventListener('pointercancel', function () { end(false); });

  addEventListener('click', function (e) {
    if (!eatClick) return;
    eatClick = false;
    e.preventDefault();
    e.stopPropagation();
    if (e.stopImmediatePropagation) e.stopImmediatePropagation();
  }, true);

  addEventListener('wheel', stopFling, { passive: true });
})();
''';
