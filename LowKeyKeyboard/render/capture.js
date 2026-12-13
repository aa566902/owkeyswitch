const puppeteer = require('/tmp/node_modules/puppeteer-core');
const fs = require('fs');
const path = require('path');

(async () => {
  const FPS = parseInt(process.argv[2] || '30');
  const DUR = parseFloat(process.argv[3] || '14');
  const outdir = process.argv[4] || '/tmp/lkframes';
  fs.rmSync(outdir, { recursive: true, force: true });
  fs.mkdirSync(outdir, { recursive: true });

  const total = Math.round(FPS * DUR);
  const browser = await puppeteer.launch({
    executablePath: '/usr/bin/google-chrome', headless: 'new',
    args: ['--no-sandbox','--disable-setuid-sandbox','--disable-gpu','--hide-scrollbars','--force-color-profile=srgb','--font-render-hinting=none']
  });
  const page = await browser.newPage();
  await page.setViewport({ width: 1600, height: 1000, deviceScaleFactor: 1 });
  await page.goto('file:///workspace/lowkey_keyboard/render/demo.html', { waitUntil: 'load' });

  for (let i = 0; i < total; i++) {
    await page.evaluate(t => window.renderFrame(t), i / FPS);
    await page.screenshot({ path: path.join(outdir, `f${String(i).padStart(5, '0')}.png`) });
    if (i % 60 === 0) console.log('frame', i, '/', total);
  }
  await browser.close();
  console.log('DONE', total);
})().catch(e => { console.error(e); process.exit(1); });
