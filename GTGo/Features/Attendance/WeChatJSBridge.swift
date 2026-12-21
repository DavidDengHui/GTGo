import Foundation
import UIKit

/// 微信定位桥 + 页面底部导航上移注入。
/// 只为可见人资 WebView 服务：模拟 WeixinJSBridge 定位（固定坐标兜底），
/// 并把页面内 fixed 底部导航上移，避免被 App 底部选项卡遮挡。
enum WeChatJSBridge {
    static let handlerName = "gtLocation"
    static let pullHandlerName = "gtPull"

    static let customPunchLocationKey = "hcm.punchCustomLocation"
    static let customPunchPlaceIDKey = "hcm.punchPlaceId"
    static let locationFavoritesKey = "fakeLocation.favorites"

    static var favoritePlaces: [Place] {
        guard let data = UserDefaults.standard.data(forKey: locationFavoritesKey),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return places.filter { $0.coordinate.isValid }
    }

    static var selectedPunchPlace: Place? {
        guard UserDefaults.standard.bool(forKey: customPunchLocationKey),
              let id = UserDefaults.standard.string(forKey: customPunchPlaceIDKey), !id.isEmpty else { return nil }
        return favoritePlaces.first { $0.id.uuidString == id }
    }

    static var usesCustomPunchLocation: Bool {
        selectedPunchPlace != nil
    }

    static var fixedCoordinate: Coordinate {
        if UserDefaults.standard.bool(forKey: customPunchLocationKey), let place = selectedPunchPlace {
            return place.coordinate
        }
        // 自定义未选中或关闭时，兜底统一为广州市越秀区中国铁路广州局集团有限公司；
        // 关闭自定义时的真实定位由原生 CoreLocation 提供，不再使用旧的 lastCoordinate。
        return .guangzhouRailway
    }

    static var shimJS: String {
        let fixed = fixedCoordinate
        let force = UserDefaults.standard.bool(forKey: customPunchLocationKey)
        return shimTemplate
            .replacingOccurrences(of: "$FIXED_LAT", with: String(format: "%.6f", fixed.latitude))
            .replacingOccurrences(of: "$FIXED_LNG", with: String(format: "%.6f", fixed.longitude))
            .replacingOccurrences(of: "$FORCE_FIXED", with: force ? "true" : "false")
    }

    /// 页面内底部导航上移 + 内容底部留白：
    /// 抬高像素取 App 标签栏的真实遮挡高度（`window.__gtgoTabInset`，
    /// 由原生在人资页 didFinish 时测量注入），只让页面底部导航刚好越过标签栏；
    /// 原生测量缺失时回退 86。内容留白只按「页面自身底部导航高度 + 间隙」计算，
    /// 不再叠加标签栏高度——让内容可以一直滚到屏幕底，透过底部标签栏的
    /// 液态玻璃看到页面；留白只加在实际可滚动的容器上，避免 html/body
    /// 双写与 SPA 内层滚动区叠加出过大空白。
    /// 页内底栏处理：人资 SPA 自带一个贴底的「首页/我的」footer，
    /// 它不透明时会在 App 标签栏后面形成一条实心白带、挡住页面透视。
    /// 这里直接隐藏该页内底栏（App 自身已有底部 Tab），让内容自然延伸到底部，
    /// 底部标签栏的液态玻璃即可完整透出页面；不再做上移/补白。
    static let bottomFixJS = """
    (function () {
      try {
        if (window.__gtgoBottomFix) { return; }
        window.__gtgoBottomFix = true;
        var st = document.createElement('style');
        st.textContent = 'html,body,#app,.el-container,.el-main{background:#ffffff!important}';
        (document.head || document.documentElement).appendChild(st);
        var apply = function () {
          var offset = Number(window.__gtgoTabInset) || 0;
          if (offset <= 0) { offset = 83; }
          // 页脚容器移出布局流，内容区延伸到屏幕底部
          var footers = document.querySelectorAll('.el-footer');
          for (var i = 0; i < footers.length; i++) {
            footers[i].style.setProperty('display', 'contents', 'important');
          }
          // 通用固定底栏 / 底部按钮：保持原样式，抬到 App 标签栏上方
          var els = document.querySelectorAll('div,nav,footer,section,button');
          var maxBarH = 0;
          for (var j = 0; j < els.length; j++) {
            var el = els[j];
            var r = el.getBoundingClientRect();
            if (r.height < 12 || r.height > innerHeight * 0.7) { continue; }
            if (r.bottom < innerHeight - 190) { continue; }
            if (r.width < 40) { continue; }
            var cs = getComputedStyle(el);
            var isFixed = cs.position === 'fixed';
            var isSticky = cs.position === 'sticky';
            var isAbsolute = cs.position === 'absolute';
            if (!isFixed && !isSticky && !isAbsolute) { continue; }
            if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) === 0) { continue; }
            // 贴底吸顶条只在其确实压到 App 标签栏区域时抬升；抬升后仍保留为底部栏计入高度
            if (isSticky && r.bottom < innerHeight - offset - 1) { continue; }
            if (r.width >= Math.min(innerWidth * 0.5, 120) && r.height <= 160 && r.bottom >= innerHeight - offset - 2) {
              maxBarH = Math.max(maxBarH, r.height);
            }
            if (isAbsolute) {
              if (Math.abs(r.bottom - innerHeight) > 14) { continue; }
              var clsName = (el.className && el.className.toString()) || '';
              var interactive = el.querySelector && el.querySelector('button,a,input,select,textarea,.el-button');
              if (!interactive && !/button|footer|foot|bar/i.test(clsName)) { continue; }
            }
            var b = parseFloat(cs.bottom) || 0;
            var lifted = el.getAttribute('data-gtgo-liftbase') != null;
            if (!lifted && !(b >= 0 && b <= 12)) {
              // 贴底附近的小型悬浮按钮（如回顶按钮）：若压到 App 标签栏，刚好上移到其上方
              if (r.height > 12 && r.height < 120 && r.width < innerWidth * 0.9 && r.bottom > innerHeight - offset - 2) {
                if (el.getAttribute('data-gtgo-floatbase') == null) {
                  el.setAttribute('data-gtgo-floatbase', String(b));
                }
                var fbase = parseFloat(el.getAttribute('data-gtgo-floatbase')) || 0;
                var overlap = Math.max(0, r.bottom - (innerHeight - offset));
                el.style.setProperty('bottom', Math.round(fbase + overlap + 4) + 'px', 'important');
              }
              continue;
            }
            if (!lifted) {
              el.setAttribute('data-gtgo-liftbase', String(b));
            }
            var base = parseFloat(el.getAttribute('data-gtgo-liftbase')) || 0;
            if (isSticky || isAbsolute) {
              // sticky/absolute 的 bottom 是相对容器/吸顶约束的偏移；
              // 先剔除已施加的抬升量得到自然位置，只抬超出 App 标签栏的那一段，
              // 避免整段加上 offset 造成底栏悬空过多留白。
              var prevShift = lifted ? Math.max(0, b - base) : 0;
              var naturalBottom = r.bottom + prevShift;
              var liftAmt = Math.max(0, naturalBottom - (innerHeight - offset));
              if (liftAmt <= 0) { continue; }
              el.style.setProperty('bottom', Math.round(base + liftAmt) + 'px', 'important');
            } else {
              el.style.setProperty('bottom', (base + offset) + 'px', 'important');
            }
          }
          // 贴底弹窗 / 底部抽屉：抬到 App 标签栏上方，避免底部按钮被标签栏遮挡
          var dlgs = document.querySelectorAll('.el-dialog, .el-message-box, .van-dialog, .el-drawer');
          for (var q = 0; q < dlgs.length; q++) {
            var dg = dlgs[q];
            if (dg.getAttribute('data-gtgo-dlglift') === '1') { continue; }
            var dgcs = getComputedStyle(dg);
            if (dgcs.position !== 'absolute' && dgcs.position !== 'fixed') { continue; }
            var dgr = dg.getBoundingClientRect();
            if (dgr.width < 100 || dgr.height < 40) { continue; }
            if (dgr.height > innerHeight - offset - 20) {
              // 全屏 / 大尺寸弹窗：底部收缩到标签栏上方，页脚操作栏完整可见
              if (dgr.height >= innerHeight * 0.7 && dgr.bottom >= innerHeight - 4) {
                dg.setAttribute('data-gtgo-dlglift', '1');
                dg.style.setProperty('bottom', offset + 'px', 'important');
              }
              continue;
            }
            if (dgr.bottom < innerHeight - 4) { continue; }
            dg.setAttribute('data-gtgo-dlglift', '1');
            dg.style.setProperty('translate', '0 -' + offset + 'px', 'important');
          }
          // 内容区底部留白：只给真正会滚动、且底部延伸到导航遮挡区的容器补足
          // 「刚好越过页内底栏 + App 标签栏」所需的高度，避免嵌套滚动区重复留白。
          var chromeTop = innerHeight - offset - maxBarH;
          var padOne = function (node) {
            if (!node || !node.style) { return; }
            var nr = node.getBoundingClientRect();
            if (nr.top > innerHeight) { return; }
            var visibleBottom = Math.min(nr.bottom, innerHeight);
            var need = Math.max(0, Math.round(visibleBottom - chromeTop));
            if (node.getAttribute('data-gtgo-padbase') == null) {
              node.setAttribute('data-gtgo-padbase', String(parseFloat(getComputedStyle(node).paddingBottom) || 0));
            }
            var pbase = parseFloat(node.getAttribute('data-gtgo-padbase')) || 0;
            var target = Math.max(pbase, need);
            if (target <= 0) {
              node.style.removeProperty('padding-bottom');
            } else {
              node.style.setProperty('padding-bottom', target + 'px', 'important');
            }
          };
          var padIfScrolling = function (node) {
            if (!node || !node.style) { return; }
            var ncs = getComputedStyle(node);
            if (ncs.display === 'none' || ncs.visibility === 'hidden') { return; }
            if (node.scrollHeight <= node.clientHeight + 8) { return; }
            padOne(node);
          };
          var scrollers = document.querySelectorAll('.plugin-scroll-content, .el-main, .flow-plugin');
          for (var k = 0; k < scrollers.length; k++) { padIfScrolling(scrollers[k]); }
          var divs = document.querySelectorAll('div,main,section');
          for (var d = 0; d < divs.length; d++) {
            var dv = divs[d];
            if (dv.clientHeight < 150 || dv.scrollHeight <= dv.clientHeight + 20) { continue; }
            if (dv.getBoundingClientRect().width < innerWidth * 0.6) { continue; }
            var dcs = getComputedStyle(dv);
            if (dcs.overflowY !== 'auto' && dcs.overflowY !== 'scroll' && dcs.overflowY !== 'overlay') { continue; }
            padIfScrolling(dv);
          }
          // 工作流/表单页底部的 返回/提交/查看审批人 操作栏位于滚动容器内，
          // 给其滚动容器追加底部留白，使操作栏完整落在 App 标签栏上方
          var wfoots = document.querySelectorAll('.hc-workflow-info-footer, [class*="workflow-info-footer"]');
          for (var wf = 0; wf < wfoots.length; wf++) {
            var wfe = wfoots[wf];
            var wfr = wfe.getBoundingClientRect();
            if (wfr.width < 100 || wfr.height < 10) { continue; }
            if (wfr.left >= innerWidth - 2 || wfr.right <= 2) { continue; }
            var wsp = wfe.parentElement;
            for (var wd = 0; wd < 8 && wsp; wd++) {
              var wcs = getComputedStyle(wsp);
              if (wcs.overflowY === 'auto' || wcs.overflowY === 'scroll' || wcs.overflowY === 'overlay') { break; }
              wsp = wsp.parentElement;
            }
            if (!wsp) { continue; }
            if (wsp.getAttribute('data-gtgo-wfbase') == null) {
              wsp.setAttribute('data-gtgo-wfbase', String(parseFloat(getComputedStyle(wsp).paddingBottom) || 0));
            }
            var wbase = parseFloat(wsp.getAttribute('data-gtgo-wfbase')) || 0;
            wsp.style.setProperty('padding-bottom', Math.max(wbase, Math.round(offset + maxBarH + 8)) + 'px', 'important');
          }
        };
        apply();
        setTimeout(apply, 250);
        setTimeout(apply, 800);
        setTimeout(apply, 1500);
        setInterval(apply, 1000);
        window.addEventListener('hashchange', function () {
          var delays = [120, 300, 600, 1000, 1600, 2400, 3500, 5000, 6500];
          for (var hi = 0; hi < delays.length; hi++) { setTimeout(apply, delays[hi]); }
        });
      } catch (e) {}
    })();
    """

    /// 顶部状态栏适配：WebView 全屏延伸到状态栏后，把页头内容整体下移
    /// 状态栏高度；蓝色背景图（absolute 的 top-background）保持贴顶，
    /// 这样背景填满状态栏区域而搜索框等元素不被灵动岛遮挡。
    static let topFixJS = """
    (function () {
      try {
        if (window.__gtgoTopFix) { return; }
        window.__gtgoTopFix = true;
        var applyRoot = function (root, inset, route) {
          var rr0 = root.getBoundingClientRect();
          if (rr0.height < 80 || rr0.width < 80) { return; }
          var cs0 = getComputedStyle(root);
          if (cs0.display === 'none' || cs0.visibility === 'hidden' || parseFloat(cs0.opacity) === 0) { return; }
          var isDocRoot = (root === document.scrollingElement || root === document.body || root === document.documentElement);
          var scrolled = (root.scrollTop || 0) + (isDocRoot ? (window.pageYOffset || 0) : 0);
          var pad = parseFloat(cs0.paddingTop) || 0;
          var minContentTop = Infinity;
          var contentTopOf = function (el) {
            var cs = getComputedStyle(el);
            if (cs.display === 'none' || cs.visibility === 'hidden') { return null; }
            if (parseFloat(cs.opacity) === 0) { return null; }
            var r = el.getBoundingClientRect();
            if (cs.position === 'absolute' || cs.position === 'fixed') {
              // 顶部标签上的小徽标/角标（如待阅数字）绝对定位且比文字更靠上，
              // 排除背景图与浮层，仅把小型文字角标纳入顶部基准。
              if (r.width < 8 || r.width > 64 || r.height < 8 || r.height > 28) { return null; }
            }
            if (r.height <= 6 || r.width <= 10) { return null; }
            var ct = r.top + scrolled;
            if (ct < -8 || ct > 420) { return null; }
            if (r.right <= 2 || r.left >= innerWidth - 2) { return null; }
            return ct;
          };
          // 同时比较搜索框/输入框与普通文字，取最高的可见内容作为基准，
          // 保证标题、搜索框等都不会被状态栏遮挡。
          var picked = root.querySelectorAll('input, [class*="search"], [contenteditable]');
          for (var i = 0; i < picked.length && i < 40; i++) {
            var ct = contentTopOf(picked[i]);
            if (ct != null && ct < minContentTop) { minContentTop = ct; }
          }
          var nodes = root.querySelectorAll('span,p,div,li,h1,h2,h3,strong,button,a,header');
          for (var j = 0; j < nodes.length && j < 800; j++) {
            var nd = nodes[j];
            var hasOwnText = false;
            for (var n = 0; n < nd.childNodes.length; n++) {
              var child = nd.childNodes[n];
              if (child.nodeType === 3 && (child.textContent || '').trim().length) { hasOwnText = true; break; }
            }
            if (!hasOwnText) { continue; }
            var nct = contentTopOf(nd);
            if (nct != null && nct < minContentTop) { minContentTop = nct; }
          }
          if (!isFinite(minContentTop)) { return; }
          var desired = Math.max(0, Math.round(pad + inset - minContentTop));
          if (Math.abs(desired - pad) < 0.5) {
            if (desired === 0 && pad !== 0) { root.style.removeProperty('padding-top'); }
            return;
          }
          if (desired === 0) {
            root.style.removeProperty('padding-top');
          } else {
            root.style.setProperty('padding-top', desired + 'px', 'important');
          }
        };
        var apply = function () {
          var inset = Number(window.__gtgoTopInset) || 0;
          if (inset <= 0) { return; }
          var route = location.href;
          // 页面已经被用户滚动时冻结顶部留白计算：此前按视口 top 估算会把
          // 滚动后的内容误判为「更靠上」，每秒继续加 padding-top，导致越滚越空。
          var pageScrolled = (function () {
            try {
              if ((window.pageYOffset || 0) > 1) { return true; }
              var se = document.scrollingElement || document.documentElement;
              if (se && (se.scrollTop || 0) > 1) { return true; }
              if (document.body && (document.body.scrollTop || 0) > 1) { return true; }
              var sc = document.querySelectorAll('.plugin-scroll-content, .el-main, .flow-plugin, .home-widget-box, .hc-list-container, .hc-workflow-info-body-form, .model-view-container, main, section, article, div');
              for (var si = 0; si < sc.length; si++) {
                var scel = sc[si];
                if (!scel || (scel.scrollTop || 0) <= 1) { continue; }
                var scr = scel.getBoundingClientRect();
                if (scr.width > innerWidth * 0.4 && scr.height > 60 && scr.bottom > 0 && scr.top < innerHeight) { return true; }
              }
            } catch (e) {}
            return false;
          })();
          if (!pageScrolled) {
          // SPA 会保留多个页面容器，必须对每个可见滚动根分别适配，不能只取第一个；
          // 若 el-main 内已有可见的 plugin-scroll-content，只在最内层根补顶部留白，
          // 避免外层把顶部背景图一起推离屏幕顶端。
          var allRoots = document.querySelectorAll('.plugin-scroll-content, .el-main');
          for (var r = 0; r < allRoots.length; r++) {
            var root = allRoots[r];
            if (root.classList && root.classList.contains('el-main')) {
              var innerRoots = root.querySelectorAll('.plugin-scroll-content');
              var hasInner = false;
              for (var ir = 0; ir < innerRoots.length; ir++) {
                var irr = innerRoots[ir].getBoundingClientRect();
                if (innerRoots[ir].getClientRects().length && irr.height > 80) { hasInner = true; break; }
              }
              if (hasInner) {
                // 外层已由内层接管：清理可能残留的外层顶部留白
                if (root.style.paddingTop) {
                  root.style.removeProperty('padding-top');
                }
                continue;
              }
            }
            applyRoot(root, inset, route);
          }
          // 顶部背景图保持贴屏幕最顶端，不随顶部内容留白下移
          var bgImgs = document.querySelectorAll('.top-background, img.top-background');
          for (var bg = 0; bg < bgImgs.length; bg++) {
            bgImgs[bg].style.setProperty('top', '0px', 'important');
          }
          // 兜底：顶部内容不在滚动根内（SPA teleport 面板等）时，给其顶层容器补顶部留白
          var tlNodes = window.__gtgoTopLevelNodes || [];
          var tlRoute = window.__gtgoTopLevelRoute || "";
          if (tlRoute !== route) {
            for (var q = 0; q < tlNodes.length; q++) {
              tlNodes[q].style.removeProperty('padding-top');
              tlNodes[q].removeAttribute('data-gtgo-tlbase');
            }
            tlNodes = [];
            window.__gtgoTopLevelNodes = tlNodes;
            window.__gtgoTopLevelRoute = route;
          }
          var minTopAll = Infinity;
          var topEl = null;
          var allEls = document.querySelectorAll('input,textarea,[contenteditable],span,p,div,button,a,li,h1,h2,strong');
          for (var g = 0; g < allEls.length && g < 2500; g++) {
            var ge = allEls[g];
            var gcs = getComputedStyle(ge);
            if (gcs.position === 'absolute' || gcs.position === 'fixed') { continue; }
            if (gcs.display === 'none' || gcs.visibility === 'hidden' || parseFloat(gcs.opacity) === 0) { continue; }
            var gIsInput = (ge.tagName === 'INPUT' || ge.tagName === 'TEXTAREA' || ge.getAttribute('contenteditable') === 'true');
            var gOwn = false;
            if (!gIsInput) {
              for (var gn = 0; gn < ge.childNodes.length; gn++) {
                var gc = ge.childNodes[gn];
                if (gc.nodeType === 3 && (gc.textContent || '').trim().length) { gOwn = true; break; }
              }
            }
            if (!gIsInput && !gOwn) { continue; }
            var gr = ge.getBoundingClientRect();
            if (gr.height < 8 || gr.width < 20 || gr.top < -2 || gr.top > 250) { continue; }
            if (gr.left >= innerWidth - 2 || gr.right <= 2) { continue; }
            if (gr.top < minTopAll) { minTopAll = gr.top; topEl = ge; }
          }
          // 若顶部内容位于 fixed/absolute 全屏壳内，普通父级 padding 无法移动它，
          // 交给下方的全屏壳适配；先清理此前可能加在顶层节点上的 padding。
          var inFixedShell = false;
          if (topEl) {
            var shellScan = topEl;
            for (var ss = 0; ss < 10 && shellScan && shellScan !== document.body; ss++) {
              var scs = getComputedStyle(shellScan);
              if (scs.position === 'fixed' || scs.position === 'absolute') {
                var srect = shellScan.getBoundingClientRect();
                if (srect.height > innerHeight * 0.5 && srect.width > innerWidth * 0.8) {
                  inFixedShell = true;
                  break;
                }
              }
              shellScan = shellScan.parentElement;
            }
          }
          if (inFixedShell || !topEl || minTopAll >= inset - 1 || topEl.closest('.plugin-scroll-content, .el-main')) {
            for (var tr = 0; tr < tlNodes.length; tr++) {
              tlNodes[tr].style.removeProperty('padding-top');
              tlNodes[tr].removeAttribute('data-gtgo-tlbase');
            }
            tlNodes = [];
            window.__gtgoTopLevelNodes = tlNodes;
          } else if (topEl) {
            var node = topEl;
            while (node.parentElement && node.parentElement !== document.body
                   && node.parentElement !== document.documentElement
                   && node.parentElement.id !== 'app') {
              node = node.parentElement;
            }
            if (node && node !== document.body && node.id !== 'app') {
              var nodeKey = route + "|" + Math.round(minTopAll);
              if (node.getAttribute('data-gtgo-tlroute') !== nodeKey) {
                node.style.removeProperty('padding-top');
                node.setAttribute('data-gtgo-tlroute', nodeKey);
                node.setAttribute('data-gtgo-tlbase', String(minTopAll));
                if (tlNodes.indexOf(node) < 0) { tlNodes.push(node); }
              }
              var tlBase = parseFloat(node.getAttribute('data-gtgo-tlbase') || '');
              if (!isFinite(tlBase)) { tlBase = minTopAll; }
              var tlNeeded = Math.max(0, Math.round(inset - tlBase));
              if (tlNeeded > 0) {
                node.style.setProperty('padding-top', tlNeeded + 'px', 'important');
              }
            }
          }
          // 旧版 Angular 页面的绝对定位顶栏 .operates：下移到状态栏下方，
          // 并给配套内容滚动区追加同样的顶部留白（原留白刚好等于顶栏高度）
          var auiBars = document.querySelectorAll('.operates');
          var auiHeaderH = 0;
          for (var a = 0; a < auiBars.length; a++) {
            var ab = auiBars[a];
            var abcs = getComputedStyle(ab);
            if (abcs.position !== 'absolute' && abcs.position !== 'fixed') { continue; }
            var abr = ab.getBoundingClientRect();
            if (abr.width < innerWidth * 0.5 || abr.height < 20 || abr.height > 200) { continue; }
            if (abr.left >= innerWidth - 2 || abr.right <= 2) { continue; }
            auiHeaderH = Math.max(auiHeaderH, abr.height);
            if (abr.top >= inset - 1) { continue; }
            ab.setAttribute('data-gtgo-auibar', '1');
            ab.style.setProperty('top', inset + 'px', 'important');
          }
          if (auiHeaderH > 0) {
            // 内容区原顶部留白即顶栏高度；顶栏下移 inset 后同步加高
            var auiContents = document.querySelectorAll('.content.for-calc-scroll');
            for (var ac = 0; ac < auiContents.length; ac++) {
              var ce = auiContents[ac];
              var cer = ce.getBoundingClientRect();
              if (cer.width < innerWidth * 0.5 || cer.height < 100) { continue; }
              if (cer.left >= innerWidth - 2 || cer.right <= 2) { continue; }
              ce.style.setProperty('padding-top', Math.round(auiHeaderH + inset) + 'px', 'important');
            }
          }
          }
          // 全屏表单弹窗（.el-dialog / 抽屉等）顶部贴屏幕：给内容加顶部内边距，
          // 标题与关闭按钮离开状态栏；底部保持由 bottomFix 收紧到标签栏上方。
          var fullDialogs = document.querySelectorAll('.el-dialog, .el-drawer, .el-message-box, .van-dialog');
          for (var fd = 0; fd < fullDialogs.length; fd++) {
            var dlg = fullDialogs[fd];
            var dlgcs = getComputedStyle(dlg);
            if (dlgcs.display === 'none' || dlgcs.visibility === 'hidden') { continue; }
            var dlgr = dlg.getBoundingClientRect();
            if (dlgr.width < innerWidth * 0.5 || dlgr.height < innerHeight * 0.5 || dlgr.top > 1) { continue; }
            if (dlg.getAttribute('data-gtgo-dlgtop') === '1') { continue; }
            dlg.setAttribute('data-gtgo-dlgtop', '1');
            var currentPt = parseFloat(dlgcs.paddingTop) || 0;
            var needTop = Math.max(0, Math.round(inset + 1 - dlgr.top));
            if (needTop > currentPt) {
              dlg.style.setProperty('padding-top', needTop + 'px', 'important');
            }
          }
          // 网络错误/提示浮层（hc-dialog-notify 标签）全屏绝对定位，
          // 给其 .content 增加顶部 margin 到状态栏下方，不改变水平居中定位。
          var notifies = document.querySelectorAll('hc-dialog-notify, .hc-dialog-notify');
          for (var nf = 0; nf < notifies.length; nf++) {
            var nfy = notifies[nf];
            var ncs = getComputedStyle(nfy);
            if (ncs.display === 'none' || ncs.visibility === 'hidden') { continue; }
            var nfr = nfy.getBoundingClientRect();
            if (nfr.width < innerWidth * 0.5 || nfr.height < innerHeight * 0.5 || nfr.top > 1) { continue; }
            var ncontent = nfy.querySelector('.content') || nfy.firstElementChild;
            if (ncontent) {
              var ncr = ncontent.getBoundingClientRect();
              if (ncr.top < inset - 1) {
                var nmt = parseFloat(getComputedStyle(ncontent).marginTop) || 0;
                ncontent.style.setProperty('margin-top', Math.round(nmt + inset + 1 - ncr.top) + 'px', 'important');
              }
            } else if (nfr.top < inset - 1) {
              nfy.style.setProperty('padding-top', Math.round(inset + 1 - nfr.top) + 'px', 'important');
            }
          }

          // 旧版 Angular 全屏 fixed/absolute 壳（例如 .ui-view 固定铺满视口）：
          // 普通 padding 无法移动它，改为给壳自身加顶部内边距，让内部页头/标签栏离开状态栏。
          var shells = document.querySelectorAll('.ui-view, div, section, main');
          for (var sh = 0; sh < shells.length; sh++) {
            var shell = shells[sh];
            var shr = shell.getBoundingClientRect();
            if (shr.top > 1 || shr.height < innerHeight * 0.6 || shr.width < innerWidth * 0.85) { continue; }
            if (shell.matches && shell.matches('.el-dialog, .el-drawer, .el-message-box, .van-dialog, .hc-dialog-notify, hc-dialog-notify')) { continue; }
            var shcs = getComputedStyle(shell);
            if (shcs.position !== 'fixed' && shcs.position !== 'absolute') { continue; }
            if (shcs.display === 'none' || shcs.visibility === 'hidden') { continue; }
            // 只处理最内层全屏壳：外层若还包含另一个全屏 fixed/absolute 壳，其 padding 无法移动内层
            var hasInnerShell = false;
            var nested = shell.querySelectorAll('div,section,main,ui-view');
            for (var ns = 0; ns < nested.length; ns++) {
              var ne = nested[ns];
              if (ne === shell) { continue; }
              var nr2 = ne.getBoundingClientRect();
              if (nr2.top > 1 || nr2.height < innerHeight * 0.6 || nr2.width < innerWidth * 0.85) { continue; }
              var ncs2 = getComputedStyle(ne);
              if (ncs2.position === 'fixed' || ncs2.position === 'absolute') {
                hasInnerShell = true;
                break;
              }
            }
            if (hasInnerShell) { continue; }
            // 仅处理内部确有贴顶导航/标签元素的壳
            var hasTopNav = false;
            var shKids = shell.querySelectorAll('*');
            for (var sk = 0; sk < shKids.length && sk < 400; sk++) {
              var ke = shKids[sk];
              var kr = ke.getBoundingClientRect();
              if (kr.top > 110 || kr.height < 20) { continue; }
              if (kr.height > 120 || kr.width < innerWidth * 0.4 || kr.top >= inset - 1 || kr.top < -4) { continue; }
              var kcs = getComputedStyle(ke);
              if (kcs.display === 'none' || kcs.visibility === 'hidden') { continue; }
              var ownText = false;
              for (var kn = 0; kn < ke.childNodes.length; kn++) {
                if (ke.childNodes[kn].nodeType === 3 && (ke.childNodes[kn].textContent || '').trim().length) { ownText = true; break; }
              }
              if (ownText || /tab|nav|header/i.test((ke.className && ke.className.toString()) || '')) {
                hasTopNav = true;
                break;
              }
            }
            if (!hasTopNav) { continue; }
            if (shell.getAttribute('data-gtgo-shell') !== '1') {
              shell.setAttribute('data-gtgo-shell', '1');
              shell.style.setProperty('padding-top', Math.round(inset + 1) + 'px', 'important');
            }
          }

          // 顶部固定/吸顶栏（搜索框、日历头）同样需要避开状态栏；
          // 滚动后不再改写页面内的顶部元素位置。
          var bars = pageScrolled ? [] : document.querySelectorAll('div,header,nav,section');
          for (var k = 0; k < bars.length && k < 1500; k++) {
            var bar = bars[k];
            if (bar.getAttribute('data-gtgo-kb-field') === '1') { continue; }
            var cs2 = getComputedStyle(bar);
            if (cs2.position !== 'fixed' && cs2.position !== 'sticky') { continue; }
            var br = bar.getBoundingClientRect();
            if (br.height < 16 || br.height > 240) { continue; }
            if (br.width < innerWidth * 0.5) { continue; }
            if (br.height > innerHeight * 0.5) { continue; }
            if (br.top >= inset - 1) { continue; }
            if (!bar.getAttribute('data-gtgo-topbar')) {
              bar.setAttribute('data-gtgo-topbar', '1');
            }
            bar.style.setProperty('top', inset + 'px', 'important');
          }
        };
        window.__gtgoApplyTopInset = apply;
        apply();
        setTimeout(apply, 200);
        setTimeout(apply, 700);
        setTimeout(apply, 1400);
        setInterval(apply, 1000);
        window.addEventListener('hashchange', function () {
          var delays = [120, 300, 600, 1000, 1600, 2400, 3500, 5000, 6500];
          for (var hi = 0; hi < delays.length; hi++) { setTimeout(apply, delays[hi]); }
        });
      } catch (e) {}
    })();
    """

    /// 顶部下拉手势检测：仅在整条触摸链都处于顶端时上报。
    /// touchmove 上报 {pull: 距离}（跟随手指，往回走会归零），
    /// touchend 上报 {pullEnd: 松手时距离}；是否刷新/唤起由原生按阈值判定。
    static let pullDetectJS = """
    (function () {
      try {
        if (window.__gtgoPullDetect) { return; }
        window.__gtgoPullDetect = true;
        // 回顶：滚动窗口与页面内所有可滚动容器（SPA 主滚动区在 div 内）
        if (!window.__gtgoScrollTop) {
          window.__gtgoScrollTop = function () {
            try {
              window.scrollTo(0, 0);
              var se = document.scrollingElement;
              if (se) { se.scrollTop = 0; }
              if (document.body) { document.body.scrollTop = 0; }
              var els = document.querySelectorAll('div,main,section,article');
              for (var i = 0; i < els.length; i++) {
                var e = els[i];
                if (e.scrollTop > 0) { e.scrollTop = 0; }
              }
            } catch (e) {}
          };
        }
        var send = function (msg) {
          try { window.webkit.messageHandlers.gtPull.postMessage(msg); } catch (e) {}
        };
        var doc = document.scrollingElement || document.body;
        var chainAtTop = function (node) {
          for (var i = 0; node && i < 12; i++) {
            if (node.nodeType === 1) {
              var cs = getComputedStyle(node);
              if (cs.overflowY === 'auto' || cs.overflowY === 'scroll') {
                if (node.scrollTop > 6) { return false; }
              }
            }
            node = node.parentNode;
          }
          return !doc || doc.scrollTop <= 6;
        };
        var start = null;
        var lastSent = 0;
        document.addEventListener('touchstart', function (e) {
          if (e.touches && e.touches.length > 1) { start = null; return; }
          var t = e.touches && e.touches[0];
          if (!t) { start = null; return; }
          start = { x: t.clientX, y: t.clientY, ok: chainAtTop(e.target), active: false, max: 0 };
        }, true);
        document.addEventListener('touchmove', function (e) {
          if (!start) { return; }
          var t = e.touches && e.touches[0];
          if (!t) { return; }
          var dy = t.clientY - start.y;
          var dx = Math.abs(t.clientX - start.x);
          if (dy > 6 && dx < dy && start.ok) {
            start.active = true;
            if (dy > start.max) { start.max = dy; }
            var now = Date.now();
            if (now - lastSent > 16) { lastSent = now; send({ pull: Math.round(dy), pullMax: Math.round(start.max) }); }
          } else if (start.active && dy <= 6) {
            start.active = false;
            send({ pull: 0, pullMax: 0 });
          }
        }, true);
        var end = function (e) {
          if (!start) { return; }
          var t = e.changedTouches && e.changedTouches[0];
          var dy = start.active && t ? Math.max(0, t.clientY - start.y) : 0;
          if (start.active) { send({ pullEnd: Math.round(dy), pullMax: Math.round(start.max) }); }
          start = null;
        };
        document.addEventListener('touchend', end, true);
        document.addEventListener('touchcancel', end, true);
      } catch (e) {}
    })();
    """

    /// 深色模式：随软件色彩模式对 HCM 页面整体做明暗反转，并保持图片/视频/画布原色。
    static let darkModeJS = """
    (function () {
      try {
        if (window.__gtgoDarkPatched) { return; }
        window.__gtgoDarkPatched = true;
        var ensure = function () {
          var root = document.documentElement;
          if (!root) { return null; }
          var style = document.getElementById('gtgo-dark-style');
          if (!style) {
            style = document.createElement('style');
            style.id = 'gtgo-dark-style';
            style.textContent =
              'html.gtgo-dark { filter: invert(1) hue-rotate(180deg); background: #f7f7f7; }' +
              'html.gtgo-dark img, html.gtgo-dark video, html.gtgo-dark canvas, html.gtgo-dark iframe, html.gtgo-dark picture {' +
              ' filter: invert(1) hue-rotate(180deg); }' +
              'html.gtgo-dark input, html.gtgo-dark textarea, html.gtgo-dark select {' +
              ' color-scheme: light; }' +
              'html.gtgo-dark input::placeholder, html.gtgo-dark textarea::placeholder {' +
              ' color: #666 !important; opacity: 1 !important; }';
            (document.head || root).appendChild(style);
          }
          var meta = document.querySelector('meta[name="color-scheme"]');
          if (!meta) {
            meta = document.createElement('meta');
            meta.name = 'color-scheme';
            meta.content = 'light';
            (document.head || root).appendChild(meta);
          } else {
            meta.content = 'light';
          }
          root.style.colorScheme = 'light';
          return root;
        };
        var apply = function (on) {
          var root = ensure();
          if (!root) { return; }
          root.classList.toggle('gtgo-dark', !!on);
        };
        window.__gtgoSetDark = apply;
        var mq = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)');
        if (mq) {
          apply(mq.matches);
          var listener = function (event) { apply(event.matches); };
          if (mq.addEventListener) {
            mq.addEventListener('change', listener);
          } else if (mq.addListener) {
            mq.addListener(listener);
          }
        }
      } catch (e) {}
    })();
    """

    /// 水印清除：隐藏页面上的平铺水印层（常见的 data:image 平铺背景、
    /// canvas 覆盖层、watermark/shuiyin 命名元素），并持续巡检防止页面重建。
    /// 判据收紧为「fixed/absolute + pointer-events:none + 大面积」，避免误伤。
    static let watermarkRemovalJS = """
    (function () {
      try {
        if (window.__gtgoNoWatermark) { return; }
        window.__gtgoNoWatermark = true;
        var style = document.createElement('style');
        style.textContent = '[data-gtgo-wm="1"]{display:none!important}' +
          '.watermark,[class*="watermark"],[id*="watermark"],' +
          '[class*="shuiyin"],[id*="shuiyin"],[class*="mask_div"],[class*="maskDiv"]{display:none!important}';
        (document.head || document.documentElement).appendChild(style);
        var looksLikeWatermark = function (el) {
          var cs;
          try { cs = getComputedStyle(el); } catch (e) { return false; }
          if (!cs || cs.display === 'none' || cs.visibility === 'hidden') { return false; }
          if (cs.pointerEvents !== 'none') { return false; }
          if (cs.position !== 'fixed' && cs.position !== 'absolute') { return false; }
          var r = el.getBoundingClientRect();
          if (r.width < 40 || r.height < 40) { return false; }
          var cls = (el.className && el.className.toString()) || '';
          if (/mask_div|maskDiv|watermark|shuiyin/i.test(cls)) { return true; }
          var bg = cs.backgroundImage || '';
          if (bg.indexOf('data:image') !== -1) { return true; }
          if (bg !== 'none' && cs.opacity !== '1') { return true; }
          if (el.tagName === 'CANVAS') { return true; }
          if (parseFloat(cs.opacity) > 0 && parseFloat(cs.opacity) < 0.5 && (cs.position === 'absolute' || cs.position === 'fixed')) { return true; }
          return false;
        };
        var cleaning = false;
        var clean = function () {
          if (cleaning) { return; }
          cleaning = true;
          try {
            var els = document.querySelectorAll('body *');
            for (var i = 0; i < els.length; i++) {
              var el = els[i];
              if (el.getAttribute('data-gtgo-wm') === '1') { continue; }
              if (looksLikeWatermark(el)) {
                el.style.display = 'none';
                el.setAttribute('data-gtgo-wm', '1');
              }
            }
          } catch (e) {}
          cleaning = false;
        };
        setTimeout(clean, 600);
        setInterval(clean, 2000);
        if (window.MutationObserver) {
          var pending = null;
          var mo = new MutationObserver(function () {
            if (pending) { return; }
            pending = setTimeout(function () { pending = null; clean(); }, 300);
          });
          mo.observe(document.documentElement, { childList: true, subtree: true });
        }
      } catch (e) {}
    })();
    """

    /// 打卡页时间戳兜底：HCM 移动签到/外勤表单的隐藏必填字段 `timestamp`
    /// 只在 geo_location 的 change 事件里取 `_location.timestamp`；一旦定位组件
    /// 返回的对象缺少 timestamp（或后续表单 change 清掉），提交校验会报
    /// 「时间戳 不允许为空！」。这里在提交前与字段时间为空时，用
    /// geo_location / check_result / geo_timestamp 的时间戳兜底，并同步写入
    /// geo_location.timestamp（提交 hash 使用该字段）。
    static let timestampFixJS = """
    (function () {
      try {
        if (window.__gtgoTimestampFix) { return; }
        window.__gtgoTimestampFix = true;
        var validTs = function (v) {
          if (typeof v === 'number') { return isFinite(v) && v > 0; }
          if (typeof v === 'string') { return v.trim().length > 0; }
          return false;
        };
        var findModel = function () {
          try {
            var appEl = document.querySelector('#app');
            var app = appEl && appEl.__vue_app__;
            if (!app || !app._container || !app._container._vnode) { return null; }
            var root = app._container._vnode.component;
            if (!root) { return null; }
            var target = null;
            var seen = (typeof WeakSet !== 'undefined') ? new WeakSet() : null;
            var walk = function (v, depth) {
              if (!v || depth > 90 || target) { return; }
              if (Array.isArray(v)) {
                for (var i = 0; i < v.length && !target; i++) { walk(v[i], depth + 1); }
                return;
              }
              if (typeof v !== 'object') { return; }
              if (seen) {
                if (seen.has(v)) { return; }
                seen.add(v);
              }
              if (v.component) {
                var c = v.component;
                var n = c.type && (c.type.name || c.type.__name || '');
                if (n === 'hc-form' && c.props && c.props.model) { target = c.props.model; return; }
                walk(c.subTree, depth + 1);
              }
              if (!target && v.children) { walk(v.children, depth + 1); }
              if (!target && v.dynamicChildren) { walk(v.dynamicChildren, depth + 1); }
            };
            walk(root.subTree, 0);
            return target;
          } catch (e) { return null; }
        };
        var manualRefresh = function (model, opts) {
          try {
            if (opts && opts.__gtgoManualBusy) { return Promise.resolve(); }
            if (opts) { try { Object.defineProperty(opts, '__gtgoManualBusy', { value: true, configurable: true, writable: true }); } catch (e) {} }
            var finishBusy = function () {
              try { if (opts) { opts.__gtgoManualBusy = false; } } catch (e) {}
            };
            var requestNativeLocation = function () {
              return new Promise(function (resolve, reject) {
                var done = false;
                var timer = setTimeout(function () {
                  if (!done) { done = true; reject(new Error('geo timeout')); }
                }, 12000);
                var finish = function (res) {
                  if (done) { return; }
                  done = true;
                  clearTimeout(timer);
                  resolve(res);
                };
                var fallbackBrowser = function () {
                  try {
                    if (navigator.geolocation) {
                      navigator.geolocation.getCurrentPosition(function (p) {
                        finish({ lat: p.coords.latitude, lng: p.coords.longitude, accuracy: p.coords.accuracy || 0, source: 'browser' });
                      }, function (e) {
                        if (done) { return; }
                        done = true;
                        clearTimeout(timer);
                        reject(e);
                      }, { enableHighAccuracy: true, timeout: 10000, maximumAge: 0 });
                      return;
                    }
                  } catch (e) {}
                  if (!done) { done = true; clearTimeout(timer); reject(new Error('no geo')); }
                };
                try {
                  if (window.WeixinJSBridge && typeof window.WeixinJSBridge.invoke === 'function') {
                    window.WeixinJSBridge.invoke('geoLocation', { type: 'gcj02' }, function (res) {
                      if (res && String(res.err_msg || '').indexOf(':ok') >= 0 && typeof res.latitude === 'number' && typeof res.longitude === 'number') {
                        finish({ lat: res.latitude, lng: res.longitude, accuracy: res.accuracy || 0, source: 'wechat' });
                      } else {
                        fallbackBrowser();
                      }
                    });
                    return;
                  }
                } catch (e) {}
                fallbackBrowser();
              });
            };
            var d = model && model.data;
            if (!d) { return Promise.reject(new Error('no form')); }
            var old = d.geo_location;
            return requestNativeLocation().then(function (res) {
              var ts = Date.now();
              var acc = res.accuracy || 0;
              var loc = {
                lat: res.lat,
                lng: res.lng,
                latitude: res.lat,
                longitude: res.lng,
                accuracy: acc,
                timestamp: ts,
                type: 0,
                icon: 'icon-location',
                address: String(res.lng) + ',' + String(res.lat),
                source: res.source || 'wechat',
                coord_type: 'gps',
                information: {
                  source: res.source || 'wechat',
                  accuracy: acc,
                  origin_geo: {
                    source: res.source || 'wechat',
                    coord_type: 'gps',
                    location: { lat: res.lat, lng: res.lng, accuracy: acc, locate: { lat: res.lat, lng: res.lng } }
                  }
                },
                gps: true
              };
              try {
                d.geo_location = loc;
                d.timestamp = ts;
                if (d.is_match_location === undefined) { d.is_match_location = false; }
              } catch (e) {}
              if (opts && typeof opts.change === 'function') {
                return Promise.resolve(opts.change(loc, old)).then(function () { finishBusy(); }, function (e) { finishBusy(); throw e; });
              }
              finishBusy();
              return true;
            }, function (e) { finishBusy(); throw e; });
          } catch (e) { return Promise.reject(e); }
        };
        var ensureManual = function (model) {
          try {
            var fm = model && model.field_metas && model.field_metas.geo_location;
            var opts = fm && fm.options;
            if (!opts) { return; }
            if (typeof opts.refreshLocation === 'function') { return; }
            if (opts.__gtgoManualRefresh) { return; }
            try { Object.defineProperty(opts, '__gtgoManualRefresh', { value: true, configurable: true }); } catch (e) { return; }
            opts.refreshLocation = function () { return manualRefresh(model, opts); };
          } catch (e) {}
        };
        var fixHcFooter = function () {
          try {
            var offset = Number(window.__gtgoTabInset) || 83;
            var views = document.querySelectorAll('.hc-view');
            for (var i = 0; i < views.length; i++) {
              var v = views[i];
              var f = v.querySelector(':scope > .hc-view-footer');
              if (!f) { continue; }
              var fr = f.getBoundingClientRect();
              if (fr.width < 20 || fr.height < 10) { continue; }
              if (fr.bottom > innerHeight - offset + 2) {
                if (v.getAttribute('data-gtgo-hvbase') == null) {
                  v.setAttribute('data-gtgo-hvbase', v.style.getPropertyValue('padding-bottom') || '');
                  v.setAttribute('data-gtgo-hvbox', v.style.getPropertyValue('box-sizing') || '');
                }
                v.style.setProperty('box-sizing', 'border-box', 'important');
                v.style.setProperty('padding-bottom', Math.max(0, Math.round(offset + 12)) + 'px', 'important');
              } else if (v.hasAttribute('data-gtgo-hvbase')) {
                var base = v.getAttribute('data-gtgo-hvbase') || '';
                var box = v.getAttribute('data-gtgo-hvbox') || '';
                if (base) { v.style.setProperty('padding-bottom', base, 'important'); } else { v.style.removeProperty('padding-bottom'); }
                if (box) { v.style.setProperty('box-sizing', box, 'important'); } else { v.style.removeProperty('box-sizing'); }
                v.removeAttribute('data-gtgo-hvbase');
                v.removeAttribute('data-gtgo-hvbox');
              }
            }
          } catch (e) {}
        };
        var kbState = { inset: 0, visible: false, baseHeight: 0, scroller: null, pad: '', box: '', imgFixed: null, imgDisplay: '', fieldFixed: null, fieldTransform: '', fieldZ: '', fieldBg: '', fieldShift: 0 };
        var findFixedAncestor = function (el) {
          var cur = el;
          while (cur && cur !== document.body) {
            try {
              var cs = getComputedStyle(cur);
              if (cs && (cs.position === 'fixed' || cs.position === 'absolute')) { return cur; }
            } catch (e) {}
            cur = cur.parentElement;
          }
          return null;
        };
        var restoreFieldFixed = function () {
          try {
            if (kbState.fieldFixed) {
              if (kbState.fieldTransform) { kbState.fieldFixed.style.setProperty('transform', kbState.fieldTransform, 'important'); }
              else { kbState.fieldFixed.style.removeProperty('transform'); }
              if (kbState.fieldZ) { kbState.fieldFixed.style.setProperty('z-index', kbState.fieldZ, 'important'); }
              else { kbState.fieldFixed.style.removeProperty('z-index'); }
              if (kbState.fieldBg) { kbState.fieldFixed.style.setProperty('background-color', kbState.fieldBg, 'important'); }
              else { kbState.fieldFixed.style.removeProperty('background-color'); }
              kbState.fieldFixed.removeAttribute('data-gtgo-kb-field');
            }
          } catch (e) {}
          kbState.fieldFixed = null;
          kbState.fieldTransform = '';
          kbState.fieldZ = '';
          kbState.fieldBg = '';
          kbState.fieldShift = 0;
        };
        var restoreKb = function () {
          try {
            if (kbState.scroller) {
              if (kbState.pad) { kbState.scroller.style.setProperty('padding-bottom', kbState.pad, 'important'); }
              else { kbState.scroller.style.removeProperty('padding-bottom'); }
              if (kbState.box) { kbState.scroller.style.setProperty('box-sizing', kbState.box, 'important'); }
              else { kbState.scroller.style.removeProperty('box-sizing'); }
            }
          } catch (e) {}
          kbState.scroller = null;
          kbState.pad = '';
          kbState.box = '';
          try {
            if (kbState.imgFixed) {
              if (kbState.imgDisplay) { kbState.imgFixed.style.setProperty('display', kbState.imgDisplay, 'important'); }
              else { kbState.imgFixed.style.removeProperty('display'); }
            }
          } catch (e) {}
          kbState.imgFixed = null;
          kbState.imgDisplay = '';
          restoreFieldFixed();
        };
        var applyKeyboardLayout = function () {
          try {
            var active = document.activeElement;
            var editing = !!(active && /^(INPUT|TEXTAREA)$/.test(active.tagName || ''));
            var rect = editing ? active.getBoundingClientRect() : null;
            var inset = Math.max(0, Number(kbState.inset) || 0);
            var innerH = window.innerHeight;
            var vvH = (window.visualViewport && window.visualViewport.height) ? window.visualViewport.height : innerH;
            if (!kbState.baseHeight) { kbState.baseHeight = innerH; }
            var viewportResized = innerH < kbState.baseHeight - 40;
            var visibleBottom = innerH;
            if (viewportResized) {
              // WebView 已被系统收缩到键盘上方，innerHeight 已扣掉键盘高度，不能再减 inset。
              visibleBottom = Math.min(innerH, vvH || innerH);
            } else if (inset > 20) {
              visibleBottom = innerH - inset;
            } else if (vvH < innerH - 40) {
              visibleBottom = vvH;
            }
            if (!editing && !kbState.visible && inset === 0) { kbState.baseHeight = innerH; }
            var kbOpen = editing && (kbState.visible || visibleBottom < innerH - 40 || (rect && (rect.bottom > visibleBottom - 12 || rect.top < 8)));
            var imgField = document.querySelector('[data-key="images"]');
            var fixedImg = imgField ? findFixedAncestor(imgField) : null;
            if (kbOpen) {
              if (fixedImg && !kbState.imgFixed) {
                kbState.imgFixed = fixedImg;
                kbState.imgDisplay = fixedImg.style.getPropertyValue('display') || '';
                fixedImg.style.setProperty('display', 'none', 'important');
              }
              var activeFixed = findFixedAncestor(active);
              if (activeFixed && activeFixed !== fixedImg) {
                // HCM 外勤原因输入框自身是 position: fixed 固定在底部；
                // 键盘弹出时滚动容器无法带动它，直接把固定字段上移到键盘上方。
                restoreKbScrollerOnly();
                if (kbState.fieldFixed && kbState.fieldFixed !== activeFixed) { restoreFieldFixed(); }
                if (!kbState.fieldFixed) {
                  kbState.fieldFixed = activeFixed;
                  kbState.fieldTransform = activeFixed.style.getPropertyValue('transform') || '';
                  kbState.fieldZ = activeFixed.style.getPropertyValue('z-index') || '';
                  kbState.fieldBg = activeFixed.style.getPropertyValue('background-color') || '';
                  kbState.fieldShift = 0;
                }
                try {
                  if (activeFixed.getAttribute('data-gtgo-topbar') === '1') {
                    activeFixed.style.removeProperty('top');
                    activeFixed.removeAttribute('data-gtgo-topbar');
                  }
                  activeFixed.setAttribute('data-gtgo-kb-field', '1');
                  activeFixed.style.setProperty('z-index', '1000', 'important');
                  activeFixed.style.setProperty('background-color', '#fff', 'important');
                } catch (e) {}
                var fRect = activeFixed.getBoundingClientRect();
                var baseBottom = fRect.bottom + kbState.fieldShift;
                var desiredBottom = visibleBottom - 14;
                var shift = Math.max(0, Math.ceil(baseBottom - desiredBottom));
                if (shift > 0) {
                  var tr = 'translateY(-' + shift + 'px)';
                  if (kbState.fieldTransform && kbState.fieldTransform !== 'none') { tr = kbState.fieldTransform + ' ' + tr; }
                  try { activeFixed.style.setProperty('transform', tr, 'important'); } catch (e) {}
                } else {
                  try {
                    if (kbState.fieldTransform) { activeFixed.style.setProperty('transform', kbState.fieldTransform, 'important'); }
                    else { activeFixed.style.removeProperty('transform'); }
                  } catch (e) {}
                }
                kbState.fieldShift = shift;
              } else {
                if (kbState.fieldFixed) { restoreFieldFixed(); }
                var sc = null;
                var cur = active.parentElement;
                while (cur && cur !== document.body) {
                  try {
                    var cs = getComputedStyle(cur);
                    var oy = cs.overflowY;
                    if ((oy === 'auto' || oy === 'scroll' || oy === 'overlay') && cur.clientHeight > 40) { sc = cur; break; }
                  } catch (e) {}
                  cur = cur.parentElement;
                }
                if (!sc) { sc = document.querySelector('.hc-view') || document.querySelector('.el-main') || document.scrollingElement || document.body; }
                if (sc && kbState.scroller !== sc) {
                  restoreKbScrollerOnly();
                  kbState.scroller = sc;
                  kbState.pad = sc.style.getPropertyValue('padding-bottom') || '';
                  kbState.box = sc.style.getPropertyValue('box-sizing') || '';
                }
                if (sc) {
                  var padTarget = inset > 0 ? Math.round(inset + 180) : 200;
                  try {
                    sc.style.setProperty('box-sizing', 'border-box', 'important');
                    sc.style.setProperty('padding-bottom', padTarget + 'px', 'important');
                  } catch (e) {}
                }
                if (rect && (rect.bottom > visibleBottom - 12 || rect.top < 8)) {
                  try { active.scrollIntoView({ block: 'center', inline: 'nearest' }); } catch (e) {}
                  setTimeout(function () {
                    try {
                      var a2 = document.activeElement;
                      if (!a2 || !/^(INPUT|TEXTAREA)$/.test(a2.tagName || '')) { return; }
                      var r2 = a2.getBoundingClientRect();
                      var ins2 = Math.max(0, Number(kbState.inset) || 0);
                      var vv2 = (window.visualViewport && window.visualViewport.height) ? window.visualViewport.height : window.innerHeight;
                      var vb2 = window.innerHeight;
                      if (ins2 > 20) { vb2 = window.innerHeight - ins2; }
                      else if (vv2 < window.innerHeight - 40) { vb2 = vv2; }
                      if (r2.bottom > vb2 - 12) {
                        var dy = r2.bottom - (vb2 - 12);
                        if (kbState.scroller && kbState.scroller.scrollHeight > kbState.scroller.clientHeight) {
                          kbState.scroller.scrollTop += dy;
                        } else {
                          window.scrollBy(0, dy);
                        }
                      } else if (r2.top < 8) {
                        var up = 8 - r2.top;
                        if (kbState.scroller) { kbState.scroller.scrollTop -= up; } else { window.scrollBy(0, -up); }
                      }
                    } catch (e) {}
                  }, 90);
                }
              }
            } else {
              restoreKb();
            }
            try { fixOverlap(); } catch (e) {}
          } catch (e) {}
        };
        var restoreKbScrollerOnly = function () {
          try {
            if (kbState.scroller) {
              if (kbState.pad) { kbState.scroller.style.setProperty('padding-bottom', kbState.pad, 'important'); }
              else { kbState.scroller.style.removeProperty('padding-bottom'); }
              if (kbState.box) { kbState.scroller.style.setProperty('box-sizing', kbState.box, 'important'); }
              else { kbState.scroller.style.removeProperty('box-sizing'); }
            }
          } catch (e) {}
          kbState.scroller = null; kbState.pad = ''; kbState.box = '';
        };
        window.__gtgoHandleKeyboard = function (inset, visible) {
          kbState.inset = Math.max(0, Number(inset) || 0);
          kbState.visible = (visible === undefined) ? (kbState.inset > 20) : !!visible;
          applyKeyboardLayout();
          setTimeout(applyKeyboardLayout, 80);
          setTimeout(applyKeyboardLayout, 280);
        };
        document.addEventListener('focusin', function () { setTimeout(applyKeyboardLayout, 120); }, true);
        document.addEventListener('focusout', function () {
          setTimeout(function () {
            var a = document.activeElement;
            if (!a || !/^(INPUT|TEXTAREA)$/.test(a.tagName || '')) {
              kbState.inset = 0;
              kbState.visible = false;
              applyKeyboardLayout();
            }
          }, 120);
        }, true);
        try {
          if (window.visualViewport) { window.visualViewport.addEventListener('resize', function () { applyKeyboardLayout(); }); }
        } catch (e) {}
        window.addEventListener('resize', function () { applyKeyboardLayout(); });
        var fixOverlap = function () {
          try {
            var ta = document.querySelector('[data-key="description"] textarea') || document.querySelector('textarea');
            var imgField = document.querySelector('[data-key="images"]');
            if (!ta || !imgField) { return; }
            var fixed = null;
            var cur = imgField;
            while (cur && cur !== document.body) {
              var cs = getComputedStyle(cur);
              if (cs && (cs.position === 'fixed' || cs.position === 'absolute')) { fixed = cur; break; }
              cur = cur.parentElement;
            }
            if (!fixed) { return; }
            var tr = ta.getBoundingClientRect();
            var fr = fixed.getBoundingClientRect();
            if (fr.width < 10 || fr.height < 10) {
              try {
                ta.style.setProperty('padding-left', '16px', 'important');
                ta.setAttribute('data-gtgo-overlap-pad', '16');
              } catch (e) {}
              return;
            }
            if (tr.width < 10 || tr.height < 10) { return; }
            var vOverlap = fr.top < tr.bottom && fr.bottom > tr.top;
            var hOverlap = fr.left < tr.right && fr.right > tr.left;
            if (vOverlap && hOverlap) {
              var pad = Math.max(0, Math.ceil(fr.right - tr.left + 12));
              ta.style.setProperty('padding-left', pad + 'px', 'important');
              ta.setAttribute('data-gtgo-overlap-pad', String(pad));
            } else if (ta.hasAttribute('data-gtgo-overlap-pad')) {
              ta.style.removeProperty('padding-left');
              ta.removeAttribute('data-gtgo-overlap-pad');
            }
          } catch (e) {}
        };
        var autoGeoState = { startedAt: 0, done: false, fastTried: false, sign: null };
        var autoFieldworkKey = '';
        var autoOpenFieldwork = function () {
          try {
            var fieldTab = null;
            var all = document.querySelectorAll('div,span,li,a,button');
            for (var i = 0; i < all.length && i < 500; i++) {
              var el = all[i];
              if (el.children && el.children.length) { continue; }
              if ((el.textContent || '').replace(/\\s+/g, '') !== '外勤') { continue; }
              var r = el.getBoundingClientRect();
              if (r.width < 4 || r.height < 4 || r.top < 0 || r.top > 160) { continue; }
              var anc = el.parentElement;
              var hasPunch = false;
              for (var a = 0; a < 4 && anc; a++) {
                var txt = (anc.textContent || '').replace(/\\s+/g, '');
                if (txt.indexOf('打卡') >= 0) { hasPunch = true; break; }
                anc = anc.parentElement;
              }
              if (!hasPunch) { continue; }
              fieldTab = el;
              break;
            }
            if (!fieldTab) {
              if (!/打卡|外勤/.test(document.body.innerText || '')) { autoFieldworkKey = ''; }
              return;
            }
            var key = location.hash || location.href;
            if (autoFieldworkKey === key) { return; }
            var active = false;
            var cur = fieldTab;
            for (var j = 0; j < 4 && cur; j++) {
              var cls = String(cur.className || '');
              if (/(^|\\s|-)active(\\s|$)|is-active|selected|is-checked/.test(cls)) { active = true; break; }
              cur = cur.parentElement;
            }
            autoFieldworkKey = key;
            if (!active) {
              try { fieldTab.click(); } catch (e) {}
            }
          } catch (e) {}
        };
        var syncResolvedAddress = function (model) {
          try {
            var d = model && model.data;
            var loc = d && d.geo_location;
            if (!loc || typeof loc !== 'object') { return; }
            var coordOnly = function (v) {
              return typeof v === 'string' && /^[\\d\\s.,]+$/.test(v);
            };
            var raw = loc.address;
            var current = (raw && typeof raw === 'object') ? raw.address : raw;
            if (!coordOnly(current)) { return; }
            var geoEl = document.querySelector('[data-key="geo_location"]');
            if (!geoEl) { return; }
            var info = geoEl.querySelector('[class*="address_info"]') || geoEl;
            var spans = info.querySelectorAll('span');
            var target = spans.length ? spans[spans.length - 1] : info;
            var text = String(target.textContent || '').replace(/\\s+/g, '').trim();
            if (!text || text.length < 4 || coordOnly(text) || /定位|加载|失败/.test(text)) { return; }
            var oldLoc = null;
            try { oldLoc = JSON.parse(JSON.stringify(loc)); } catch (e) {}
            loc.address = {
              address: text,
              adcode: null,
              city: null,
              country: null,
              district: null,
              province: null
            };
            if (typeof d.location_address === 'string' && coordOnly(d.location_address)) {
              d.location_address = text;
            }
            var fm = model.field_metas && model.field_metas.geo_location;
            var opts = fm && fm.options;
            if (opts && typeof opts.change === 'function') {
              try { opts.change(loc, oldLoc); } catch (e) {}
            }
          } catch (e) {}
        };
        var sync = function () {
          try {
            fixHcFooter();
            fixOverlap();
            autoOpenFieldwork();
            if (!document.querySelector('[data-key="geo_location"]')) {
              autoGeoState.startedAt = 0;
              autoGeoState.done = false;
              autoGeoState.fastTried = false;
              autoGeoState.sign = null;
              return;
            }
            var model = findModel();
            if (!model || !model.data) { return; }
            var d = model.data;
            syncResolvedAddress(model);
            if (autoGeoState.sign !== d.sign_type) {
              autoGeoState.sign = d.sign_type;
              autoGeoState.startedAt = 0;
              autoGeoState.done = false;
              autoGeoState.fastTried = false;
            }
            var now = Date.now();
            if (!autoGeoState.startedAt) { autoGeoState.startedAt = now; }
            var fmAuto = model.field_metas && model.field_metas.geo_location;
            var optsAuto = fmAuto && fmAuto.options;
            var g = d.geo_location;
            var cr = d.check_result;
            var hasGeo = g && typeof g === 'object' && (validTs(g.timestamp) || g.lat != null || g.latitude != null || g.lng != null || g.longitude != null);
            var hasCr = cr && typeof cr === 'object' && Object.keys(cr).length > 0;
            var forceFixedNow = !!window.__gtgoForceFixed;
            if (hasGeo && hasCr) {
              autoGeoState.done = true;
            } else if (!autoGeoState.done && forceFixedNow) {
              // 自定义打卡位置：桥接坐标已经是固定点，不再等 HCM 默认定位流程，
              // 约 300ms 后直接补挂并触发 refreshLocation（HCM 仅需做地址解析/校验）。
              if (now - autoGeoState.startedAt >= 120 && !autoGeoState.fastTried && optsAuto) {
                autoGeoState.fastTried = true;
                ensureManual(model);
                try { manualRefresh(model, optsAuto); } catch (err) {}
              }
            } else if (!autoGeoState.done) {
              // 等组件默认流程先落地（成功会自己写入 refreshLocation，失败则 setup 中止）。
              if (now - autoGeoState.startedAt >= 2800 && optsAuto && typeof optsAuto.refreshLocation !== 'function') {
                ensureManual(model);
              }
              var autoWait = (optsAuto && optsAuto.__gtgoManualRefresh) ? 3500 : 5000;
              if (now - autoGeoState.startedAt >= autoWait) {
                autoGeoState.done = true;
                try { manualRefresh(model, optsAuto); } catch (err) {}
              }
            }
            if (!hasGeo && !hasCr) { return; }
            var ts = null;
            if (g && typeof g === 'object' && validTs(g.timestamp)) { ts = g.timestamp; }
            if (!ts && cr && typeof cr === 'object' && validTs(cr.timestamp)) { ts = cr.timestamp; }
            if (!ts && validTs(d.geo_timestamp)) { ts = d.geo_timestamp; }
            if (!ts) { ts = Date.now(); }
            if (g && typeof g === 'object' && !validTs(g.timestamp)) {
              try { g.timestamp = ts; } catch (e) {}
            }
            if (!validTs(d.timestamp)) {
              try { d.timestamp = ts; } catch (e) {}
            }
          } catch (e) {}
        };
        var geoClickGuard = 0;
        var prepareGeoClick = function (e) {
          try {
            var t = e && e.target;
            var loc = t && t.closest ? t.closest('[data-key="geo_location"]') : null;
            if (!loc) { return false; }
            var model = findModel();
            if (!model || !model.data) { return false; }
            var d = model.data;
            var g = d.geo_location;
            var cr = d.check_result;
            var hasGeo = g && typeof g === 'object' && !Array.isArray(g) && (g.lat != null || g.latitude != null || g.lng != null || g.longitude != null);
            var hasCr = cr && typeof cr === 'object' && Object.keys(cr).length > 0;
            // 已有完整定位结果时让页面自己的弹层/菜单正常工作；
            // 没有结果时页内 refreshLocation 可能未初始化（default 流程失败），
            // 直接走原生定位 + HCM change，绕开可能被拦截的 geocheck 初始化。
            if (hasGeo && hasCr) { return false; }
            var fm = model.field_metas && model.field_metas.geo_location;
            var opts = fm && fm.options;
            if (e.stopPropagation) { e.stopPropagation(); }
            if (e.preventDefault) { e.preventDefault(); }
            if (geoClickGuard) { return true; }
            geoClickGuard = 1;
            setTimeout(function () { geoClickGuard = 0; }, 900);
            try {
              if (cr && typeof cr === 'object' && Object.keys(cr).length) { d.check_result = {}; }
              manualRefresh(model, opts);
            } catch (err) {}
            return true;
          } catch (err) { return false; }
        };
        sync();
        setTimeout(sync, 120);
        setTimeout(sync, 300);
        setTimeout(sync, 600);
        setInterval(function () { sync(); }, 500);
        document.addEventListener('click', function (e) {
          if (prepareGeoClick(e)) { return; }
          sync();
        }, true);
        document.addEventListener('touchstart', function () { sync(); }, true);
        document.addEventListener('input', function () { sync(); }, true);
        document.addEventListener('submit', function () { sync(); }, true);
      } catch (e) {}
    })();
    """

    private static let shimTemplate = """
    (function () {
      if (window.WeixinJSBridge && window.WeixinJSBridge.invoke) { return; }
      var FIXED = { latitude: $FIXED_LAT, longitude: $FIXED_LNG, accuracy: 60, speed: 0 };
      var FORCE_FIXED = $FORCE_FIXED;
      window.__gtgoForceFixed = FORCE_FIXED;
      window.__gtgoSetFixedLocation = function (lat, lng, acc, force) {
        FIXED = { latitude: +lat, longitude: +lng, accuracy: +acc || 60, speed: 0 };
        FORCE_FIXED = !!force;
        window.__gtgoForceFixed = FORCE_FIXED;
      };
      var pending = {};
      var seq = 0;
      window.__gtgoLogs = window.__gtgoLogs || [];
      function log(message) {
        try {
          window.__gtgoLogs.push(message);
          if (window.__gtgoLogs.length > 40) { window.__gtgoLogs.shift(); }
        } catch (e) {}
      }
      function deliver(id, data) {
        var cb = pending[id];
        if (!cb) { return; }
        delete pending[id];
        cb(data);
      }
      window.__gtgoGeo = { deliver: deliver };
      function requestLocation(type, cb) {
        if (FORCE_FIXED) {
          cb({ latitude: FIXED.latitude, longitude: FIXED.longitude, accuracy: FIXED.accuracy, speed: 0 });
          return;
        }
        var id = ++seq;
        var settled = false;
        var done = function (loc) { if (settled) { return; } settled = true; cb(loc); };
        pending[id] = done;
        try {
          window.webkit.messageHandlers.gtLocation.postMessage({ id: id, type: 'gcj02' });
        } catch (e) {}
        setTimeout(function () { if (!settled) { deliver(id, null); } }, 6000);
      }
      function err(api, ok) { return api + ':' + (ok ? 'ok' : 'fail'); }
      var Bridge = {
        _handlers: {},
        invoke: function (api, params, callback) {
          log('invoke:' + api);
          var cb = (typeof callback === 'function') ? callback : null;
          if (!cb && typeof callback === 'string') {
            cb = function (obj) {
              try {
                var fn = window[callback];
                if (typeof fn === 'function') { fn(obj); }
              } catch (e) {}
            };
          }
          var respond = function (obj) {
            if (!cb) { return; }
            setTimeout(function () { cb(obj); }, 0);
          };
          var type = 'wgs84';
          try {
            var parsed = typeof params === 'string' ? JSON.parse(params) : params;
            if (parsed && parsed.type) { type = parsed.type; }
          } catch (e) {}
          switch (api) {
            case 'config':
            case 'preVerifyJSAPI':
              respond({ err_msg: err(api, true) });
              break;
            case 'checkJsApi':
              respond({ err_msg: err(api, true), checkResult: '{"getLocation":true,"getNetworkType":true}' });
              break;
            case 'geoLocation':
            case 'getLocation':
              requestLocation(type, function (loc) {
                if (!loc) { loc = FIXED; }
                respond({
                  err_msg: api + ':ok',
                  latitude: loc.latitude,
                  longitude: loc.longitude,
                  speed: loc.speed || 0,
                  accuracy: loc.accuracy || 60
                });
              });
              break;
            case 'getNetworkType':
              // jweixin 的 getNetworkType 只认 "network_type:wifi"（或 subtype），
              // 返回 getNetworkType:ok 会被它改写为 fail，导致页面 await 永挂。
              respond({ err_msg: 'network_type:wifi', subtype: 'wifi', networkType: 'wifi' });
              break;
            case 'getSystemInfo':
              respond({ err_msg: err(api, true), model: 'iPhone', system: 'iOS', platform: 'ios' });
              break;
            case 'chooseImage':
            case 'uploadImage':
            case 'getBrandWCPayRequest':
              respond({ err_msg: err(api, false) });
              break;
            default:
              respond({ err_msg: err(api, true) });
          }
        },
        call: function (api, params, callback) {
          if (api === 'getLocation' || api === 'geoLocation') {
            Bridge.invoke(api, params, callback);
            return;
          }
          var cb = (typeof callback === 'function') ? callback : null;
          if (cb) { setTimeout(function () { cb({ err_msg: api + ':ok' }); }, 0); }
        },
        on: function (event, handler) {
          (Bridge._handlers[event] = Bridge._handlers[event] || []).push(handler);
        },
        emit: function (event, data) {
          (Bridge._handlers[event] || []).forEach(function (h) {
            try { h(data); } catch (e) {}
          });
        }
      };
      try {
        var gtgoNative = function (fn, name) {
          try { Object.defineProperty(fn, 'name', { value: name, configurable: true }); } catch (e) {}
          try { Object.defineProperty(fn, 'toString', { value: function () { return 'function ' + name + '() { [native code] }'; }, configurable: true }); } catch (e) {}
        };
        gtgoNative(Bridge.invoke, 'invoke');
        gtgoNative(Bridge.call, 'call');
        gtgoNative(Bridge.on, 'on');
        Object.defineProperty(Bridge, '_handlers', { value: Bridge._handlers, enumerable: false, configurable: true, writable: true });
        Object.defineProperty(Bridge, 'emit', { value: Bridge.emit, enumerable: false, configurable: true, writable: true });
      } catch (e) {}
      window.WeixinJSBridge = Bridge;
      window.__wxjs_is_wkwebview = true;
      try {
        // 打卡页初始化会 await hcm_integrateService.getNetWorkType()；
        // 无论 wx JSSDK/config 是否成功，这里直接给出 wifi，避免整段定位初始化被中断。
        var gtgoNetTimer = setInterval(function () {
          try {
            var svc = window.hcm_integrateService;
            if (svc && typeof svc.getNetWorkType === 'function' && !svc.__gtgoNetPatched) {
              try { Object.defineProperty(svc, '__gtgoNetPatched', { value: true, configurable: true }); } catch (e) {}
              svc.getNetWorkType = function () { return Promise.resolve('wifi'); };
            }
            if (svc && typeof svc.isIntegrateSelectImage === 'function' && !svc.__gtgoSelectPatched) {
              try { Object.defineProperty(svc, '__gtgoSelectPatched', { value: true, configurable: true }); } catch (e) {}
              // 不用微信 wx.chooseImage/uploadImage（依赖微信媒体服务器），改走 HCM 页面自带的
              // 标准文件选择与 /hcm/img 上传，WKWebView 可直接调起系统拍照/相册。
              svc.isIntegrateSelectImage = function () { return false; };
            }
            if (svc && svc.__gtgoNetPatched && svc.__gtgoSelectPatched) {
              clearInterval(gtgoNetTimer);
            }
          } catch (e) {}
        }, 30);
        setTimeout(function () { clearInterval(gtgoNetTimer); }, 20000);
      } catch (e) {}
      try {
        window.addEventListener('error', function (e) {
          try { log('err:' + String((e && e.message) || '').slice(0, 90)); } catch (_) {}
        });
      } catch (e) {}

      // navigator.geolocation 包装：真实定位失败/超时回固定坐标。
      try {
        var geo = navigator.geolocation;
        var pos = function (fixed) {
          return {
            coords: {
              latitude: fixed.latitude,
              longitude: fixed.longitude,
              accuracy: fixed.accuracy,
              altitude: null,
              altitudeAccuracy: null,
              heading: null,
              speed: null
            },
            timestamp: Date.now()
          };
        };
        // 不调用 WebKit 原生定位，避免 hcmcloud.cn 出现在系统位置记录；
        // 自定义位置直接返回桥接坐标，否则走 App 自己的 gtLocation 取真实位置并兜底桥接坐标。
        geo.getCurrentPosition = function (success, failure, options) {
          log('nav:getCurrentPosition');
          if (FORCE_FIXED) {
            if (success) { try { success(pos(FIXED)); } catch (e) {} }
            return;
          }
          requestLocation('gcj02', function (loc) {
            if (success) { try { success(pos(loc || FIXED)); } catch (e) {} }
          });
        };
        geo.watchPosition = function (success, failure, options) {
          log('nav:watchPosition');
          if (FORCE_FIXED) {
            var fireFixed = function () {
              try { if (success) { success(pos(FIXED)); } } catch (e) {}
            };
            fireFixed();
            return setInterval(fireFixed, 3000);
          }
          geo.getCurrentPosition(success, failure, options);
          return setInterval(function () { geo.getCurrentPosition(success, failure, options); }, 3000);
        };
        geo.clearWatch = function (id) { clearInterval(id); };
      } catch (e) {}

      // WKWebView 的 Permissions API 对 geolocation 固定返回 denied，
      // HCM 打卡页据此直接判定「定位授权失败」而不调用 getCurrentPosition。
      // 实际定位由上面的 geolocation 包装（含固定坐标兜底）负责，这里放行。
      try {
        if (navigator.permissions && typeof navigator.permissions.query === 'function' && !navigator.permissions.__gtgoPatched) {
          var originalPermissionQuery = navigator.permissions.query.bind(navigator.permissions);
          navigator.permissions.query = function (desc) {
            if (desc && desc.name === 'geolocation') {
              return Promise.resolve({ state: 'granted', onchange: null });
            }
            return originalPermissionQuery(desc);
          };
          navigator.permissions.__gtgoPatched = true;
        }
      } catch (e) {}

      // 打卡页初始化会先调用 punch.wifi.check 判断是否在考勤 Wi-Fi 内；
      // 该接口在部分网络/网关下会被边缘 WAF 返回 4xx/5xx，导致 Promise 拒绝后
      // 整个定位初始化流程中断。这里统一按「不在 Wi-Fi 考勤点」成功返回，
      // 让页面继续走微信/系统定位（官方页面在非 Wi-Fi 时也是同一分支）。
      //
      // 同时，公网入口的瑞数 WAF 会随机拦截同源 /api 读接口
      // （geocheck、位置解析、meta 等返回 400/403/404/5xx），页面没有重试，
      // 一旦命中就卡在「位置定位中」。这里对幂等读接口做透明重试：
      // 用新的 XHR 走完整 WAF hook 重新请求，最后一次结果回填给原 XHR。
      // 带副作用的提交类接口（create/update/delete/...）不重试，避免重复提交。
      try {
        var XHR = window.XMLHttpRequest;
        if (XHR && XHR.prototype && !XHR.prototype.__gtgoApiRetry) {
          var proto = XHR.prototype;
          var originalOpen = proto.open;
          var originalSend = proto.send;
          var originalSetHeader = proto.setRequestHeader;
          var RETRY_STATUS = { 400: 1, 403: 1, 404: 1, 405: 1, 412: 1, 429: 1, 500: 1, 501: 1, 502: 1, 503: 1, 504: 1, 505: 1 };
          var MUTATING_KEYS = ['.create', '.save', '.edit', '.update', '.delete', '.submit', '.send', '.upload', '.import', '.remove', '.approve', '.reject'];
          var MAX_ATTEMPTS = 3;
          var RETRY_DELAYS = [180, 320];
          proto.open = function (method, url) {
            if (!this.__gtgoInternal) {
              try {
                this.__gtgoReq = {
                  args: Array.prototype.slice.call(arguments),
                  url: String(url || ''),
                  headers: []
                };
              } catch (e) {}
            }
            return originalOpen.apply(this, arguments);
          };
          proto.setRequestHeader = function (name, value) {
            try {
              if (!this.__gtgoInternal && this.__gtgoReq) {
                this.__gtgoReq.headers.push([String(name), String(value)]);
              }
            } catch (e) {}
            return originalSetHeader.apply(this, arguments);
          };
          proto.send = function (body) {
            if (this.__gtgoInternal) { return originalSend.apply(this, arguments); }
            var xhr = this;
            var req = this.__gtgoReq;
            if (!req) { return originalSend.apply(this, arguments); }
            var reqUrl = req.url;
            var done = false;
            function finish(status, statusText, text, headers, respURL) {
              try {
                Object.defineProperty(xhr, 'readyState', { value: 4, configurable: true });
                Object.defineProperty(xhr, 'status', { value: status, configurable: true });
                Object.defineProperty(xhr, 'statusText', { value: statusText || '', configurable: true });
                Object.defineProperty(xhr, 'responseText', { value: text || '', configurable: true });
                Object.defineProperty(xhr, 'response', { value: text || '', configurable: true });
                Object.defineProperty(xhr, 'responseURL', { value: respURL || reqUrl, configurable: true });
                xhr.getAllResponseHeaders = function () { return headers || ''; };
                xhr.getResponseHeader = function (name) {
                  var list = String(headers || '').split(String.fromCharCode(10));
                  for (var i = 0; i < list.length; i++) {
                    var idx = list[i].indexOf(':');
                    if (idx > 0 && list[i].slice(0, idx).trim().toLowerCase() === String(name).toLowerCase()) {
                      return list[i].slice(idx + 1).trim();
                    }
                  }
                  return null;
                };
              } catch (e) {}
              try { xhr.dispatchEvent(new Event('readystatechange')); } catch (e) {}
              try { xhr.dispatchEvent(new Event('load')); } catch (e) {}
              try { xhr.dispatchEvent(new Event('loadend')); } catch (e) {}
            }
            var isHcmApi = reqUrl.indexOf('/hcm/api/') >= 0 || reqUrl.indexOf('/api/') === 0 || reqUrl.indexOf('/hcm/api') === 0;
            var mutating = false;
            for (var mk = 0; mk < MUTATING_KEYS.length; mk++) {
              if (reqUrl.indexOf(MUTATING_KEYS[mk]) >= 0) { mutating = true; break; }
            }
            // get_auth 会切换服务端会话加密密钥，重放会导致页面与服务器密钥错位。
            if (reqUrl.indexOf('auth/get_auth') >= 0) {
              return originalSend.apply(this, arguments);
            }
            var allowMutatingRetry = reqUrl.indexOf('time.sign.in.create') >= 0;
            if (!isHcmApi || (mutating && !allowMutatingRetry)) {
              return originalSend.apply(this, arguments);
            }
            // JSL 每请求 token：URL query 名与请求头同名；重放前清掉旧 token，
            // 让新建 XHR 经 WAF hook 重新生成，避免旧 token/重复 token 被边缘拒绝。
            var replayReq = (function () {
              var removed = {};
              var std = { accept: 1, 'content-type': 1, 'content-length': 1, 'accept-encoding': 1, 'accept-language': 1, 'cache-control': 1, 'x-requested-with': 1 };
              var args = req.args.slice();
              var queryKeys = {};
              if (args.length > 1 && typeof args[1] === 'string') {
                var rawUrl = args[1];
                var qi0 = rawUrl.indexOf('?');
                if (qi0 >= 0) {
                  var qpart = rawUrl.slice(qi0 + 1);
                  var hi0 = qpart.indexOf('#');
                  if (hi0 >= 0) { qpart = qpart.slice(0, hi0); }
                  qpart.split('&').forEach(function (kv) {
                    if (!kv) { return; }
                    var k = kv.split('=')[0];
                    try { k = decodeURIComponent(k); } catch (e) {}
                    queryKeys[String(k).toLowerCase()] = 1;
                  });
                }
              }
              for (var i = 0; i < req.headers.length; i++) {
                var hn = String(req.headers[i][0]).toLowerCase();
                if (!std[hn] && queryKeys[hn]) { removed[hn] = true; }
              }
              if (args.length > 1 && typeof args[1] === 'string') {
                var url = args[1];
                var hashIdx = url.indexOf('#');
                var hashPart = '';
                if (hashIdx >= 0) { hashPart = url.slice(hashIdx); url = url.slice(0, hashIdx); }
                var qi = url.indexOf('?');
                if (qi >= 0) {
                  var base = url.slice(0, qi);
                  var kept = [];
                  url.slice(qi + 1).split('&').forEach(function (kv) {
                    if (!kv) { return; }
                    var k = kv.split('=')[0];
                    try { k = decodeURIComponent(k); } catch (e) {}
                    if (removed[String(k).toLowerCase()]) { return; }
                    kept.push(kv);
                  });
                  args[1] = base + (kept.length ? '?' + kept.join('&') : '') + hashPart;
                } else {
                  args[1] = url + hashPart;
                }
              }
              var headers = req.headers.filter(function (h) {
                return !removed[String(h[0]).toLowerCase()];
              });
              return { args: args, headers: headers };
            })();
            var maxAttempts = allowMutatingRetry ? 8 : MAX_ATTEMPTS;
            var retryDelays = allowMutatingRetry ? [300, 500, 800, 1200, 1600, 2200, 3000] : RETRY_DELAYS;
            var attempt = 0;
            function nextAttempt() {
              if (done) { return; }
              attempt += 1;
              var internal = new XHR();
              internal.__gtgoInternal = true;
              var finished = false;
              var timer = setTimeout(function () {
                try { internal.abort(); } catch (e) {}
                handle(0, '', '', '', reqUrl);
              }, 6000);
              function handle(status, statusText, text, headers, respURL) {
                if (finished) { return; }
                finished = true;
                clearTimeout(timer);
                var retryable = status === 0 || RETRY_STATUS[status] === 1;
                if (status === 200 && (!text || String(text).trim().charAt(0) === '<')) { retryable = true; }
                if (retryable && reqUrl.indexOf('time.sign.in.field.wifi.check') >= 0) {
                  // 考勤 Wi-Fi 校验失败按「不在考勤 Wi-Fi」继续走定位，不再等待重试。
                  status = 200;
                  statusText = 'OK';
                  headers = 'content-type: application/json';
                  text = JSON.stringify({ result: { success: false } });
                  retryable = false;
                } else if (retryable && reqUrl.indexOf('time.sign.in.punch.wifi.check') >= 0) {
                  status = 200;
                  statusText = 'OK';
                  headers = 'content-type: application/json';
                  text = JSON.stringify({ result: { success: false } });
                  retryable = false;
                } else if (retryable && reqUrl.indexOf('wx_js_sign') >= 0) {
                  // 微信 JS-SDK 签名接口在边缘 WAF 下会返回 412；页面只是用它配置 wx.config，
                  // 在假桥环境中返回与真实结构一致的签名占位，避免 412 弹窗和无效重试。
                  status = 200;
                  statusText = 'OK';
                  headers = 'content-type: application/json';
                  text = JSON.stringify({
                    js_sign: {
                      timestamp: Math.floor(Date.now() / 1000),
                      appId: 'wxd209e8d8d56cf2bf',
                      signature: 'gtgo',
                      debug: false,
                      nonceStr: 'gtgo',
                      jsApiList: ['chooseImage', 'previewImage', 'getLocation', 'openLocation', 'uploadImage', 'scanQRCode', 'hideMenuItems', 'showMenuItems', 'onMenuShareAppMessage', 'onMenuShareTimeline', 'getNetworkType', 'startSearchBeacons', 'stopSearchBeacons', 'onSearchBeacons']
                    },
                    location_sign: {}
                  });
                  retryable = false;
                } else if (retryable && reqUrl.indexOf('attend.signin.geocheck.without.regeo') >= 0) {
                  // 范围校验是快速预判；被边缘 WAF 拦截时立即给出未匹配结果继续，
                  // 真正的打卡点匹配由后续 time.sign.in.field.geo.check 服务端结果决定。
                  status = 200;
                  statusText = 'OK';
                  headers = 'content-type: application/json';
                  text = JSON.stringify({
                    result: { success: false, timestamp: Date.now(), matchtype: 0, match_type: 0, locations: [] }
                  });
                  retryable = false;
                }
                var geoCheck = reqUrl.indexOf('time.sign.in.field.geo.check') >= 0 || reqUrl.indexOf('time.sign.in.punch.geo.check') >= 0;
                if (retryable && geoCheck && attempt >= 2) {
                  // 定位范围校验被边缘 WAF 连续拦截时快速降级，避免卡 17 秒并弹 412。
                  status = 200;
                  statusText = 'OK';
                  headers = 'content-type: application/json';
                  text = JSON.stringify({ result: { success: false, matchtype: 0, timestamp: Date.now(), match_type: 0, locations: [], hash: '' } });
                  retryable = false;
                }
                if (retryable && attempt < maxAttempts && !done) {
                  var delay = geoCheck ? 350 : retryDelays[Math.min(attempt - 1, retryDelays.length - 1)];
                  setTimeout(nextAttempt, delay);
                  return;
                }
                if (retryable && allowMutatingRetry) {
                  // 重试耗尽仍是边缘错误页/空响应时，明确作为错误交给页面，
                  // 避免 HCM 把 200 空 HTML 误当成成功并跳到空的「外勤成功」页。
                  status = 502;
                  statusText = 'Bad Gateway';
                  headers = 'content-type: text/html';
                  if (!text) { text = '<html></html>'; }
                }
                if (done) { return; }
                done = true;
                finish(status, statusText, text, headers, respURL);
              }
              try {
                internal.open.apply(internal, replayReq.args);
                if (xhr.withCredentials) { internal.withCredentials = true; }
                if (xhr.responseType) { internal.responseType = xhr.responseType; }
                for (var i = 0; i < replayReq.headers.length; i++) {
                  try { internal.setRequestHeader(replayReq.headers[i][0], replayReq.headers[i][1]); } catch (e) {}
                }
              } catch (e) {
                handle(0, '', '', '', reqUrl);
                return;
              }
              internal.addEventListener('loadend', function () {
                var text = '';
                try {
                  text = internal.responseType === 'json' ? JSON.stringify(internal.response) : internal.responseText;
                } catch (e) {}
                var headers = '';
                try { headers = internal.getAllResponseHeaders(); } catch (e) {}
                handle(internal.status, internal.statusText, text, headers, internal.responseURL || reqUrl);
              });
              try {
                internal.send(body);
              } catch (e) {
                handle(0, '', '', '', reqUrl);
              }
            }
            nextAttempt();
          };
          proto.__gtgoApiRetry = true;
        }
      } catch (e) {}

      try {
        var evt = document.createEvent('Event');
        evt.initEvent('WeixinJSBridgeReady', true, true);
        document.dispatchEvent(evt);
        window.dispatchEvent(evt);
      } catch (e) {}
      try {
        if (typeof window.onWeixinJSBridgeReady === 'function') { window.onWeixinJSBridgeReady(); }
      } catch (e) {}
    })();
    """
}
