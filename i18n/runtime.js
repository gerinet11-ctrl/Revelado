// Idioma de la app: español, portugués o inglés según el idioma del aparato.
// El código y el HTML están escritos en español; aquí se cambian al vuelo los textos, los títulos de los botones
// y los avisos usando un diccionario traducido con DeepL (i18n/base.json + i18n/ajustes.json, ver i18n/generar.js).
// Para probar otro idioma: ?lang=en, ?lang=pt o localStorage "moon-lang".
(function () {
  var lang = "";
  try { lang = new URLSearchParams(location.search).get("lang") || localStorage.getItem("moon-lang") || ""; } catch (e) {}
  if (!lang) lang = (navigator.languages && navigator.languages[0]) || navigator.language || "es";
  lang = String(lang).toLowerCase();
  var L = lang.indexOf("es") === 0 ? "es" : lang.indexOf("pt") === 0 ? "pt" : "en";
  window.__moonLang = L;
  document.documentElement.lang = L === "pt" ? "pt-BR" : L;

  // Cambios de texto según el aparato (Android y Mac), escritos en español. Con el español se aplican tal cual
  // (en el código principal); con otro idioma, la frase ya cambiada se busca en el diccionario y, si no está,
  // se traduce la original y se le aplica el cambio equivalente en ese idioma (FRT).
  var ANDROID = !!(window.Capacitor && window.Capacitor.getPlatform && window.Capacitor.getPlatform() === "android");
  var MAC = !!window.__moonMac;
  window.__moonFR = ANDROID ? [
      [/En el ordenador se descarga en tu carpeta de descargas\. En el iPhone se abre el menú de compartir: elige «Guardar imagen» y la foto va a Fotos\./g, "Se guarda en tu galería, en la carpeta Moon."],
      [/En el iPhone se abre el menú de compartir: elige «Guardar video» y va a Fotos\./g, "Se guarda en tu galería, en la carpeta Moon."],
      [/ \(en el iPhone, desde la app Archivos\)/g, ""],
      [/Actívalo en Ajustes → Moon → Fotos/g, "Actívalo en Ajustes → Aplicaciones → Moon → Permisos"],
      [/\ben Fotos\b/g, "en la galería"], [/\ba Fotos\b/g, "a la galería"]
    ] : MAC ? [
      [/acerca la foto con dos dedos/g, "acerca la foto (pellizca en el trackpad o usa + y −)"],
      [/y lo mueves con el dedo/g, "y lo arrastras con el ratón o el trackpad"],
      [/Elige una canción guardada en tu teléfono \(en el iPhone, desde la app Archivos\)/g, "Elige una canción de tu Mac"],
      [/Arrastra el video con el dedo para elegir qué parte se ve, o pellizca para acercar\./g, "Arrastra el video para elegir qué parte se ve, o pellizca en el trackpad para acercar."],
      [/En el ordenador se descarga en tu carpeta de descargas\. En el iPhone se abre el menú de compartir: elige «Guardar imagen» y la foto va a Fotos\./g, "Se guarda en tu app Fotos."],
      [/En el iPhone se abre el menú de compartir: elige «Guardar video» y va a Fotos\./g, "Se guarda en tu app Fotos."],
      [/de tu galería/g, "de tu Mac"],
      [/Actívalo en Ajustes → Moon → Fotos/g, "Actívalo en Ajustes del Sistema → Privacidad y seguridad → Fotos → Moon"],
      [/\bToca /g, "Pulsa "], [/ toca /g, " pulsa "], [/\bToca «/g, "Pulsa «"]
    ] : null;

  window.moonT = function (s) { return s; };
  if (L === "es") return;

  var D = /*DATOS*/null/*FIN*/;
  var FRT = (D.frt[L] || {})[ANDROID ? "android" : MAC ? "mac" : "x"] || [];
  FRT = FRT.map(function (p) { return [new RegExp(p[0], "g"), p[1]]; });
  var map = new Map(), pats = [], html = [];
  var esc = function (s) { return s.replace(/[.*+?^$()|[\]\\{}]/g, "\\$&"); };
  var norm = function (s) { return s.replace(/\s+/g, " ").trim(); };
  var compile = function (k) {
    var parts = k.split(/\{(\d)\}/), re = "^", idx = [];
    for (var i = 0; i < parts.length; i++) {
      if (i % 2) { re += "([\\s\\S]+?)"; idx.push(+parts[i]); } else re += esc(parts[i]);
    }
    return [new RegExp(re + "$"), idx];
  };
  D.es.forEach(function (k, i) {
    var v = D[L][i];
    if (!v) return;
    if (/\{\d\}/.test(k)) { var c = compile(k); pats.push([c[0], c[1], v, k]); } else map.set(k, v);
  });
  // Primero los patrones más concretos (más texto fijo), para que «· {0}» no tape a «· {0} clips».
  var fijo = function (k) { return k.replace(/\{\d\}/g, "").length; };
  pats.sort(function (a, b) { return fijo(b[3]) - fijo(a[3]); });
  D.html.forEach(function (h) { var c = compile(norm(h.es)); html.push([c[0], c[1], h[L]]); });
  var piece = function (g) { if (g == null) return ""; var t = map.get(norm(g)); return t == null ? g : t; };
  var fill = function (tpl, m, idx) {
    return tpl.replace(/\{(\d)\}/g, function (_, n) { return piece(m[idx.indexOf(+n) + 1]); });
  };
  var look = function (s) {
    var t = map.get(s);
    if (t != null) return t;
    for (var i = 0; i < pats.length; i++) { var m = pats[i][0].exec(s); if (m) return fill(pats[i][2], m, pats[i][1]); }
    return null;
  };
  var FR = window.__moonFR;
  var tr = function (s) {
    if (s == null) return s;
    s = String(s);
    var k = norm(s);
    if (!k || !/[a-záéíóúñ¿¡]/i.test(k)) return s;
    var r = null, i;
    if (FR) { var f = k; for (i = 0; i < FR.length; i++) f = f.replace(FR[i][0], FR[i][1]); if (f !== k) r = look(f); }
    if (r == null) { r = look(k); if (r != null) for (i = 0; i < FRT.length; i++) r = r.replace(FRT[i][0], FRT[i][1]); }
    if (r == null) { if (window.__moonI18nMiss) window.__moonI18nMiss(k); return s; }
    return s.match(/^\s*/)[0] + r + s.match(/\s*$/)[0];
  };
  window.moonT = tr;

  var ATTR = ["title", "aria-label", "placeholder", "alt"];
  var INLINE = { B: 1, STRONG: 1, I: 1, EM: 1, KBD: 1 };
  var done = new WeakMap();
  var skip = function (el) { return el.closest && el.closest("[data-notr],script,style,[contenteditable=true],[contenteditable='']"); };
  var doText = function (n) {
    if (done.get(n) === n.nodeValue) return;
    var p = n.parentElement;
    if (!p || p.tagName === "TEXTAREA" || skip(p)) return;
    var v = tr(n.nodeValue);
    if (v !== n.nodeValue) n.nodeValue = v;
    done.set(n, n.nodeValue);
  };
  var doAttrs = function (el) {
    for (var i = 0; i < ATTR.length; i++) {
      var a = ATTR[i], v = el.getAttribute(a);
      if (v && el["__tr" + a] !== v) { var t = tr(v); if (t !== v) el.setAttribute(a, t); el["__tr" + a] = t; }
    }
  };
  // Frases con partes en negrita (p. ej. «Paso del clip <b>1</b> al <b>2</b>…»): se traducen enteras.
  var doMixed = function (el) {
    var kids = el.childNodes, hasText = false, hasInline = false;
    for (var i = 0; i < kids.length; i++) {
      var c = kids[i];
      if (c.nodeType === 3) { if (c.nodeValue.trim()) hasText = true; }
      else if (c.nodeType === 1) { if (INLINE[c.tagName] && c.children.length === 0) hasInline = true; else return false; }
    }
    if (!hasText || !hasInline) return false;
    var h = norm(el.innerHTML);
    for (var j = 0; j < html.length; j++) {
      var m = html[j][0].exec(h);
      if (m) { var out = fill(html[j][2], m, html[j][1]); for (var q = 0; q < FRT.length; q++) out = out.replace(FRT[q][0], FRT[q][1]); el.innerHTML = out; el.__trh = norm(el.innerHTML); return true; }
    }
    return el.__trh === h;
  };
  var walk = function (n) {
    if (!n) return;
    if (n.nodeType === 3) return doText(n);
    if (n.nodeType !== 1 || skip(n)) return;
    doAttrs(n);
    if (n.tagName === "TEXTAREA") return;
    if (html.length && doMixed(n)) return;
    for (var c = n.firstChild; c; c = c.nextSibling) walk(c);
  };
  var obs = new MutationObserver(function (ms) {
    for (var i = 0; i < ms.length; i++) {
      var m = ms[i];
      if (m.type === "childList") {
        if (html.length && m.target.nodeType === 1 && !skip(m.target) && doMixed(m.target)) continue;
        m.addedNodes.forEach(walk);
      } else if (m.type === "characterData") {
        var p = m.target.parentElement;
        if (p && html.length && doMixed(p)) continue;
        doText(m.target);
      } else if (m.type === "attributes") doAttrs(m.target);
    }
  });
  obs.observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ATTR });
  document.addEventListener("DOMContentLoaded", function () { walk(document.body); });
  ["alert", "confirm", "prompt"].forEach(function (f) {
    var o = window[f];
    if (typeof o === "function") window[f] = function (m) { var a = [].slice.call(arguments); a[0] = tr(m); return o.apply(window, a); };
  });
})();
