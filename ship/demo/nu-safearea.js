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
    // a page scrolls inside its own area since 2026-12-08 (`[data-nu-scroll]` in `.nu-page`); a build from before scrolls the document
    var doc = function (f) { var el = q('.nu-page [data-nu-scroll]'); if (el) el.scrollTop = Math.max(0, (el.scrollHeight - el.clientHeight) * f); else window.scrollTo(0, Math.max(0, (document.documentElement.scrollHeight - window.innerHeight) * f)); return sleep(350); };
    var inside = function (el) { return function (f) { if (el) el.scrollTop = Math.max(0, (el.scrollHeight - el.clientHeight) * f); return sleep(350); }; };
    var toFeed = async function () { press(q('[data-nu-tab="feed"]')); await until(function () { return !q('.nu-page [data-nu-screen]'); }, 8000); await sleep(500); };
    var closeSheet = async function () { var x = q('.nu-sheetwrap.open .nu-x') || q('.nu-sheetwrap.open [aria-label="Close"]'); if (x) x.click(); else document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); await until(function () { return !q('.nu-sheetwrap.open'); }, 5000); await sleep(350); };
    var problems = [];
    // a step that stops is photographed where it stopped (run 47916305112: "the rabbis did not come up" and no picture of what was up instead)
    var step = async function (name, fn) { try { await fn(); } catch (e) { var why = String(e && e.message || e).slice(0, 140); problems.push(name + ': ' + why); try { await report({ name: name + '-stopped', insets: insets(), checked: 0, bad: [], problem: why }); } catch (e2) {} } };

    // 0 the onboarding, when the harness says it is due
    if (q('[data-nu-screen="onboarding"]') || opts.onboarding) {
      await step('onboarding', async function () {
        // (the onboarding of 2026-12-07: a welcome, the topics to tap, the rabbis in depth, "Your feed is ready")
        var root = await until(function () { return q('[data-nu-screen="onboarding"]'); }, 30000);
        if (!root) throw new Error('the onboarding did not come up');
        // the welcome waits for the launch screen, then goes on by itself after 1.7 s
        var wel = await until(function () { var w = q('[data-nu="ob-welcome"]'); return q('[data-nu-screen="onboarding"][data-nu-page="1"]') ? 'gone' : (w && !w.classList.contains('wait') ? w : null); }, 40000);
        if (wel && wel !== 'gone') await stop('onboarding-welcome', null, 500);
        // the shell's walk holds the welcome's own timer for the photograph (see AUTO_OB below): let it go on now
        if (window.__nuReleaseWelcome) window.__nuReleaseWelcome();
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
      // THE ISLAND (nu/feed/Island.tsx): the milestone and the reminder the proxy asks for the way the owner's Ops rows
      // do, then the week's (asked for the way a tapped Sunday notice asks) — each left alone: where the pill sits on
      // this phone, that the clip plays on under it, and that it folds by itself.
      // WATCHED FROM BEFORE THE FIRST CLIP MOVES (12-07): in the real shell the milestone opens 3.2 s into the first clip
      // and the reminder a quarter of a second after it folds — a walk that first photographed the feed and then went
      // looking found the top row empty again (run 47867447484: the app had said "shown" twice, the walk saw none; its
      // own photograph of the feed has the milestone in it). So each island is measured, photographed and timed by a
      // watcher of its own, whatever the walk is doing.
      var ISL_KINDS = ['milestone', 'remind', 'week'], islSeen = {}, islWatch = null;
      var curVid = function () { var u = q('.nu-ui.cur'); return u ? q('video', u.closest('section')) : null; };
      var islMeasure = function (kind, el, rec) {
        var ir = el.getBoundingClientRect(), top = q('.nu-top'), tr = top ? top.getBoundingClientRect() : ir, chip = q('.nu-flame'), tabs = q('.nu-tabs');
        rec.kind = kind;
        rec.box = [ir.left, ir.top, ir.right, ir.bottom].map(function (x) { return Math.round(x * 10) / 10; });
        rec.rowTop = Math.round(tr.top * 10) / 10; rec.words = el.textContent; rec.width = window.innerWidth;
        rec.chipAway = chip ? parseFloat(getComputedStyle(chip).opacity) < 0.1 : null;
        rec.tabsAway = tabs ? parseFloat(getComputedStyle(tabs).opacity) < 0.1 : null;
      };
      if (opts.weekBanner) {
        islWatch = setInterval(function () {
          ISL_KINDS.forEach(function (kind) {
            var sel = '[data-nu="island"][data-kind="' + kind + '"]', el = q(sel), st = islSeen[kind];
            if (el && !st && el.classList.contains('show')) {
              st = islSeen[kind] = { rec: {}, at0: Date.now() + 650, vid: curVid(), v0: null, left: false };
              islMeasure(kind, el, st.rec);
              st.v0 = st.vid ? st.vid.currentTime : null;
              // 650 ms in it is open and at rest: its place, and the photograph
              setTimeout(function () {
                var e2 = q(sel);
                if (e2) { islMeasure(kind, e2, st.rec); st.vid = curVid(); st.v0 = st.vid ? st.vid.currentTime : null; }
                var au = audit(), r2 = { name: 'feed-island-' + kind, insets: au.insets, checked: au.checked, bad: au.bad, bar: au.bar, island: st.rec };
                stops.push(r2);
                report(r2);
              }, 650);
            } else if (!el && st && !st.left) {
              st.left = true;
              st.rec.leftAfterMs = Date.now() - st.at0;
              // the clip on screen now (the one that was playing may have ended and handed over while the pill was up)
              var v1 = curVid();
              st.rec.clipAdvanced = v1 && st.v0 != null ? Math.round((v1 === st.vid ? v1.currentTime - st.v0 : v1.currentTime) * 10) / 10 : null;
              st.rec.clipPaused = v1 ? v1.paused : null;
              // (no photograph of the empty row: the camera is kept free for the next island's)
              report({ name: 'feed-island-' + kind + '-left', insets: insets(), checked: 0, bad: [], island: st.rec, noshot: true });
            }
          });
        }, 100);
      }
      var playing = await until(function () { var v = q('.nu-ui.cur') && q('video', q('.nu-ui.cur').closest('section')); return v && !v.paused && v.currentTime > 0.3 ? v : null; }, opts.playWait || 60000);
      await stop('feed-playing', { feed: feedMetrics(), playing: !!playing });
      if (opts.weekBanner) {
        // the week's is asked for the way the shell asks when a Sunday notice is tapped (the address's own ?recap=1 is
        // gone by now: the app tidies its address as it starts); it shows after the two the proxy asks for
        window.dispatchEvent(new Event('zerem:recap'));
        // all three, each in its own time (3 s, 5 s, 6 s and their folds), on a clip that is 3.2 s in
        await until(function () { return ISL_KINDS.every(function (k) { return islSeen[k] && islSeen[k].left; }); }, 75000);
        clearInterval(islWatch);
        for (var ki = 0; ki < ISL_KINDS.length; ki++) {
          var kind = ISL_KINDS[ki], seen = islSeen[kind];
          if (seen && seen.left) continue;
          // why: the app's own note of what waits and what holds it (window.__nuIsland), and the clip as it stands
          var wv = curVid();
          var note = window.__nuIsland ? JSON.stringify(window.__nuIsland) : 'no note (nothing waited, or the island was never asked)';
          problems.push('the island (' + kind + ') ' + (seen ? 'came and did not leave' : 'did not come') + ' — ' + note + '; clip ' + (wv ? 't=' + Math.round(wv.currentTime * 10) / 10 + ' paused=' + wv.paused + ' rs=' + wv.readyState : 'none'));
        }
      }
      var touch = q('.nu-ui.cur .nu-touch');
      if (touch) {
        // THE CLIP REALLY MOVING first (on a slow link the feed is still loading, or has passed a clip that would not
        // start): 2× lands only on a clip that moves, and the pill leaves half a second into one
        var curV = function () { var u = q('.nu-ui.cur'); return u ? q('video', u.closest('section')) : null; };
        var pillNow = function () { var p = q('[data-nu="topic-pill"]'); return p ? Math.round(parseFloat(getComputedStyle(p).opacity) * 100) / 100 : null; };
        // (and one with six seconds left to run: held at its very end the clip starts over inside the measured second —
        // run 47916305112 read "−41 s of clip a second" after the islands' seventeen seconds had used the first clip up)
        var mv = await until(function () { var v = curV(); return v && !v.paused && v.readyState >= 3 && v.currentTime > 1 && !(v.duration - v.currentTime < 6) ? v : null; }, 60000);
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
  // THE INFO BLOCK'S SEVEN CASES IN THE REAL SHELL (?nucases=1; the owner's clip-title.html and his layout correction,
  // 12-07): the proxy sets the first seven clips of the feed to his cases (a short title, a very long one, none, no
  // topic, a long name, a followed rabbi, one not followed). Each is photographed about a second after it arrives and
  // measured: WHERE the block's top-left corner and the three buttons are (the same point on every clip), where the
  // picture is (the screen's width, its natural height, near-black around it), the tag clear of the name, the title on
  // one line. The first five arrive in one Simulator recording. The long title is opened with "more" and closed with
  // "less", then paused and played again; a clip whose own text is under the block is photographed again at 5 s (the
  // block has left, the buttons have not); the last one's Follow badge is tapped.
  if (/[?&]nucases=1/.test(location.search)) {
    var postC = function (path, body) { return fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }).catch(function () { return null; }); };
    (async function () {
      await until(function () { return document.documentElement.hasAttribute('data-nu') && q('.nu-bar'); }, 90000);
      var KEYS = ['short-title', 'long-title', 'no-title', 'no-topic', 'long-name', 'followed', 'not-followed'];
      var curUi = function () { return q('.feed-root.nu .nu-ui.cur'); };
      var curV = function () { var c = curUi(); if (!c) return null; var sec = c.closest('section'); return q('video.clipvideo.ready', sec) || q('video', sec); };
      var r1 = function (x) { return Math.round(x * 10) / 10; };
      var box = function (el) { if (!el) return null; var r = el.getBoundingClientRect(); return [r1(r.left), r1(r.top), r1(r.width), r1(r.height)]; };
      var read = function () {
        var c = curUi(); if (!c) return null;
        var sec = c.closest('section'), v = curV(), t = q('[data-nu="clip-title"]', c), n = q('.nu-name', c), tag = q('.nu-sub', c), av = q('.nu-av', c), plus = q('.nu-plus', c), info = q('[data-nu="info"]', c), rail = q('.nu-rail', c), more = q('.nu-more', c), media = q('.media', sec), amb = q('.bh-ambient', sec), track = q('.nu-track', c);
        var cs = v ? getComputedStyle(v) : null;
        var a = audit();
        var acts = []; var al = c.querySelectorAll('.nu-act'); for (var k = 0; k < al.length; k++) acts.push(box(al[k]));
        return {
          insets: a.insets, bad: a.bad, checked: a.checked,
          info: box(info), infoOpacity: info ? Number(getComputedStyle(info).opacity) : null, open: !!(info && info.classList.contains('open')), exp: !!(info && info.classList.contains('exp')),
          photo: box(av), badge: box(plus), tag: tag ? tag.textContent : null, tagGap: tag && n ? r1(n.getBoundingClientRect().top - tag.getBoundingClientRect().bottom) : null,
          name: n ? n.textContent : null, nameCut: n ? n.scrollWidth > n.clientWidth + 1 : null,
          title: t ? t.textContent : null, titleLines: t ? Math.round(t.getBoundingClientRect().height / parseFloat(getComputedStyle(t).lineHeight)) : 0, titleCut: t ? t.scrollWidth > t.clientWidth + 1 : null, titleBox: box(t), more: more ? more.textContent : null,
          rail: box(rail), railOpacity: rail ? Number(getComputedStyle(rail).opacity) : null, buttons: acts, line: box(track),
          picture: box(v), stream: v ? [v.videoWidth, v.videoHeight] : null, fit: cs ? cs.objectFit : null, ground: media ? getComputedStyle(media).backgroundColor : null, ambient: amb ? getComputedStyle(amb).display : 'none',
          covers: sec.dataset.nuCovers || null, screen: [innerWidth, innerHeight],
          clip: v ? { t: r1(v.currentTime), paused: v.paused, ready: v.readyState } : null,
        };
      };
      // the clip that is "current" is the one on the screen (the app can open on its stored page with its place not yet
      // taken: the first reading of the notch walk was of a section nineteen screens down)
      await until(function () { var c0 = curUi(); if (!c0) return null; var r0 = c0.getBoundingClientRect(); return Math.abs(r0.top) < 2 ? c0 : null; }, 20000);
      var out = [], problems = [], shot5 = 0;
      var stop = async function (rec, name) { rec.name = name; out.push(rec); await postC('/__nusafe/stop', rec); };
      var tapPicture = function () { var t0 = q('.nu-ui.cur .nu-touch'); if (!t0) return; var b0 = t0.getBoundingClientRect(); pointer(t0, 'pointerdown', b0.left + b0.width * 0.3, b0.top + b0.height * 0.22); pointer(t0, 'pointerup', b0.left + b0.width * 0.3, b0.top + b0.height * 0.22); };
      // a touch on the lower half that is nobody's tap: on a clip whose own text is under the block it brings the block back for 3 s
      var wakeBlock = function () { var f = q('.feed-root.nu'); if (!f) return; try { f.dispatchEvent(new PointerEvent('pointerdown', { clientX: 8, clientY: innerHeight * 0.8, bubbles: true })); f.dispatchEvent(new PointerEvent('pointerup', { clientX: 8, clientY: innerHeight * 0.8, bubbles: true })); } catch (e) { /* an older engine: the block is back on the next clip */ } };
      for (var i = 0; i < KEYS.length; i++) {
        if (i > 0) {
          // FIVE CLIPS IN A ROW, recorded from the Simulator: from before the second arrives until the fifth has
          if (i === 1) { await postC('/__nusafe/record', { on: true }); await sleep(900); }
          var sc = q('.feed-scroll'); if (sc) sc.scrollBy({ top: innerHeight, behavior: 'smooth' });
          await sleep(1300);
        }
        // the clip moving if the runner's link gives it (the block arrives with the clip's data either way)
        var mv = await until(function () { var v = curV(); return v && !v.paused && v.currentTime > 0.4 ? v : null; }, 8000);
        await sleep(1000);
        var r = read();
        if (!r) { problems.push(KEYS[i] + ': the clip was not on screen'); continue; }
        r.caseKey = KEYS[i]; r.moving = !!mv;
        await stop(r, 'case-' + (i + 1) + '-' + KEYS[i]);
        if (i === 4) { await sleep(2200); await postC('/__nusafe/record', { on: false }); }
        // RULE 4: this clip's own text is under the block — at 5 s the block has left (not moved), the buttons stay
        if (r.covers === '1' && mv && shot5 < 2 && KEYS[i] !== 'long-title') {
          await until(function () { var v = curV(); return v && v.currentTime >= 5.3 ? v : null; }, 9000);
          await sleep(300);
          var f5 = read(); if (f5) { f5.caseKey = KEYS[i]; shot5++; await stop(f5, 'case-' + (i + 1) + '-' + KEYS[i] + '-5s'); }
          wakeBlock(); await sleep(500);
        }
        if (KEYS[i] === 'long-title') {
          wakeBlock(); await sleep(300);
          var mb = q('.nu-ui.cur .nu-more');
          if (mb) {
            mb.click(); await sleep(1400);
            var mo = read(); if (mo) await stop(mo, 'case-2-long-title-more');
            var lb = q('.nu-ui.cur .nu-more'); if (lb) lb.click(); await sleep(1100);
            var le = read(); if (le) await stop(le, 'case-2-long-title-less');
          } else problems.push('long-title: no "more" to tap');
          tapPicture();
          await sleep(1300);
          var p = read(); if (p) await stop(p, 'case-2-long-title-paused');
          tapPicture();
          await sleep(1200);
        }
        if (KEYS[i] === 'not-followed') {
          wakeBlock(); await sleep(300);
          var pl = q('.nu-ui.cur .nu-plus');
          if (pl) { pl.click(); await sleep(380); var tp = read(); if (tp) { tp.badgeClass = (q('.nu-ui.cur .nu-plus') || {}).className || null; tp.ring = !!q('.nu-ui.cur .nu-avw.hit'); await stop(tp, 'case-7-not-followed-tapped'); } await sleep(1700); wakeBlock(); await sleep(300); var af = read(); if (af) { af.badgeGone = !q('.nu-ui.cur .nu-plus'); await stop(af, 'case-7-not-followed-after'); } }
          else problems.push('not-followed: no Follow badge to tap');
        }
      }
      // THE SAME POINT IN ALL SEVEN: the block's top-left corner and size, the three buttons
      var seven = out.filter(function (x) { return /^case-\d-[a-z-]+$/.test(x.name) && !/-(5s|more|less|paused|tapped|after)$/.test(x.name); });
      var flat = function (x) { return (x.info || []).concat(x.rail || []).concat([].concat.apply([], x.buttons || [])); };
      var spread = 0;
      for (var s7 = 1; s7 < seven.length; s7++) { var f0 = flat(seven[0]), f1 = flat(seven[s7]); for (var z = 0; z < Math.max(f0.length, f1.length); z++) spread = Math.max(spread, Math.abs((f0[z] || 0) - (f1[z] || 0))); }
      if (seven.length < KEYS.length) problems.push('only ' + seven.length + ' of the seven cases were read');
      if (spread > 0.3) problems.push('the block or the buttons were not at one place: ' + spread + ' px apart between cases');
      await postC('/__nusafe/done', { pass: 'cases', cases: out.length, seven: seven.length, spread: spread, block: seven[0] ? seven[0].info : null, buttons: seven[0] ? seven[0].buttons : null, problems: problems, insets: out[0] ? out[0].insets : null, moving: out.filter(function (x) { return x.moving; }).length, bad: out.reduce(function (n, x) { return n + (x.bad ? x.bad.length : 0); }, 0) });
    })();
  }
  // THE TAB BAR NEVER MOVES, IN THE REAL SHELL, UNDER A REAL FINGER (?nubar=1; the owner, 2026-12-08: "When I scroll
  // the Profile page, the floating bottom bar rides UP the screen … A black strip appears underneath it"). What a page
  // can read of itself does not show a web view dragging its pinned things along, so this pass has two halves:
  //   · here, in the page: on Profile, My Torah, Rabbis and a rabbi's page it asks the runner for REAL touches (idb, by
  //     way of the proxy's /__nusafe/swipe) — three slow drags, hard flicks up and down, a pull past the top, a pull
  //     past the end — while it reads the bar's box on every frame, the window's own scroll and the visual viewport;
  //     then on the Feed (a real swipe: the next clip, the bar where it was), after the app has been sent to the
  //     background and brought back, and with the keyboard up on Request a rabbi and down again;
  //   · on the runner: the Simulator's own screen is RECORDED through each page's touches (safe-<phone>-bar-<page>.mp4)
  //     and ship/demo/nu-barframes.py finds the bar in every frame of it — the proof nothing rode the scroll.
  if (/[?&]nubar=1/.test(location.search)) {
    var postB = function (path, body) { return fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }).then(function (r) { return r.ok ? r.json().catch(function () { return {}; }) : null; }).catch(function () { return null; }); };
    (async function () {
      var problems = [], pages = [], rB = function (x) { return Math.round(x * 10) / 10; };
      await until(function () { return document.documentElement.hasAttribute('data-nu') && q('.nu-bar'); }, 90000);
      await sleep(3000);
      var W = window.innerWidth, H = window.innerHeight;
      var barBox = function () { var b = q('.nu-bar'); if (!b) return null; var r = b.getBoundingClientRect(); return [rB(r.left), rB(r.top), rB(r.right), rB(r.bottom)]; };
      var sc = function () { return q('.nu-page [data-nu-scroll]'); };
      var scY = function () { var el = sc(); return el ? Math.round(el.scrollTop) : Math.round(window.scrollY); };
      var scRoom = function () { var el = sc(); return el ? el.scrollHeight - el.clientHeight : document.documentElement.scrollHeight - window.innerHeight; };
      var scTo = function (y) { var el = sc(); if (el) el.scrollTop = y; else window.scrollTo(0, y); };
      // the bar on every frame while the fingers are at work
      var watch = null;
      var startWatch = function () {
        watch = { on: true, n: 0, minTop: 1e9, maxTop: -1e9, win: 0, vv: 0 };
        (function f() {
          if (!watch.on) return;
          var b = q('.nu-bar');
          if (b) { var t = b.getBoundingClientRect().top; watch.n++; if (t < watch.minTop) watch.minTop = t; if (t > watch.maxTop) watch.maxTop = t; }
          watch.win = Math.max(watch.win, Math.abs(window.scrollY));
          var vv = window.visualViewport; if (vv) watch.vv = Math.max(watch.vv, Math.abs(vv.offsetTop), Math.abs(vv.pageTop));
          requestAnimationFrame(f);
        })();
      };
      var stopWatch = function () { watch.on = false; return { frames: watch.n, barTopLowest: rB(watch.minTop), barTopHighest: rB(watch.maxTop), windowScrolledBy: Math.round(watch.win), viewportMovedBy: Math.round(watch.vv) }; };
      var swipe = function (y1, y2, d) { return postB('/__nusafe/swipe', { x1: Math.round(W / 2), y1: Math.round(H * y1), x2: Math.round(W / 2), y2: Math.round(H * y2), duration: d }); };
      var rec = function (on, name) { return postB('/__nusafe/record', { on: on, name: name }); };
      var note = function (name, extra) { var o = { name: name, insets: insets(), checked: 0, bad: [], barBox: barBox() }; if (extra) for (var k in extra) o[k] = extra[k]; return postB('/__nusafe/stop', o); };
      var feedBar = barBox();
      var touchesWork = null, slowTouch = false, began = Date.now();
      // the pass has its minutes: a page there is no time left for is said, not half-walked
      var timeFor = function (name, need) { if (Date.now() - began > (380 - need) * 1000) { problems.push(name + ': not walked — the pass had no time left (' + Math.round((Date.now() - began) / 1000) + ' s gone)'); return false; } return true; };

      async function fingers(name) {
        var out = { name: name, before: barBox(), room: scRoom(), moved: 0, swipes: 0 };
        await rec(true, 'bar-' + name);
        await sleep(900);
        startWatch();
        var go = async function (y1, y2, d, rest) { var y0 = scY(); var r = await swipe(y1, y2, d); out.swipes++; if (r === null || (r && r.error)) { out.touch = (r && r.error) || 'the runner did not answer'; } if (r && r.ms) { out.touchMs = Math.max(out.touchMs || 0, r.ms); slowTouch = slowTouch || r.ms > 3500; } await sleep(rest); if (scY() !== y0) out.moved++; };
        // slowly, top to bottom (a runner where one touch takes seconds to be delivered gets fewer of each kind: the
        // pass has ten minutes for four pages, the Feed, the keyboard and the background)
        await go(0.68, 0.34, 0.9, 500);
        for (var i = 0; i < (slowTouch ? 0 : 3); i++) await go(0.68, 0.34, 0.9, 500);
        // flicked hard, up and down, several times
        for (var j = 0; j < (slowTouch ? 1 : 3); j++) await go(0.72, 0.2, 0.07, 650);
        for (var k = 0; k < (slowTouch ? 1 : 3); k++) await go(0.28, 0.8, 0.07, 650);
        for (var m = 0; m < (slowTouch ? 0 : 2); m++) { await go(0.72, 0.2, 0.07, 300); await go(0.28, 0.8, 0.07, 300); }
        // pulled past the top (the bounce)
        scTo(0); await sleep(300);
        await go(0.3, 0.82, 0.45, 900); if (!slowTouch) await go(0.3, 0.82, 0.25, 1100);
        // …and past the end
        scTo(scRoom()); await sleep(400);
        out.atEnd = scY();
        await go(0.72, 0.2, 0.45, 900); if (!slowTouch) await go(0.72, 0.2, 0.25, 1300);
        await sleep(900);
        out.watch = stopWatch();
        out.after = barBox();
        // the very bottom of the page, at rest: the last row above the bar, nothing under it. A list that loads more as
        // its end is reached (a rabbi's clips) is followed to its real end — six times at most; one still growing after
        // that has no last row yet, and is said so, not judged (the first notch walk measured "the last row" 2,000 px
        // under the screen: the rows that had just arrived)
        var grew = 0, roomWas = -1;
        while (grew < 6 && scRoom() !== roomWas) { roomWas = scRoom(); scTo(roomWas); await sleep(1100); grew++; }
        out.stillLoading = scRoom() !== roomWas;
        scTo(scRoom()); await sleep(700);
        var el = sc(), last = null;
        if (el) qa('*', el).forEach(function (e) { if (e.children.length && !hasOwnWords(e) && !/^(BUTTON|A|IMG|INPUT)$/.test(e.tagName)) return; if (shownAt(e) < 0.06) return; var r = e.getBoundingClientRect(); if (r.width < 2 || r.height < 2) return; if (!last || r.bottom > last.bottom) last = { bottom: rB(r.bottom), what: (e.innerText || e.getAttribute('aria-label') || e.tagName).replace(/\s+/g, ' ').slice(0, 30) }; });
        out.last = out.stillLoading ? null : last;
        out.band = qa('.nu-safe-bottom').filter(function (e) { return e.getBoundingClientRect().height > 0; }).length;
        out.documentHeight = [document.documentElement.scrollHeight, window.innerHeight];
        await rec(false, 'bar-' + name);
        await note('bar-' + name + '-end', { page: out });
        scTo(0);
        if (touchesWork === null) touchesWork = out.moved > 0;
        if (!out.moved) problems.push(name + ': the touches moved nothing (' + (out.touch || 'no scroll after ' + out.swipes + ' swipes') + ')');
        var same = function (a, b) { return a && b && Math.abs(a[0] - b[0]) < 0.6 && Math.abs(a[1] - b[1]) < 0.6 && Math.abs(a[2] - b[2]) < 0.6 && Math.abs(a[3] - b[3]) < 0.6; };
        if (!same(out.before, feedBar) || !same(out.after, feedBar)) problems.push(name + ': the bar is at ' + JSON.stringify(out.before) + ' / ' + JSON.stringify(out.after) + ', on the Feed at ' + JSON.stringify(feedBar));
        if (out.watch.barTopHighest - out.watch.barTopLowest > 0.6) problems.push(name + ': the bar\'s box moved between ' + out.watch.barTopLowest + ' and ' + out.watch.barTopHighest);
        if (out.watch.windowScrolledBy || out.watch.viewportMovedBy) problems.push(name + ': the window scrolled by ' + out.watch.windowScrolledBy + ', the viewport moved by ' + out.watch.viewportMovedBy);
        if (out.band) problems.push(name + ': a band stands under the home indicator');
        if (out.last && feedBar && out.last.bottom > feedBar[1] + 0.6) problems.push(name + ': "' + out.last.what + '" ends at ' + out.last.bottom + ', under the bar (' + feedBar[1] + ')');
        pages.push(out);
      }
      var open = async function (tab, screen) { press(q('[data-nu-tab="' + tab + '"]')); if (!await until(function () { return q('[data-nu-screen="' + screen + '"]'); }, 40000)) throw new Error(screen + ' did not open'); await sleep(2800); };
      var toFeedB = async function () { press(q('[data-nu-tab="feed"]')); await until(function () { return !q('.nu-page [data-nu-screen]'); }, 8000); await sleep(700); };
      var stepB = async function (name, fn) { try { await fn(); } catch (e) { problems.push(name + ': ' + String(e && e.message || e).slice(0, 140)); } };

      await stepB('profile', async function () { await open('profile', 'profile'); await fingers('profile'); });
      await stepB('mytorah', async function () { if (!timeFor('mytorah', 90)) return; await open('mytorah', 'mytorah'); await fingers('mytorah'); });
      await stepB('rabbis', async function () {
        press(q('[data-nu-tab="rabbis"]'));
        if (!await until(function () { return q('[data-nu-screen="rabbis"] [data-nu="rabbi-row"]'); }, 45000)) throw new Error('Rabbis did not open');
        await sleep(2200);
        if (timeFor('rabbis', 90)) await fingers('rabbis');
        // e (the keyboard): Request a rabbi's field, pressed by a real finger; the bar is where it was once it is down
        if (press(q('[data-nu="request-rabbi"]'))) {
          await until(function () { return q('.nu-sheetwrap.open input, .nu-sheetwrap.open textarea'); }, 8000);
          await sleep(900);
          var field = q('.nu-sheetwrap.open input, .nu-sheetwrap.open textarea'), kb = { field: !!field };
          if (field) {
            var fr = field.getBoundingClientRect(), vh0 = window.visualViewport ? window.visualViewport.height : H;
            await postB('/__nusafe/tap', { x: Math.round(fr.left + fr.width / 2), y: Math.round(fr.top + fr.height / 2) });
            await sleep(2200);
            kb.focused = document.activeElement === field;
            kb.viewportWith = window.visualViewport ? Math.round(window.visualViewport.height) : null;
            kb.keyboardShown = kb.viewportWith != null && kb.viewportWith < vh0 - 80;
            await note('bar-keyboard-up', { keyboard: kb });
            field.blur(); await sleep(1500);
          }
          var x = q('.nu-sheetwrap.open .nu-x') || q('.nu-sheetwrap.open [aria-label="Close"]'); if (x) x.click(); else document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
          await until(function () { return !q('.nu-sheetwrap.open'); }, 6000); await sleep(1200);
          kb.barAfter = barBox(); kb.windowAfter = Math.round(window.scrollY); kb.viewportAfter = window.visualViewport ? [Math.round(window.visualViewport.offsetTop), Math.round(window.visualViewport.height)] : null;
          pages.push({ name: 'keyboard', keyboard: kb });
          if (!kb.barAfter || Math.abs(kb.barAfter[1] - feedBar[1]) > 0.6) problems.push('after the keyboard the bar is at ' + JSON.stringify(kb.barAfter));
          await note('bar-keyboard-down', { keyboard: kb });
        } else problems.push('no Request a rabbi to open');
        // b: a rabbi's own page
        scTo(Math.round(scRoom() * 0.3)); await sleep(400);
        if (press(q('[data-nu="rabbi-row"]'))) {
          await until(function () { return q('.nu-sheetwrap.open'); }, 8000); await sleep(1200);
          if (press(q('.nu-sheetwrap.open [data-nu="see-all"]'))) {
            if (!await until(function () { return q('[data-nu-screen="rabbi"]'); }, 30000)) throw new Error('the rabbi page did not open');
            await sleep(3000);
            if (timeFor('rabbi', 90)) await fingers('rabbi');
            press(q('[data-nu="back"]')) || history.back();
            await until(function () { return q('[data-nu-screen="rabbis"]'); }, 10000);
          } else problems.push('the rabbi\'s sheet has no way to his page');
        } else problems.push('no rabbi to open');
      });
      // d: the Feed — a real swipe goes to the next clip, and the bar is where it is on the pages
      await stepB('feed', async function () {
        if (!timeFor('feed', 40)) return;
        await toFeedB();
        var idx = function () { var s = q('.feed-scroll'); return s ? Math.round(s.scrollTop / window.innerHeight) : null; };
        var i0 = idx(), f = { before: barBox(), index: i0 };
        await rec(true, 'bar-feed'); await sleep(700);
        startWatch();
        await swipe(0.7, 0.25, 0.12); await sleep(2200);
        f.indexAfter = idx();
        await swipe(0.7, 0.25, 0.12); await sleep(2200);
        f.indexAfter2 = idx();
        f.watch = stopWatch(); f.after = barBox();
        await rec(false, 'bar-feed');
        pages.push({ name: 'feed', feed: f });
        if (touchesWork !== false && !(f.indexAfter2 > i0)) problems.push('feed: two real swipes did not move the feed (' + i0 + ' → ' + f.indexAfter + ' → ' + f.indexAfter2 + ')');
        if (!f.after || Math.abs(f.after[1] - feedBar[1]) > 0.6 || f.watch.barTopHighest - f.watch.barTopLowest > 0.6) problems.push('feed: the bar moved (' + JSON.stringify(f.before) + ' → ' + JSON.stringify(f.after) + ')');
        await note('bar-feed', { feedBar: f });
      });
      // e: the app sent to the background and brought back — the bar returns to exactly the same place
      await stepB('background', async function () {
        if (!timeFor('background', 25)) return;
        await open('profile', 'profile');
        scTo(Math.round(scRoom() / 2)); await sleep(500);
        var b = { before: barBox(), hiddenSeen: false };
        var onVis = function () { if (document.visibilityState === 'hidden') b.hiddenSeen = true; };
        document.addEventListener('visibilitychange', onVis);
        await postB('/__nusafe/shell', { do: 'background' });
        await sleep(4000);
        await postB('/__nusafe/shell', { do: 'foreground' });
        await sleep(3500);
        document.removeEventListener('visibilitychange', onVis);
        b.after = barBox(); b.window = Math.round(window.scrollY);
        pages.push({ name: 'background', background: b });
        if (!b.after || !b.before || Math.abs(b.after[1] - b.before[1]) > 0.6 || Math.abs(b.after[1] - feedBar[1]) > 0.6) problems.push('after the background the bar is at ' + JSON.stringify(b.after));
        await note('bar-after-background', { background: b });
        await toFeedB();
      });
      await postB('/__nusafe/done', { pass: 'bar', feedBar: feedBar, screen: [W, H], insets: insets(), pages: pages, touchesWork: touchesWork, slowTouch: slowTouch, seconds: Math.round((Date.now() - began) / 1000), problems: problems });
    })();
  }
  var AUTO_WEEK = /[?&]nuweek=1/.test(location.search);
  var AUTO_OB = /[?&]nuob=1/.test(location.search); // read now: the app tidies its address once it has started
  // THE WELCOME'S PHOTOGRAPH IN THE SHELL (12-07): the welcome goes on by itself after 1.7 s, and the runner's camera
  // (a POST to the proxy, then simctl) is slower than that — run 47867447484's "onboarding-welcome" picture is of the
  // topics. This script runs before the app's, so in the onboarding pass it keeps every 1.7 s timer asked for until
  // the walk has its photograph, then runs them. Nothing in the app is changed; the laptop's harness never does this.
  if (AUTO_OB && /[?&]nusafe=1/.test(location.search)) {
    var st0 = window.setTimeout, kept = [], let0 = false;
    window.setTimeout = function (fn, ms) {
      if (!let0 && ms === 1700 && typeof fn === 'function' && document.querySelector('[data-nu-screen="onboarding"]')) { kept.push(fn); return st0.call(window, function () {}, 0); }
      return st0.apply(window, arguments);
    };
    window.__nuReleaseWelcome = function () {
      if (let0) return;
      let0 = true; window.setTimeout = st0;
      kept.forEach(function (fn) { try { fn(); } catch (e) { /* the app's own */ } });
    };
    // whatever happens to the walk, the app is never left held
    st0.call(window, window.__nuReleaseWelcome, 120000);
  }
  if (/[?&]nusafe=1/.test(location.search) || window.__nuSafeAuto) {
    var post = function (path, body) { return fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }).catch(function () { return null; }); };
    (async function () {
      await until(function () { return document.documentElement.hasAttribute('data-nu') && (q('.nu-bar') || q('[data-nu-screen="onboarding"]')); }, 90000);
      var res = await walk(function (rec) { return post('/__nusafe/stop', rec); }, { onboarding: AUTO_OB, onboardingOnly: AUTO_OB, weekBanner: AUTO_WEEK && !AUTO_OB });
      // which pass this was, said by the walk itself: one that ends late is never filed as the next pass's
      if (res && typeof res === 'object') res.pass = AUTO_OB ? 'onboarding' : 'main';
      await post('/__nusafe/done', res);
    })();
  }
})();
