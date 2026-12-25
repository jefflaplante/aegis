// Product page images from raw simulator shots:
//   node appstore/compose.js [name ...]
// Reads slides.json and raw/<device>/<shot>.jpg, writes final/<device>/<name>.png
// at Apple's sizes (no alpha). Fonts (Chakra Petch, OFL) are fetched into
// $FONT_CACHE once.
const { chromium } = require('playwright'), fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const cache = process.env.FONT_CACHE || '/tmp/aegis-fonts', here = __dirname;
fs.mkdirSync(cache, { recursive: true });
const font = (weight, file) => {
  const to = path.join(cache, file);
  if (!fs.existsSync(to)) execFileSync('curl', ['-sSfo', to, 'https://fonts.gstatic.com/s/chakrapetch/v13/' + file]);
  return `@font-face{font-family:Chakra;font-weight:${weight};src:url(data:font/ttf;base64,${fs.readFileSync(to).toString('base64')})}`;
};
const fonts = font(500, 'cIflMapbsEk7TDLdtEz1BwkebIlFQA.ttf') + font(600, 'cIflMapbsEk7TDLdtEz1BwkeQI5FQA.ttf');
const sizes = {
  iphone: { w: 1320, h: 2868, title: 118, sub: 50, top: 150, gap: 96, shot: 1090, radius: 150, bezel: 22 },
  // The watch's pictures go up as they are, without a headline.
  watch: { w: 422, h: 514, plain: true },
  ipad: { w: 2752, h: 2064, title: 124, sub: 54, top: 104, gap: 76, shot: 2230, radius: 56, bezel: 30 },
};
const page = (d, s, img) => `<!doctype html><style>${fonts}
*{box-sizing:border-box;margin:0}body{width:${d.w}px;height:${d.h}px;overflow:hidden;background:#04070C;font-family:Chakra;color:#D9ECF7;text-align:center;position:relative}
.glow{position:absolute;inset:0;background:radial-gradient(ellipse 75% 42% at 50% 30%,${s.tint}40,transparent 72%)}
.grid{position:absolute;inset:0;opacity:.35;background-image:linear-gradient(#1D334666 2px,transparent 2px),linear-gradient(90deg,#1D334666 2px,transparent 2px);background-size:110px 110px;mask-image:linear-gradient(#000,transparent 60%)}
main{position:relative;height:100%;padding-top:${d.top}px}
h1{font-weight:600;font-size:${d.title}px;line-height:1.08;letter-spacing:-.01em;text-wrap:balance;padding:0 90px}
p{font-weight:500;font-size:${d.sub}px;line-height:1.3;color:${s.tint};margin-top:32px;padding:0 90px;text-wrap:balance}
.device{width:${d.shot + 2 * d.bezel}px;margin:${d.gap}px auto 0;padding:${d.bezel}px;background:#0b0f14;border-radius:${d.radius + d.bezel}px;box-shadow:0 0 0 4px #33424f,0 0 160px ${s.tint}38}
.device img{display:block;width:100%;border-radius:${d.radius}px}
${s.anchor === 'bottom' ? `.device{position:absolute;bottom:110px;left:50%;transform:translateX(-50%)}
body::after{content:'';position:absolute;left:0;right:0;top:0;height:900px;background:linear-gradient(#04070C 55%,#04070C00)}
h1,p{position:relative;z-index:2}` : ''}
</style><div class=glow></div><div class=grid></div><main><h1>${s.title}</h1><p>${s.sub}</p><div class=device><img src="data:image/jpeg;base64,${img}"></div></main>`;
(async () => {
  const slides = JSON.parse(fs.readFileSync(path.join(here, 'slides.json'))), only = process.argv.slice(2);
  const browser = await chromium.launch();
  for (const [device, list] of Object.entries(slides)) {
    const d = sizes[device], tab = await browser.newPage({ viewport: { width: d.w, height: d.h } });
    fs.mkdirSync(path.join(here, 'final', device), { recursive: true });
    for (const s of list) {
      if (only.length && !only.includes(s.name)) continue;
      const raw = path.join(here, 'raw', device, s.shot + '.jpg');
      if (!fs.existsSync(raw)) { console.log('missing', device, s.shot); continue; }
      const img = fs.readFileSync(raw).toString('base64');
      await tab.setContent(d.plain ? `<style>*{margin:0}img{display:block}</style><img src="data:image/jpeg;base64,${img}">` : page(d, s, img));
      await tab.evaluate(() => Promise.all([document.fonts.ready, ...[...document.images].map(i => i.decode())]));
      await tab.screenshot({ path: path.join(here, 'final', device, s.name + '.png') });
      console.log(device, s.name);
    }
  }
  await browser.close();
})();
