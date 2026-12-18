// Mete el diccionario de idiomas en index.html (justo después de <body>) y copia la app a la carpeta del iPhone.
// Uso: node i18n/generar.js
const fs = require("fs"), path = require("path");
const dir = __dirname, root = path.join(dir, "..");
const base = require("./base.json"), aj = require("./ajustes.json");
const es = Object.keys(base.en);
for (const l of ["en", "pt"]) for (const k of Object.keys(aj[l])) if (!es.includes(k)) es.push(k);
const datos = { es, en: es.map(k => aj.en[k] ?? base.en[k] ?? ""), pt: es.map(k => aj.pt[k] ?? base.pt[k] ?? ""), html: aj.html, frt: aj.frt };
for (const l of ["en", "pt"]) es.forEach((k, i) => {
  const a = (k.match(/\{\d\}/g) || []).sort().join(), b = (datos[l][i].match(/\{\d\}/g) || []).sort().join();
  if (a !== b) throw new Error(`Huecos distintos (${l}): ${k} → ${datos[l][i]}`);
});
const js = fs.readFileSync(path.join(dir, "runtime.js"), "utf8").replace("/*DATOS*/null/*FIN*/", JSON.stringify(datos));
const file = path.join(root, "index.html");
let html = fs.readFileSync(file, "utf8");
const bloque = `<script id="moon-i18n">\n${js}</script>\n`;
const re = /<script id="moon-i18n">[\s\S]*?<\/script>\n/;
html = re.test(html) ? html.replace(re, () => bloque) : html.replace("<body>\n", () => "<body>\n" + bloque);
fs.writeFileSync(file, html);
const ios = path.join(root, "ios/App/App/public/index.html");
if (fs.existsSync(ios)) fs.copyFileSync(file, ios);
console.log(`idiomas: ${es.length} textos, ${(bloque.length / 1024).toFixed(0)} KB`);
