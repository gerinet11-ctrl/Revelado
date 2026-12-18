// Capturas de la App Store (iPhone 6,1", 1206 × 2622) con la app en cada idioma.
// Uso: node fastlane/capturas/generar.js <en|pt> <carpeta-salida> <carpeta-medios>
// La carpeta de medios tiene lupinos.jpg (foto) y montanas.mp4 (video). La app se sirve en http://localhost:8765.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const [lang, out, medios] = process.argv.slice(2);
const TXT = {
  en: { titulos: ["Photo and video,\nall in one place", "Light and color\nat your fingertip", "The right size\nfor every network", "Filters for\nyour videos", "Your video,\nany format"], video: "My video" },
  pt: { titulos: ["Fotos e vídeos,\ntudo em um só lugar", "Luz e cor na ponta\ndos seus dedos", "O tamanho certo\npara cada rede", "Filtros para\nseus vídeos", "Seu vídeo, em\nqualquer formato"], video: "Meu vídeo" },
}[lang];
const nombres = ["1-menu", "2-ajustes", "3-tamano", "4-filtros-video", "5-formato-video"];
(async () => {
  fs.mkdirSync(out, { recursive: true });
  const b = await chromium.launch();
  const ctx = await b.newContext({ viewport: { width: 402, height: 824 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true,
    locale: lang === "pt" ? "pt-BR" : "en-US",
    userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1" });
  const pg = await ctx.newPage();
  await pg.goto("http://localhost:8765/index.html"); await pg.waitForTimeout(1500);
  await pg.evaluate(() => { document.getElementById("splash").click(); const w = document.getElementById("wl-go"); if (!document.getElementById("wl-modal").hidden) w.click(); });
  await pg.waitForTimeout(900);
  await pg.addStyleTag({ content: "#toast, #v-play { display: none !important; }" });
  const app = [];
  app.push(await pg.screenshot());
  await pg.click("#home-foto"); await pg.waitForTimeout(300);
  await pg.setInputFiles("#file-input", path.join(medios, "lupinos.jpg")); await pg.waitForTimeout(1500);
  await pg.click("#tab-ajustes"); await pg.waitForTimeout(200);
  await pg.evaluate(() => { const b = document.querySelector('[data-k="exposure"], #adj-exposure'); if (b) b.click(); });
  await pg.waitForTimeout(400); app.push(await pg.screenshot());
  await pg.click("#tab-tamano"); await pg.waitForTimeout(600); app.push(await pg.screenshot());
  await pg.evaluate(() => window.__moonAtras && window.__moonAtras()); await pg.waitForTimeout(300);
  await pg.evaluate(() => { const h = document.getElementById("home-back"); if (h && h.offsetParent) h.click(); });
  await pg.click("#home-video"); await pg.waitForTimeout(300);
  await pg.setInputFiles("#video-input", path.join(medios, "montanas.mp4")); await pg.waitForTimeout(3500);
  await pg.fill("#v-name", TXT.video); await pg.press("#v-name", "Enter");
  await pg.click('[data-vt="filtros"]'); await pg.waitForTimeout(500);
  await pg.evaluate(() => { const p = document.querySelectorAll("#v-presets .preset"); if (p[1]) p[1].click(); });
  await pg.click("#v-pp"); await pg.waitForTimeout(3000); await pg.click("#v-pp"); await pg.waitForTimeout(500);
  app.push(await pg.screenshot());
  await pg.click('[data-vt="formato"]'); await pg.waitForTimeout(400);
  await pg.evaluate(() => { const f = document.querySelector('[data-f="1:1"]'); if (f) f.click(); });
  await pg.click("#v-pp"); await pg.waitForTimeout(8000); await pg.click("#v-pp"); await pg.waitForTimeout(500);
  app.push(await pg.screenshot());
  // Composición: título arriba y la app dentro de un marco redondeado
  const fuente = fs.readFileSync(path.join(__dirname, "../../fonts/bricolage.woff2")).toString("base64");
  const comp = await b.newPage({ viewport: { width: 1206, height: 2622 }, deviceScaleFactor: 1 });
  for (let i = 0; i < app.length; i++) {
    const img = app[i].toString("base64");
    await comp.setContent(`<!doctype html><style>
      @font-face { font-family: B; src: url(data:font/woff2;base64,${fuente}); font-weight: 200 800; }
      html,body { margin: 0; width: 1206px; height: 2622px; overflow: hidden; }
      body { background: radial-gradient(ellipse 900px 620px at 50% 200px, #6a4a22 0%, #2a1d11 55%, #15110d 100%); font-family: B, sans-serif; }
      h1 { position: absolute; top: 120px; left: 0; right: 0; margin: 0; text-align: center; color: #f6ecdc; font-size: 112px; line-height: 1.08; font-weight: 700; letter-spacing: -1px; white-space: pre-line; }
      .tel { position: absolute; left: 112px; top: 513px; width: 983px; height: 2014px; border-radius: 64px; overflow: hidden; background: #111;
             box-shadow: 0 0 0 7px #2c241b, 0 40px 120px rgba(0,0,0,.55); }
      .tel img { width: 100%; height: 100%; display: block; }
    </style><h1>${TXT.titulos[i]}</h1><div class="tel"><img src="data:image/png;base64,${img}"></div>`);
    await comp.waitForTimeout(300);
    await comp.screenshot({ path: path.join(out, nombres[i] + ".png") });
  }
  console.log("capturas listas:", out);
  await b.close();
})();
