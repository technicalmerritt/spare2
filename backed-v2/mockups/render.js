// Renders mockups/index.html to panel-1.png ... panel-12.png (needs Playwright and Chromium).
const { chromium } = require('playwright');
const path = require('path');
(async () => {
  const b = await chromium.launch();
  const p = await b.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });
  await p.goto('file://' + path.join(__dirname, 'index.html'));
  for (let i = 1; i <= 12; i++) {
    await p.locator('#s' + i).screenshot({ path: path.join(__dirname, `panel-${i}.png`) });
  }
  await b.close();
  console.log('done');
})().catch(e => { console.error(e); process.exit(1); });
