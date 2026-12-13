const puppeteer = require('/tmp/node_modules/puppeteer-core');
(async () => {
  const t = parseFloat(process.argv[2] || '0');
  const out = process.argv[3] || '/tmp/shot.png';
  const b = await puppeteer.launch({
    executablePath: '/usr/bin/google-chrome', headless: 'new',
    args: ['--no-sandbox','--disable-setuid-sandbox','--disable-gpu','--hide-scrollbars','--force-color-profile=srgb','--font-render-hinting=none']
  });
  const p = await b.newPage();
  await p.setViewport({ width: 1600, height: 1000, deviceScaleFactor: 2 });
  await p.goto('file:///workspace/lowkey_keyboard/render/demo.html', { waitUntil: 'load' });
  await p.evaluate(t => window.renderFrame(t), t);
  await new Promise(r => setTimeout(r, 120));
  await p.screenshot({ path: out });
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });
