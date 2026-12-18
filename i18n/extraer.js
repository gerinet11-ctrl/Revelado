// Saca los textos visibles en español de index.html (HTML, atributos y cadenas del JS).
const fs = require("fs"), acorn = require("acorn"), walk = require("acorn-walk"), parse5 = require("parse5");
const html = fs.readFileSync(process.argv[2], "utf8");
const out = new Map();   // texto -> {from}
const ATTRS = ["title", "aria-label", "placeholder", "alt", "aria-description", "data-tip"];
const natural = s => {
  const t = s.trim();
  if (t.length < 2 || !/[A-Za-zÁÉÍÓÚáéíóúñÑ]/.test(t)) return false;
  if (/^[\w-]+$/.test(t) && !/[áéíóúñÁÉÍÓÚÑ]/.test(t) && !/^[A-ZÁÉÍÓÚ][a-záéíóúñ]+$/.test(t)) return false;   // ids, clases, palabras de código en minúscula
  if (/^(https?:|mailto:|data:|#|\.|\/|var\(|rgba?\(|url\()/.test(t)) return false;
  const sinHuecos = t.replace(/\{\d\}/g, "");
  if (/[{};]|=>|\bfunction\b|^\s*[\w-]+\s*:\s*[^\s]/.test(sinHuecos) && !/[¿¡áéíóúñ]/.test(t)) return false;
  if (/^[\w\s.#\[\]="':>,*()-]+$/.test(t) && !/\s[a-záéíóúñ]{2,}\s/i.test(" " + t + " ")) return false;   // selectores
  return true;
};
const add = (s, from) => { const t = s.replace(/\s+/g, " ").trim(); if (natural(t) && !out.has(t)) out.set(t, from); };
// Un texto con etiquetas HTML se parte en los trozos de texto entre etiquetas
const addMarkup = (s, from) => {
  if (/<[a-z\/!]/i.test(s)) {
    for (const part of s.split(/<[^>]*>/)) add(part.replace(/&nbsp;/g, " "), from);
    for (const m of s.matchAll(/\b(?:title|aria-label|placeholder|alt)="([^"$]*)"/g)) add(m[1], from + ":attr");
  } else add(s, from);
};
const doc = parse5.parse(html);
const scripts = [];
(function visit(n, inScript) {
  if (n.nodeName === "script") { const c = (n.childNodes || []).map(x => x.value || "").join(""); if (c.trim()) scripts.push(c); return; }
  if (n.nodeName === "style") return;
  if (n.nodeName === "#text") add(n.value, "html");
  for (const a of n.attrs || []) if (ATTRS.includes(a.name)) add(a.value, "attr");
  if (n.nodeName === "title") add((n.childNodes || []).map(x => x.value).join(""), "title");
  for (const c of n.content ? n.content.childNodes : n.childNodes || []) visit(c);
})(doc);
for (const code of scripts) {
  let ast; try { ast = acorn.parse(code, { ecmaVersion: "latest", sourceType: "script" }); } catch (e) { console.error("parse", e.message); continue; }
  walk.full(ast, (node, _st, type) => {
    if (node.type === "Literal" && typeof node.value === "string") addMarkup(node.value, "js");
    if (node.type === "BinaryExpression" && node.operator === "+" && !node.__inner) {
      // "Guardando " + nombre + "…"  →  "Guardando {0}…"
      const partes = [];
      (function flat(n) { if (n.type === "BinaryExpression" && n.operator === "+") { n.__inner = true; flat(n.left); flat(n.right); } else partes.push(n); })(node);
      node.__inner = false;
      if (partes.some(p => p.type === "Literal" && typeof p.value === "string" && /[a-záéíóúñ]{3}/i.test(p.value))) {
        let s = "", k = 0;
        for (const p of partes) s += (p.type === "Literal" && typeof p.value === "string") ? p.value : (p.type === "TemplateLiteral" && !p.expressions.length) ? p.quasis[0].value.cooked : "{" + (k++) + "}";
        if (k) addMarkup(s, "concat");
      }
    }
    if (node.type === "TemplateLiteral") {
      let s = ""; node.quasis.forEach((q, i) => { s += q.value.cooked; if (i < node.expressions.length) s += "{" + i + "}"; });
      addMarkup(s, "tpl");
    }
  });
}
const lista = [...out.keys()];
fs.writeFileSync(process.argv[3], JSON.stringify(lista, null, 1));
console.log("textos:", lista.length, "caracteres:", lista.join("").length);
