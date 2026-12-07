// THE SAFE-AREA WALK OF THE NEW INTERFACE (the owner, 2026-12-07: "nothing tappable or readable may sit under the
// notch, the Dynamic Island, the status bar or the home indicator, at rest or while scrolling … browser tests are not
// enough"). ONE script, run INSIDE the page, by two harnesses:
//   - scripts/newui/safecheck.mjs: Playwright's iPhone WebKit, the insets handed in as the shell would hand them;
//   - ship/demo/walk-safearea.sh: the REAL iOS shell in the Simulator (iPhone SE, iPhone 14, iPhone 16 Pro), the
//     script put into the page by the runner's proxy — env(safe-area-inset-*) is then the device's own.
// It walks every screen of the new interface (the Feed playing, paused, 2x held, its Share sheet; Topics; My Torah and
// its sheet; Rabbis, a rabbi's sheet, his page, Request a rabbi; Profile and its sheets; the onboarding when it is
// due; a toast), each at rest and — where it scrolls — at its middle and its end, and at every stop:
//   1 reads the insets the page really has (env(), and the interface's own --nu-st / --nu-sb);
//   2 takes every element that can be read (has words of its own) or pressed, works out the part of its box that is
//     actually drawn (clipped by every scrolling ancestor), and reports any that shows inside the top inset or the
//     bottom inset — unless what is drawn there is something else on top of it (the page's band, a sheet);
//   3 measures the tab bar's clearance from the home indicator (at least 8 px) and from the screen's bottom;
//   4 hands the stop's name and findings to the harness, which takes the screenshot.
// Nothing here is in the app: it is a test's script.
(function () {
  if (window.__nuSafe) return;
  var sleep = function (ms) { return new Promise(function (r) { setTimeout(r, ms); }); };
  var q = function (s, root) { return (root || document).querySelector(s); };
  var qa = function (s, root) { return Array.prototype.slice.call((root || document).querySelectorAll(s)); };

  function insets() {
    var p = document.createElement('div');
    p.style.cssText = 'position:fixed;left:0;top:0;width:0;height:0;visibility:hidden;pointer-events:none;padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px);margin-top:var(--nu-st,0px);margin-bottom:var(--nu-sb,0px)';
    document.documentElement.appendChild(p);
    var cs = getComputedStyle(p);
    var out = { envTop: parseFloat(cs.paddingTop) || 0, envBottom: parseFloat(cs.paddingBottom) || 0, st: parseFloat(cs.marginTop) || 0, sb: parseFloat(cs.marginBottom) || 0 };
    p.remove();
    out.vw = window.innerWidth; out.vh = window.innerHeight; out.screen = screen.width + 'x' + screen.height; out.dpr = window.devicePixelRatio;
    out.viewport = (q('meta[name="viewport"]') || {}).content || '';
    out.floorTop = getComputedStyle(document.documentElement).getPropertyValue('--nu-st-floor').trim();
    out.shell = window.__saShell ? Object.keys(window.__saShell).join(',') : null;
    out.newInterface = document.documentElement.hasAttribute('data-nu');
    return out;
  }

  var PRESS = 'button, a[href], input, select, textarea, [role="button"], [role="tab"], [role="switch"], [role="link"]';
  function hasOwnWords(el) {
    for (var n = el.firstChild; n; n = n.nextSibling) if (n.nodeType === 3 && n.nodeValue.trim().length > 0) return true;
    return false;
  }
  function shownAt(el) {
    // effective opacity and visibility
    var o = 1;
    for (var e = el; e && e.nodeType === 1; e = e.parentElement) {
      var cs = getComputedStyle(e);
      if (cs.display === 'none' || cs.visibility === 'hidden') return 0;
      o *= parseFloat(cs.opacity);
      if (o < 0.06) return 0;
    }
    return o;
  }
  function drawnBox(el) {
    var r = el.getBoundingClientRect();
    var b = { l: r.left, t: r.top, r: r.right, b: r.bottom };
    for (var e = el.parentElement; e && e !== document.documentElement; e = e.parentElement) {
      var cs = getComputedStyle(e);
      if (/(auto|scroll|hidden|clip)/.test(cs.overflowY + cs.overflowX + cs.overflow)) {
        var c = e.getBoundingClientRect();
        b.l = Math.max(b.l, c.left); b.t = Math.max(b.t, c.top); b.r = Math.min(b.r, c.right); b.b = Math.min(b.b, c.bottom);
      }
      if (cs.position === 'fixed') break;
    }
    b.l = Math.max(b.l, 0); b.t = Math.max(b.t, 0); b.r = Math.min(b.r, window.innerWidth); b.b = Math.min(b.b, window.innerHeight);
    return b.r - b.l > 0.5 && b.b - b.t > 0.5 ? b : null;
  }
  /** does this thing have a surface of its own (so that what is under it cannot be read through it)? */
  function solid(e) {
    if (e.hasAttribute('data-nu-mask')) return true;
    var cs = getComputedStyle(e);
    var m = /rgba?\(([^)]+)\)/.exec(cs.backgroundColor);
    var a = m ? (m[1].split(',').length === 4 ? parseFloat(m[1].split(',')[3]) : 1) : 0;
    return a > 0.5 || (cs.backdropFilter && cs.backdropFilter !== 'none') || (cs.webkitBackdropFilter && cs.webkitBackdropFilter !== 'none');
  }
  /** is something ELSE drawn over this point, hiding the element? Everything at the point, from the top down: the
   *  element (or its own inside, or what it sits in) reached first = it shows; a band, a sheet or any solid surface
   *  that is not its own ancestor reached first = it is covered */
  function hiddenAt(el, x, y) {
    var stack = document.elementsFromPoint(x, y);
    for (var i = 0; i < stack.length; i++) {
      var e = stack[i];
      if (e === el || el.contains(e)) return false;
      if (e.contains(el)) continue; // what it sits in is behind it
      if (solid(e)) return true;
    }
    return true; // not there at all at this point
  }
  /** where an element's own words are drawn (its text, not its whole box) */
  function wordBoxes(el) {
    var out = [];
    for (var n = el.firstChild; n; n = n.nextSibling) {
      if (n.nodeType !== 3 || !n.nodeValue.trim()) continue;
      var rg = document.createRange(); rg.selectNodeContents(n);
      var rs = rg.getClientRects();
      for (var k = 0; k < rs.length; k++) if (rs[k].width > 0.5 && rs[k].height > 0.5) out.push(rs[k]);
    }
    return out;
  }
  function describe(el) {
    var cls = typeof el.className === 'string' ? el.className : (el.getAttribute('class') || '');
    return el.tagName.toLowerCase() + (cls ? '.' + cls.trim().split(/\s+/).slice(0, 3).join('.') : '') + (el.getAttribute('data-nu') ? '[' + el.getAttribute('data-nu') + ']' : '');
  }

  function audit() {
    var I = insets();
    var top = I.st, bottom = I.vh - I.sb;
    var bad = [], checked = 0;
    var all = qa('body *');
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (el.closest('video, [data-nu-mask], script, style')) continue;
      var press = el.matches(PRESS), words = hasOwnWords(el);
      if (!press && !words) continue;
      if (shownAt(el) === 0) continue;
      var b = drawnBox(el);
      if (!b) continue;
      checked++;
      if (!press) {
        // words: the lines themselves, inside what is drawn of the element
        var ws = wordBoxes(el), t = Infinity, bt = -Infinity;
        for (var w = 0; w < ws.length; w++) { t = Math.min(t, ws[w].top); bt = Math.max(bt, ws[w].bottom); }
        if (t === Infinity) continue;
        b = { l: b.l, t: Math.max(b.t, t), r: b.r, b: Math.min(b.b, bt) };
        if (b.b - b.t < 0.5) continue;
      }
      var zones = [];
      if (I.st > 0 && b.t < top - 0.5) zones.push(['top', b.t, Math.min(b.b, top)]);
      if (I.sb > 0 && b.b > bottom + 0.5) zones.push(['bottom', Math.max(b.t, bottom), b.b]);
      for (var z = 0; z < zones.length; z++) {
        var y = (zones[z][1] + zones[z][2]) / 2, seen = false;
        var xs = [b.l + (b.r - b.l) * 0.5, b.l + (b.r - b.l) * 0.2, b.l + (b.r - b.l) * 0.8];
        for (var k = 0; k < xs.length; k++) if (!hiddenAt(el, xs[k], y)) { seen = true; break; }
        if (seen) bad.push({ zone: zones[z][0], what: describe(el), words: (el.innerText || el.getAttribute('aria-label') || '').replace(/\s+/g, ' ').slice(0, 40), box: [Math.round(b.l), Math.round(b.t), Math.round(b.r), Math.round(b.b)], pressable: press });
      }
    }
    // the bar: above the home indicator by at least 8 px
    var bar = q('.nu-bar'), barOut = null;
    if (bar && shownAt(bar) > 0.5) {
      var r = bar.getBoundingClientRect();
      barOut = { left: Math.round(r.left * 10) / 10, right: Math.round((I.vw - r.right) * 10) / 10, aboveHomeIndicator: Math.round((bottom - r.bottom) * 10) / 10, aboveScreenBottom: Math.round((I.vh - r.bottom) * 10) / 10 };
      if (bottom - r.bottom < 8 - 0.5) bad.push({ zone: 'bottom', what: 'the tab bar', words: 'clears the home indicator by ' + barOut.aboveHomeIndicator + ' px (8 at least)', box: [Math.round(r.left), Math.round(r.top), Math.round(r.right), Math.round(r.bottom)], pressable: true });
    }
    return { insets: I, checked: checked, bad: bad, bar: barOut };
  }

  /** the Feed's own numbers, against the design (393 wide: 46 px buttons 12 apart 12 from the edge, 22 px icons, one 16 px left edge) */
  function feedMetrics() {
    var cur = q('.nu-ui.cur'); if (!cur) return null;
    var acts = qa('.nu-act', cur).map(function (e) { return e.getBoundingClientRect(); });
    var icon = q('.nu-act svg', cur), who = q('.nu-who', cur), prog = q('.nu-prog', cur), bar = q('.nu-bar'), sub = q('.nu-sub', cur), video = q('video', cur.closest('section'));
    var vw = window.innerWidth, v = video ? video.getBoundingClientRect() : null;
    var lens = q('.nu-lens'), on = q('.nu-bar button.on'), track = q('.nu-track', cur);
    var lr = lens ? lens.getBoundingClientRect() : null, br = on ? on.getBoundingClientRect() : null;
    return {
      // the lens is on its tab (its box against the tab's own), and the bar's top is 8 px under the progress line
      lensOff: lr && br ? [Math.round((lr.left - br.left) * 10) / 10, Math.round((lr.width - br.width) * 10) / 10] : null,
      lineToBar: track && bar ? Math.round((bar.getBoundingClientRect().top - track.getBoundingClientRect().bottom) * 10) / 10 : null,
      buttons: acts.map(function (r) { return Math.round(r.width * 10) / 10 + 'x' + Math.round(r.height * 10) / 10; }),
      gaps: acts.slice(1).map(function (r, i) { return Math.round((r.top - acts[i].bottom) * 10) / 10; }),
      buttonsRight: acts.length ? Math.round((vw - acts[0].right) * 10) / 10 : null,
      icon: icon ? Math.round(icon.getBoundingClientRect().width * 10) / 10 : null,
      rowLeft: who ? Math.round(who.getBoundingClientRect().left * 10) / 10 : null,
      progressLeft: prog ? Math.round(prog.getBoundingClientRect().left * 10) / 10 : null,
      barLeft: bar ? Math.round(bar.getBoundingClientRect().left * 10) / 10 : null,
      topic: sub ? sub.textContent : null,
      picture: v ? [Math.round(v.left), Math.round(v.top), Math.round(v.right), Math.round(v.bottom)] : null,
      screen: [vw, window.innerHeight],
    };
  }

  // ── the walk ─────────────────────────────────────────────────────────────────────────────────────────────────────
  async function until(fn, ms) { var end = Date.now() + (ms || 15000); while (Date.now() < end) { try { var v = fn(); if (v) return v; } catch (e) { /* not yet */ } await sleep(150); } return null; }
  function press(el) { if (el) el.click(); return !!el; }
  function pointer(el, type, x, y) { el.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, pointerId: 7, pointerType: 'touch', isPrimary: true, clientX: x, clientY: y, button: 0 })); }
  async function settle(ms) {
    await sleep(ms || 700);
    await until(function () { return document.getAnimations().filter(function (a) { return a.playState === 'running' && a.effect && a.effect.getTiming().iterations !== Infinity; }).length === 0; }, 2500);
    await sleep(150);
    // …and whatever is open has stopped moving: a sheet still rising was measured below its place (its last row in the
    // home indicator's zone, in one run of five — the same sheet at rest is clear of it)
    var boxOf = function () { var e = q('.nu-sheetwrap.open .nu-sheet') || q('.sheet') || q('.nu-topics') || q('[data-nu="island"]'); if (!e) return ''; var r = e.getBoundingClientRect(); return [Math.round(r.top), Math.round(r.bottom), Math.round(r.left)].join(','); };
    var last = boxOf(), same = 0, end = Date.now() + 4000;
    while (same < 2 && Date.now() < end) { await sleep(220); var now = boxOf(); same = now === last ? same + 1 : 0; last = now; }
  }
  function scrollerOf(root) {
    var c = qa('*', root).filter(function (e) { var cs = getComputedStyle(e); return /(auto|scroll)/.test(cs.overflowY) && e.scrollHeight > e.clientHeight + 40; });
    return c.sort(function (a, b) { return b.clientHeight - a.clientHeight; })[0] || null;
  }

  async function walk(report, opts) {
    opts = opts || {};
    var stops = [];
    async function stop(name, extra, quick) {
      // quick: a screen that goes on by itself (the onboarding's welcome and its ending) is read as it stands
      if (quick) await sleep(quick); else await settle(opts.settle || 600);
      var a = audit();
      var rec = { name: name, insets: a.insets, checked: a.checked, bad: a.bad, bar: a.bar };
      if (extra) for (var k in extra) rec[k] = extra[k];
      stops.push(rec);
      await report(rec);
    }
    async function threeWays(name, scrollTo, extraFirst) {
      await scrollTo(0); await stop(name + '-top', extraFirst);
      await scrollTo(0.5); await stop(name + '-middle');
      await scrollTo(1); await stop(name + '-end');
      await scrollTo(0);
    }
    var doc = function (f) { window.scrollTo(0, Math.max(0, (document.documentElement.scrollHeight - window.innerHeight) * f)); return sleep(350); };
    var inside = function (el) { return function (f) { if (el) el.scrollTop = Math.max(0, (el.scrollHeight - el.clientHeight) * f); return sleep(350); }; };
    var toFeed = async function () { press(q('[data-nu-tab="feed"]')); await until(function () { return !q('.nu-page [data-nu-screen]'); }, 8000); await sleep(500); };
    var closeSheet = async function () { var x = q('.nu-sheetwrap.open .nu-x') || q('.nu-sheetwrap.open [aria-label="Close"]'); if (x) x.click(); else document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); await until(function () { return !q('.nu-sheetwrap.open'); }, 5000); await sleep(350); };
    var problems = [];
    var step = async function (name, fn) { try { await fn(); } catch (e) { problems.push(name + ': ' + String(e && e.message || e).slice(0, 140)); } };

    // 0 the onboarding, when the harness says it is due
    if (q('[data-nu-screen="onboarding"]') || opts.onboarding) {
      await step('onboarding', async function () {
        // (the onboarding of 2026-12-07: a welcome, the topics to tap, the rabbis in depth, "Your feed is ready")
        var root = await until(function () { return q('[data-nu-screen="onboarding"]'); }, 30000);
        if (!root) throw new Error('the onboarding did not come up');
        // the welcome waits for the launch screen, then goes on by itself after 1.7 s
        var wel = await until(function () { var w = q('[data-nu="ob-welcome"]'); return q('[data-nu-screen="onboarding"][data-nu-page="1"]') ? 'gone' : (w && !w.classList.contains('wait') ? w : null); }, 40000);
        if (wel && wel !== 'gone') await stop('onboarding-welcome', null, 500);
        var ob = await until(function () { return q('[data-nu-screen="onboarding"][data-nu-page="1"] [data-nu="ob-topic"]'); }, 30000);
        if (!ob) throw new Error('the topics did not come up');
        await sleep(1600);
        var sc1 = q('.nuo-p1');
        if (sc1 && sc1.scrollHeight > sc1.clientHeight + 40) await threeWays('onboarding-topics', inside(sc1)); else await stop('onboarding-topics-top');
        var tiles = qa('[data-nu="ob-topic"]');
        for (var ti = 0; ti < 3 && ti < tiles.length; ti++) { press(tiles[ti]); await sleep(200); }
        await stop('onboarding-topics-picked');
        press(q('[data-nu="ob-continue"]'));
        if (!(await until(function () { return q('[data-nu-screen="onboarding"][data-nu-page="2"] [data-nu="ob-rabbi"]'); }, 30000))) throw new Error('the rabbis did not come up');
        await sleep(1800);
        await stop('onboarding-rabbis');
        press(q('[data-nu="ob-follow"]'));
        await sleep(1900);
        await stop('onboarding-rabbis-followed');
        press(q('[data-nu="ob-continue"]'));
        if (await until(function () { return q('[data-nu="ob-ready-line"]'); }, 8000)) await stop('onboarding-ready', null, 450);
        if (!(await until(function () { return !q('[data-nu-screen="onboarding"]'); }, 20000))) throw new Error('the onboarding did not leave');
        // and the feed it opens into
        await until(function () { return q('.nu-bar'); }, 8000);
        await stop('onboarding-feed', null, 900);
      });
      if (opts.onboardingOnly) {
        var b0 = 0; for (var s0 = 0; s0 < stops.length; s0++) b0 += stops[s0].bad.length;
        return { stops: stops.length, bad: b0, problems: problems, insets: stops.length ? stops[0].insets : insets() };
      }
    }

    // 1 the Feed
    await step('feed', async function () {
      var playing = await until(function () { var v = q('.nu-ui.cur') && q('video', q('.nu-ui.cur').closest('section')); return v && !v.paused && v.currentTime > 0.3 ? v : null; }, opts.playWait || 60000);
      await stop('feed-playing', { feed: feedMetrics(), playing: !!playing });
      // THE ISLAND (nu/feed/Island.tsx): the milestone and the reminder the proxy asks for the way the owner's Ops rows
      // do, then the week's (asked for with ?recap=1, the way a tapped Sunday notice asks) — one after another, each
      // left alone: where the pill sits on this phone, that the clip plays on under it, and that it folds by itself
      if (opts.weekBanner) {
        // the week's is asked for the way the shell asks when a Sunday notice is tapped (the address's own ?recap=1 is
        // gone by now: the app tidies its address as it starts); it shows after the two the proxy asks for
        window.dispatchEvent(new Event('zerem:recap'));
        var kinds = ['milestone', 'remind', 'week'];
        for (var ki = 0; ki < kinds.length; ki++) {
          var kind = kinds[ki];
          var isl = await until(function () { return q('[data-nu="island"][data-kind="' + kind + '"].show'); }, 45000);
          if (!isl) {
            // why: the app's own note of what waits and what holds it (window.__nuIsland), and the clip as it stands
            var wv = (function () { var u = q('.nu-ui.cur'); return u ? q('video', u.closest('section')) : null; })();
            var note = window.__nuIsland ? JSON.stringify(window.__nuIsland) : 'no note (nothing waited, or the island was never asked)';
            problems.push('the island (' + kind + ') did not come — ' + note + '; clip ' + (wv ? 't=' + Math.round(wv.currentTime * 10) / 10 + ' paused=' + wv.paused + ' rs=' + wv.readyState : 'none') + '; account ' + (function () { try { return (JSON.parse(localStorage.getItem('zerem.user') || '{}').kind) || '?'; } catch (e) { return '?'; } })());
            continue;
          }
          await sleep(650);
          var curVid = function () { var u = q('.nu-ui.cur'); return u ? q('video', u.closest('section')) : null; };
          var ir = isl.getBoundingClientRect(), tr = q('.nu-top').getBoundingClientRect(), vid = curVid(), v0 = vid ? vid.currentTime : null, at0 = Date.now();
          var chip = q('.nu-flame'), tabs = q('.nu-tabs');
          var rec = { kind: kind, box: [ir.left, ir.top, ir.right, ir.bottom].map(function (x) { return Math.round(x * 10) / 10; }), rowTop: Math.round(tr.top * 10) / 10, words: isl.textContent, width: window.innerWidth,
            chipAway: chip ? parseFloat(getComputedStyle(chip).opacity) < 0.1 : null, tabsAway: tabs ? parseFloat(getComputedStyle(tabs).opacity) < 0.1 : null };
          await stop('feed-island-' + kind, { island: rec }, 50);
          var gone = await until(function () { return !q('[data-nu="island"]'); }, 12000);
          rec.leftAfterMs = gone ? Date.now() - at0 : null;
          // the clip on screen now (the one that was playing may have ended and handed over while the pill was up)
          var vid1 = curVid();
          rec.clipAdvanced = vid1 && v0 != null ? Math.round((vid1 === vid ? vid1.currentTime - v0 : vid1.currentTime) * 10) / 10 : null;
          rec.clipPaused = vid1 ? vid1.paused : null;
          await report({ name: 'feed-island-' + kind + '-left', insets: insets(), checked: 0, bad: [], island: rec });
        }
      }
      var touch = q('.nu-ui.cur .nu-touch');
      if (touch) {
        // THE CLIP REALLY MOVING first (on a slow link the feed is still loading, or has passed a clip that would not
        // start): 2× lands only on a clip that moves, and the pill leaves half a second into one
        var curV = function () { var u = q('.nu-ui.cur'); return u ? q('video', u.closest('section')) : null; };
        var pillNow = function () { var p = q('[data-nu="topic-pill"]'); return p ? Math.round(parseFloat(getComputedStyle(p).opacity) * 100) / 100 : null; };
        var mv = await until(function () { var v = curV(); return v && !v.paused && v.readyState >= 3 && v.currentTime > 1 ? v : null; }, 60000);
        await sleep(1300);
        var pillPlaying = pillNow();
        touch = q('.nu-ui.cur .nu-touch') || touch;
        var r = touch.getBoundingClientRect();
        // 2x: the right side held — the sign, the element's own rate, and how far the clip went in a second of the clock
        var rate0 = curV() ? curV().playbackRate : null;
        pointer(touch, 'pointerdown', r.left + r.width * 0.8, r.top + r.height * 0.45);
        await sleep(900);
        var vh = curV(), ta = vh ? vh.currentTime : null, wa = performance.now();
        await sleep(1000);
        var held2x = { badge: !!q('.nu-2x.on'), rate: vh ? vh.playbackRate : null, before: rate0, moving: !!mv, clipSecondsInOne: vh && ta != null ? Math.round(((vh.currentTime - ta) / ((performance.now() - wa) / 1000)) * 100) / 100 : null, pillWhilePlaying: pillPlaying };
        await stop('feed-2x-held', held2x);
        pointer(touch, 'pointerup', r.left + r.width * 0.8, r.top + r.height * 0.45);
        await sleep(700);
        stops[stops.length - 1].rateAfter = curV() ? curV().playbackRate : null;
        stops[stops.length - 1].badgeAfter = !!q('.nu-2x.on');
        await report({ name: 'feed-2x-released', insets: insets(), checked: 0, bad: [], held: stops[stops.length - 1] });
        await sleep(300);
        // a tap pauses: the topic pill is back
        pointer(touch, 'pointerdown', r.left + r.width * 0.4, r.top + r.height * 0.4);
        pointer(touch, 'pointerup', r.left + r.width * 0.4, r.top + r.height * 0.4);
        await until(function () { var p = q('[data-nu="topic-pill"]'); return p && parseFloat(getComputedStyle(p).opacity) > 0.9; }, 4000);
        await stop('feed-paused', { pill: (function () { var p = q('[data-nu="topic-pill"]'); return p ? getComputedStyle(p).opacity : null; })() });
      }
      // two saves, so My Torah has something to show
      press(q('.nu-ui.cur [data-nu="save"]')); await sleep(900);
      await stop('feed-toast');
      // the Share sheet
      if (press(q('.nu-ui.cur [data-nu="share"]'))) { await until(function () { return q('.nu-sheetwrap.open'); }, 6000); var ssc = scrollerOf(q('.nu-sheetwrap.open')) || q('.nu-sheetwrap.open .nu-sheet'); await stop('feed-share-top'); if (ssc && ssc.scrollHeight > ssc.clientHeight + 30) { await inside(ssc)(1); await stop('feed-share-end'); } await closeSheet(); }
      // Topics
      if (press(q('[data-nu="topic-pill"]'))) {
        await until(function () { return q('.nu-topics.in'); }, 20000);
        var tsc = scrollerOf(q('.nu-topics'));
        if (tsc) await threeWays('topics', inside(tsc)); else await stop('topics-top');
        press(q('.nu-topics .nu-x') || q('[data-nu="topics-close"]'));
        await until(function () { return !q('.nu-topics'); }, 8000);
      } else problems.push('topics: the topic pill could not be pressed');
      // play again
      if (touch && q('.nu-ui.cur .nu-touch')) { var t2 = q('.nu-ui.cur .nu-touch'), r2 = t2.getBoundingClientRect(); pointer(t2, 'pointerdown', r2.left + r2.width * 0.4, r2.top + r2.height * 0.4); pointer(t2, 'pointerup', r2.left + r2.width * 0.4, r2.top + r2.height * 0.4); await sleep(900); await until(function () { var p = q('[data-nu="topic-pill"]'); return !p || parseFloat(getComputedStyle(p).opacity) < 0.1; }, 4000); await stop('feed-playing-again', { pill: (function () { var p = q('[data-nu="topic-pill"]'); return p ? getComputedStyle(p).opacity : null; })() }); }
    });

    // 2 My Torah
    await step('mytorah', async function () {
      press(q('[data-nu-tab="mytorah"]'));
      if (!await until(function () { return q('[data-nu-screen="mytorah"]'); }, 30000)) throw new Error('My Torah did not open');
      await sleep(2500);
      await threeWays('mytorah', doc);
      if (press(q('[data-nu="saved-stack"]'))) { await until(function () { return q('.nu-sheetwrap.open'); }, 6000); await stop('mytorah-saved-sheet'); await closeSheet(); }
      await toFeed();
    });

    // 3 Rabbis, a rabbi's sheet, his page, Request a rabbi
    await step('rabbis', async function () {
      press(q('[data-nu-tab="rabbis"]'));
      if (!await until(function () { return q('[data-nu-screen="rabbis"] [data-nu="rabbi-row"]'); }, 45000)) throw new Error('Rabbis did not open');
      await sleep(2000);
      await threeWays('rabbis', doc);
      if (press(q('[data-nu="request-rabbi"]'))) { await until(function () { return q('.nu-sheetwrap.open'); }, 6000); await stop('rabbis-request-sheet'); await closeSheet(); }
      await doc(0.3);
      if (press(q('[data-nu="rabbi-row"]'))) {
        await until(function () { return q('.nu-sheetwrap.open'); }, 8000); await sleep(1200);
        await stop('rabbis-rabbi-sheet');
        if (press(q('.nu-sheetwrap.open [data-nu="see-all"]'))) {
          if (!await until(function () { return q('[data-nu-screen="rabbi"]'); }, 30000)) throw new Error('the rabbi page did not open');
          await sleep(2500);
          await threeWays('rabbi-page', doc);
          press(q('[data-nu="back"]')) || history.back();
          await until(function () { return q('[data-nu-screen="rabbis"]'); }, 10000);
        } else await closeSheet();
      }
      await toFeed();
    });

    // 4 Profile and its sheets
    await step('profile', async function () {
      press(q('[data-nu-tab="profile"]'));
      if (!await until(function () { return q('[data-nu-screen="profile"]'); }, 30000)) throw new Error('Profile did not open');
      await sleep(2500);
      await threeWays('profile', doc);
      var sheets = [['identity', 'profile-name-sheet'], ['downloads', 'profile-downloads-sheet']];
      for (var i = 0; i < sheets.length; i++) {
        var b = q('[data-nu="' + sheets[i][0] + '"]');
        if (b && b.matches(PRESS) && press(b)) { if (await until(function () { return q('.nu-sheetwrap.open'); }, 4000)) { await stop(sheets[i][1]); await closeSheet(); } }
      }
      await toFeed();
    });

    var bad = 0; for (var s2 = 0; s2 < stops.length; s2++) bad += stops[s2].bad.length;
    return { stops: stops.length, bad: bad, problems: problems, insets: stops.length ? stops[0].insets : insets() };
  }

  window.__nuSafe = { insets: insets, audit: audit, feedMetrics: feedMetrics, walk: walk };

  // IN THE SIMULATOR the runner's proxy answers these two paths (ship/demo/walk-safearea.sh): the walk starts itself.
  // THE WARM-UP LAUNCH (?nuprime=1): a new install draws the live interface on its first open (the switch is the
  // server's word, kept by the page for the next open) and a new Simulator's first media load can take minutes. The
  // walk's first launch only waits for a clip to move — or two and a half minutes — and says so.
  if (/[?&]nuprime=1/.test(location.search)) {
    (async function () {
      var moved = await until(function () { var vs = qa('video'); for (var i = 0; i < vs.length; i++) if (!vs[i].paused && vs[i].currentTime > 0.3) return true; return false; }, 150000);
      var on = false; try { on = localStorage.getItem('zerem.nu') === '1'; } catch (e) { /* no storage */ }
      await sleep(1500);
      fetch('/__nusafe/done', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ primed: true, clipMoved: !!moved, switchKept: on, newInterface: document.documentElement.hasAttribute('data-nu') }) }).catch(function () { return null; });
    })();
  }
  // THE INFO BLOCK'S SEVEN CASES IN THE REAL SHELL (?nucases=1; the owner's clip-title.html, 12-07): the proxy sets the
  // first seven clips of the feed to his cases (a short title, a very long one, none, no topic, a long name, a followed
  // rabbi, one not followed). Each is photographed once it has arrived and measured (the block's sizes, where the
  // picture is); the second clip's arrival is recorded from the Simulator; the long title is paused and played again;
  // the last one's Follow badge is tapped.
  if (/[?&]nucases=1/.test(location.search)) {
    var postC = function (path, body) { return fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }).catch(function () { return null; }); };
    (async function () {
      await until(function () { return document.documentElement.hasAttribute('data-nu') && q('.nu-bar'); }, 90000);
      var KEYS = ['short-title', 'long-title', 'no-title', 'no-topic', 'long-name', 'followed', 'not-followed'];
      var curUi = function () { return q('.feed-root.nu .nu-ui.cur'); };
      var curV = function () { var c = curUi(); return c ? q('video', c.closest('section')) : null; };
      var box = function (el) { if (!el) return null; var r = el.getBoundingClientRect(); return [Math.round(r.left * 10) / 10, Math.round(r.top * 10) / 10, Math.round(r.width * 10) / 10, Math.round(r.height * 10) / 10]; };
      var read = function () {
        var c = curUi(); if (!c) return null;
        var sec = c.closest('section'), v = q('video', sec), t = q('[data-nu="clip-title"]', c), n = q('.nu-name', c), tag = q('.nu-sub', c), av = q('.nu-av', c), plus = q('.nu-plus', c), info = q('[data-nu="info"]', c), rail = q('.nu-rail', c);
        var vb = v ? v.getBoundingClientRect() : null, cs = v ? getComputedStyle(v) : null;
        var nw = v && v.videoWidth || 720, nh = v && v.videoHeight || 1280;
        var k = vb ? (cs.objectFit === 'contain' ? Math.min(vb.width / nw, vb.height / nh) : Math.max(vb.width / nw, vb.height / nh)) : 0;
        var a = audit();
        return {
          insets: a.insets, bad: a.bad, checked: a.checked,
          info: box(info), photo: box(av), badge: box(plus), tag: tag ? tag.textContent : null, name: n ? n.textContent : null, nameCut: n ? n.scrollWidth > n.clientWidth + 1 : null,
          title: t ? t.textContent : null, titleLines: t ? Math.round(t.getBoundingClientRect().height / parseFloat(getComputedStyle(t).lineHeight)) : 0, titleBox: box(t), rail: box(rail),
          mode: sec.dataset.nuMode || null, fit: cs ? cs.objectFit : null, place: sec.dataset.nuInfo || null, picture: vb ? [Math.round(vb.left + (vb.width - nw * k) / 2), Math.round(vb.top + (vb.height - nh * k) / 2), Math.round(nw * k), Math.round(nh * k)] : null, screen: [innerWidth, innerHeight],
          clip: v ? { t: Math.round(v.currentTime * 10) / 10, paused: v.paused, ready: v.readyState } : null,
        };
      };
      var out = [], problems = [];
      for (var i = 0; i < KEYS.length; i++) {
        if (i > 0) {
          if (i === 1) { await postC('/__nusafe/record', { on: true }); await sleep(900); }
          var sc = q('.feed-scroll'); if (sc) sc.scrollBy({ top: innerHeight, behavior: 'smooth' });
          await sleep(1300);
        }
        // the clip moving if the runner's link gives it (the block arrives with the clip's data either way)
        var mv = await until(function () { var v = curV(); return v && !v.paused && v.currentTime > 0.4 ? v : null; }, 20000);
        await sleep(1700);
        if (i === 1) await postC('/__nusafe/record', { on: false });
        var r = read();
        if (!r) { problems.push(KEYS[i] + ': the clip was not on screen'); continue; }
        r.name = 'case-' + (i + 1) + '-' + KEYS[i]; r.caseKey = KEYS[i]; r.moving = !!mv;
        out.push(r);
        await postC('/__nusafe/stop', r);
        if (KEYS[i] === 'long-title') {
          var t0 = q('.nu-ui.cur .nu-touch');
          if (t0) { var b0 = t0.getBoundingClientRect(); pointer(t0, 'pointerdown', b0.left + b0.width * 0.5, b0.top + b0.height * 0.36); pointer(t0, 'pointerup', b0.left + b0.width * 0.5, b0.top + b0.height * 0.36); }
          await sleep(1300);
          var p = read(); if (p) { p.name = 'case-2-long-title-paused'; p.open = !!q('.nu-ui.cur .nu-info.open'); await postC('/__nusafe/stop', p); out.push(p); }
          if (t0) { var b1 = t0.getBoundingClientRect(); pointer(t0, 'pointerdown', b1.left + b1.width * 0.5, b1.top + b1.height * 0.36); pointer(t0, 'pointerup', b1.left + b1.width * 0.5, b1.top + b1.height * 0.36); }
          await sleep(1200);
        }
        if (KEYS[i] === 'not-followed') {
          var pl = q('.nu-ui.cur .nu-plus');
          if (pl) { pl.click(); await sleep(380); var tp = read(); if (tp) { tp.name = 'case-7-not-followed-tapped'; tp.badgeClass = (q('.nu-ui.cur .nu-plus') || {}).className || null; tp.ring = !!q('.nu-ui.cur .nu-avw.hit'); await postC('/__nusafe/stop', tp); out.push(tp); } await sleep(1700); var af = read(); if (af) { af.name = 'case-7-not-followed-after'; af.badgeGone = !q('.nu-ui.cur .nu-plus'); await postC('/__nusafe/stop', af); out.push(af); } }
          else problems.push('not-followed: no Follow badge to tap');
        }
      }
      await postC('/__nusafe/done', { cases: out.length, problems: problems, insets: out[0] ? out[0].insets : null, moving: out.filter(function (x) { return x.moving; }).length, bad: out.reduce(function (n, x) { return n + (x.bad ? x.bad.length : 0); }, 0) });
    })();
  }
  var AUTO_WEEK = /[?&]nuweek=1/.test(location.search);
  var AUTO_OB = /[?&]nuob=1/.test(location.search); // read now: the app tidies its address once it has started
  if (/[?&]nusafe=1/.test(location.search) || window.__nuSafeAuto) {
    var post = function (path, body) { return fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }).catch(function () { return null; }); };
    (async function () {
      await until(function () { return document.documentElement.hasAttribute('data-nu') && (q('.nu-bar') || q('[data-nu-screen="onboarding"]')); }, 90000);
      var res = await walk(function (rec) { return post('/__nusafe/stop', rec); }, { onboarding: AUTO_OB, onboardingOnly: AUTO_OB, weekBanner: AUTO_WEEK && !AUTO_OB });
      await post('/__nusafe/done', res);
    })();
  }
})();
