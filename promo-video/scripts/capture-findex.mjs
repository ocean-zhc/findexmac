import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PROMO_DIR = path.resolve(__dirname, '..');
const LIVE_APP_DIR = path.resolve(PROMO_DIR, '..', 'website', 'public', 'live-app');
const TEX_DIR = path.join(PROMO_DIR, 'public', 'textures', 'live');
const LAYOUT_OUT = path.join(PROMO_DIR, 'src', 'live-layout.json');
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

fs.mkdirSync(TEX_DIR, { recursive: true });

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
  '.json': 'application/json; charset=utf-8',
};

function sanitizeMockJs(code) {
  let out = code;
  out = out.replaceAll(
    'recentSearches:["docker easyconnect","person","nobgm"]',
    'recentSearches:["compute_rrf_score","Q4 architecture","Liquid Glass"]',
  );
  out = out.replaceAll('docker easyconnect', 'compute_rrf_score');
  out = out.replaceAll('nobgm', 'Liquid Glass');
  out = out.replaceAll('"person"', '"Q4 architecture"');
  // Unify benchmark latency & index counts across all surfaces (0.12 ms / 184,210)
  out = out.replaceAll('tookUs:1840', 'tookUs:120');
  out = out.replaceAll('2,348', '184,210');
  out = out.replaceAll('searchable:2348,files:2348', 'searchable:184210,files:184210');
  // Replace long 07SiYuan mock item with clean public showcase item
  const longAsset =
    '/Users/demo/Documents/07SiYuan/data/assets/network-asset-68747470733a2f2f766c6f6f6b2d646f632e70616765732e6465762f7069632f3372642d68616979616e2e706e67236c6f676f23626f72646572-20251016112413-23s0zxw.png';
  const longName =
    'network-asset-68747470733a2f2f766c6f6f6b2d646f632e70616765732e6465762f7069632f3372642d68616979616e2e706e67236c6f676f23626f72646572-20251016112413-23s0zxw.png';
  out = out.replaceAll(longAsset, '/Users/demo/Design/Liquid-Glass-Tokens.fig');
  out = out.replaceAll(longName, 'Liquid-Glass-Tokens.fig');
  out = out.replaceAll('~/Documents/07SiYuan/data/assets', '~/Design');
  return out;
}

function startStaticServer() {
  return new Promise((resolve) => {
    const server = http.createServer((req, res) => {
      const rawUrl = (req.url || '/').split('?')[0];
      if (rawUrl === '/findex-app-icon.png') {
        const iconPath = path.resolve(PROMO_DIR, '..', 'website', 'public', 'findex-app-icon.png');
        if (fs.existsSync(iconPath)) {
          res.writeHead(200, { 'Content-Type': 'image/png' });
          fs.createReadStream(iconPath).pipe(res);
          return;
        }
      }
      const rel = rawUrl.startsWith('/live-app/')
        ? rawUrl.slice('/live-app/'.length)
        : rawUrl.replace(/^\/+/, '');
      const filePath = path.join(LIVE_APP_DIR, rel || 'index.html');
      if (!filePath.startsWith(LIVE_APP_DIR) || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
        res.writeHead(404);
        res.end('Not found');
        return;
      }
      const ext = path.extname(filePath).toLowerCase();
      res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
      if (ext === '.js' && path.basename(filePath).startsWith('index-')) {
        res.end(sanitizeMockJs(fs.readFileSync(filePath, 'utf8')));
      } else {
        fs.createReadStream(filePath).pipe(res);
      }
    });
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({ server, baseUrl: `http://127.0.0.1:${addr.port}` });
    });
  });
}

async function waitStable(page, ms = 650) {
  await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
  await new Promise((r) => setTimeout(r, ms));
}

async function injectSearchQuery(page, query) {
  await page.waitForSelector('[data-search-input]', { timeout: 10000 });
  await page.evaluate((q) => {
    const input = document.querySelector('[data-search-input]');
    if (!input) return;
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value')?.set;
    if (setter) setter.call(input, q);
    else input.value = q;
    input.dispatchEvent(new Event('input', { bubbles: true }));
  }, query);
  await waitStable(page, 900);
}

async function setVisualInputText(page, text, hide = false) {
  await page.evaluate(
    ({ t, h }) => {
      const input = document.querySelector('[data-search-input]');
      if (!input) return;
      if (h) {
        input.style.color = 'transparent';
        input.style.caretColor = 'transparent';
      } else {
        input.style.color = '';
        input.style.caretColor = 'transparent';
        input.value = t;
      }
    },
    { t: text, h: hide },
  );
  await waitStable(page, 180);
}

async function clickSessionRow(page) {
  await page.evaluate(() => {
    const rows = Array.from(document.querySelectorAll('[role="option"], [data-result-row], button, div'));
    const exact = rows.find((el) => el.getAttribute('role') === 'option' && (el.textContent || '').includes('session.rs'));
    if (exact) {
      exact.click();
      return;
    }
    const candidates = Array.from(document.querySelectorAll('li, [class*="row"], [class*="item"], button')).filter((el) => {
      const r = el.getBoundingClientRect();
      return r.width > 200 && r.height >= 40 && r.height <= 140 && (el.textContent || '').includes('session.rs');
    });
    if (candidates.length > 0) candidates[0].click();
  });
  await waitStable(page, 500);
}

async function injectTrafficLights(page) {
  await page.evaluate(() => {
    if (document.getElementById('__capture_lights')) return;
    const bar = document.createElement('div');
    bar.id = '__capture_lights';
    bar.style.cssText = 'position:fixed;top:24px;left:24px;z-index:99999;display:flex;gap:8px;pointer-events:none;';
    for (const c of ['#ff5f57', '#febc2e', '#28c840']) {
      const dot = document.createElement('span');
      dot.style.cssText = `width:12px;height:12px;border-radius:50%;background:${c};box-shadow:inset 0 0 0 0.5px rgba(0,0,0,0.18);display:block;`;
      bar.appendChild(dot);
    }
    document.body.appendChild(bar);
  });
}

async function findResultRowElements(page) {
  return page.evaluate(() => {
    const clean = (s) => (s || '').replace(/\s+/g, ' ').trim();
    const keywords = [
      'Q4-Architecture-Review.pdf',
      'session.rs',
      'Screen Shot Liquid Glass UI.png',
      'demo-keynote-clip.mp4',
      'Liquid-Glass-Tokens.fig',
    ];
    const found = [];
    const usedRects = new Set();
    const allOpts = Array.from(document.querySelectorAll('[role="option"], [data-result-index], [data-result-id]'));
    for (const kw of keywords) {
      let el = allOpts.find((node) => clean(node.textContent).includes(kw));
      if (!el) {
        const candidates = Array.from(document.querySelectorAll('div, button, li, article')).filter((node) => {
          const rect = node.getBoundingClientRect();
          if (rect.width < 260 || rect.width > 1250 || rect.height < 48 || rect.height > 150) return false;
          if (rect.left > 750 || rect.top < 110 || rect.bottom > 1030) return false;
          return clean(node.textContent).includes(kw);
        });
        candidates.sort((a, b) => b.getBoundingClientRect().width * b.getBoundingClientRect().height - a.getBoundingClientRect().width * a.getBoundingClientRect().height);
        el = candidates[0];
      }
      if (!el) continue;
      const r = el.getBoundingClientRect();
      const key = `${Math.round(r.left)}:${Math.round(r.top)}:${Math.round(r.width)}:${Math.round(r.height)}`;
      if (usedRects.has(key)) continue;
      usedRects.add(key);
      el.setAttribute('data-capture-row', String(found.length));
      found.push({
        idx: found.length,
        title: kw,
        x: Math.round(r.left),
        y: Math.round(r.top),
        w: Math.round(r.width),
        h: Math.round(r.height),
      });
    }
    found.sort((a, b) => a.y - b.y);
    return found;
  });
}

async function run() {
  const { server, baseUrl } = await startStaticServer();
  const browser = await puppeteer.launch({
    executablePath: CHROME,
    headless: 'new',
    args: [
      '--no-sandbox',
      '--disable-setuid-sandbox',
      '--disable-dev-shm-usage',
      '--use-gl=angle',
      '--use-angle=metal',
      '--enable-webgl',
      '--enable-unsafe-swiftshader',
      '--hide-scrollbars',
    ],
  });

  try {
    const page = await browser.newPage();
    await page.setViewport({ width: 1920, height: 1080, deviceScaleFactor: 2 });

    // 1. Dark Results Window (coherent query 'compute_rrf' + 0.12 ms)
    await page.goto(`${baseUrl}/live-app/index.html?view=window&lang=zh-Hans&theme=dark&appearance=liquid-glass`, {
      waitUntil: 'networkidle0',
    });
    await waitStable(page, 900);
    await injectTrafficLights(page);
    await injectSearchQuery(page, 'e');
    await clickSessionRow(page);
    await setVisualInputText(page, 'compute_rrf', false);
    const rows = await findResultRowElements(page);

    const layoutInfo = await page.evaluate(() => {
      const input = document.querySelector('[data-search-input]');
      const inputRect = input ? input.getBoundingClientRect() : null;
      const searchBoxEl = input ? input.closest('div[class*="rounded"], form, [data-search-shell]') || input.parentElement : null;
      const sbRect = searchBoxEl ? searchBoxEl.getBoundingClientRect() : inputRect;
      const statusBtn = Array.from(document.querySelectorAll('button')).find((b) =>
        (b.textContent || '').includes('索引状态') || (b.textContent || '').includes('184,210'),
      );
      const statusRect = statusBtn ? statusBtn.getBoundingClientRect() : null;
      const filterBtn = document.querySelector('button[aria-label="搜索选项"], button[aria-label="Search Options"]');
      const filterRect = filterBtn ? filterBtn.getBoundingClientRect() : null;
      const bodyText = document.body.innerText;
      return {
        pageW: 1920,
        pageH: 1080,
        hasDirty07: bodyText.includes('07SiYuan'),
        hasDirtyDocker: bodyText.toLowerCase().includes('docker easyconnect'),
        hasDirtyNobgm: bodyText.toLowerCase().includes('nobgm'),
        searchInput: inputRect
          ? { x: Math.round(inputRect.left), y: Math.round(inputRect.top), w: Math.round(inputRect.width), h: Math.round(inputRect.height) }
          : null,
        searchBox: sbRect
          ? { x: Math.round(sbRect.left), y: Math.round(sbRect.top), w: Math.round(sbRect.width), h: Math.round(sbRect.height) }
          : null,
        statusBtn: statusRect
          ? { x: Math.round(statusRect.left), y: Math.round(statusRect.top), w: Math.round(statusRect.width), h: Math.round(statusRect.height) }
          : null,
        filterBtn: filterRect
          ? { x: Math.round(filterRect.left), y: Math.round(filterRect.top), w: Math.round(filterRect.width), h: Math.round(filterRect.height) }
          : null,
      };
    });

    await page.screenshot({ path: path.join(TEX_DIR, 'findex-results-dark.png'), type: 'png' });
    console.log('Captured findex-results-dark.png');

    // Individual row crops (2x)
    const savedRows = [];
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      const pad = 2;
      const clip = {
        x: Math.max(0, r.x - pad),
        y: Math.max(0, r.y - pad),
        width: Math.min(1920 - Math.max(0, r.x - pad), r.w + pad * 2),
        height: Math.min(1080 - Math.max(0, r.y - pad), r.h + pad * 2),
      };
      const file = `row-${i}.png`;
      await page.screenshot({ path: path.join(TEX_DIR, file), type: 'png', clip });
      savedRows.push({ ...r, file });
    }

    // 4x hero card cutout
    const sessionRow = savedRows.find((r) => r.title.includes('session.rs')) || savedRows[0];
    await page.setViewport({ width: 1920, height: 1080, deviceScaleFactor: 4 });
    await waitStable(page, 400);
    await page.screenshot({
      path: path.join(TEX_DIR, 'card-session-4x.png'),
      type: 'png',
      clip: {
        x: Math.max(0, sessionRow.x - 4),
        y: Math.max(0, sessionRow.y - 4),
        width: Math.min(1920 - Math.max(0, sessionRow.x - 4), sessionRow.w + 8),
        height: Math.min(1080 - Math.max(0, sessionRow.y - 4), sessionRow.h + 8),
      },
    });
    await page.setViewport({ width: 1920, height: 1080, deviceScaleFactor: 2 });
    await waitStable(page, 350);

    // PreviewDetail pane crop
    const previewRect = await page.evaluate(() => {
      const candidates = Array.from(document.querySelectorAll('aside, section, div')).filter((el) => {
        const r = el.getBoundingClientRect();
        const t = el.textContent || '';
        return r.left > 780 && r.width > 360 && r.width < 1100 && r.height > 400 && r.height < 960 && t.includes('compute_rrf_score');
      });
      candidates.sort((a, b) => a.getBoundingClientRect().width * a.getBoundingClientRect().height - b.getBoundingClientRect().width * b.getBoundingClientRect().height);
      const el = candidates[0];
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return { x: Math.round(r.left), y: Math.round(r.top), w: Math.round(r.width), h: Math.round(r.height) };
    });
    if (previewRect) {
      await page.screenshot({
        path: path.join(TEX_DIR, 'card-preview-detail.png'),
        type: 'png',
        clip: { x: previewRect.x, y: previewRect.y, width: previewRect.w, height: previewRect.h },
      });
    }

    // 2. Empty dark backplate with invisible input text (zero opaque patch seam!)
    await setVisualInputText(page, 'compute_rrf', true);
    await page.evaluate(() => {
      document.querySelectorAll('[data-capture-row]').forEach((el) => {
        el.style.visibility = 'hidden';
      });
    });
    await waitStable(page, 220);
    await page.screenshot({ path: path.join(TEX_DIR, 'findex-results-empty-dark.png'), type: 'png' });
    await page.evaluate(() => {
      document.querySelectorAll('[data-capture-row]').forEach((el) => {
        el.style.visibility = '';
      });
    });
    await setVisualInputText(page, 'compute_rrf', false);

    // 3. Full unclipped Filters popover!
    await page.evaluate(() => {
      const btn = document.querySelector('button[aria-label="搜索选项"], button[aria-label="Search Options"]');
      if (btn) btn.click();
    });
    await waitStable(page, 550);
    await page.screenshot({ path: path.join(TEX_DIR, 'findex-filters-dark.png'), type: 'png' });
    const filtersPopoverRect = await page.evaluate(() => {
      const els = Array.from(document.querySelectorAll('[role="dialog"], [role="menu"], div')).filter((el) => {
        const r = el.getBoundingClientRect();
        const t = el.textContent || '';
        const cs = getComputedStyle(el);
        const hasSurface = cs.borderRadius !== '0px' && (cs.boxShadow !== 'none' || cs.backdropFilter !== 'none' || cs.borderWidth !== '0px');
        return (
          hasSurface &&
          r.width >= 320 &&
          r.width <= 760 &&
          r.height >= 260 &&
          r.height <= 900 &&
          t.includes('同时匹配语义') &&
          t.includes('类型')
        );
      });
      els.sort((a, b) => a.getBoundingClientRect().width * a.getBoundingClientRect().height - b.getBoundingClientRect().width * b.getBoundingClientRect().height);
      const el = els[0];
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return {
        x: Math.max(0, Math.round(r.left - 3)),
        y: Math.max(0, Math.round(r.top - 3)),
        w: Math.round(r.width + 6),
        h: Math.round(r.height + 6),
      };
    });
    console.log('Full filtersPopoverRect:', filtersPopoverRect);
    if (filtersPopoverRect) {
      await page.screenshot({
        path: path.join(TEX_DIR, 'popover-filters.png'),
        type: 'png',
        clip: {
          x: filtersPopoverRect.x,
          y: filtersPopoverRect.y,
          width: Math.min(1920 - filtersPopoverRect.x, filtersPopoverRect.w),
          height: Math.min(1080 - filtersPopoverRect.y, filtersPopoverRect.h),
        },
      });
    }
    await page.keyboard.press('Escape');
    await waitStable(page, 300);

    // 4. Index Status popover (dark)
    await page.evaluate(() => {
      const btn = Array.from(document.querySelectorAll('button')).find((b) =>
        (b.textContent || '').includes('索引状态') || (b.textContent || '').includes('184,210'),
      );
      if (btn) btn.click();
    });
    await waitStable(page, 500);
    const indexPopoverRect = await page.evaluate(() => {
      const candidates = Array.from(document.querySelectorAll('[role="dialog"], [role="menu"], div')).filter((el) => {
        const r = el.getBoundingClientRect();
        const t = el.textContent || '';
        const cs = getComputedStyle(el);
        return (
          cs.borderRadius !== '0px' &&
          r.width >= 260 &&
          r.width <= 640 &&
          r.height >= 160 &&
          r.height <= 680 &&
          t.includes('184,210') &&
          t.includes('19,850')
        );
      });
      candidates.sort((a, b) => a.getBoundingClientRect().width * a.getBoundingClientRect().height - b.getBoundingClientRect().width * b.getBoundingClientRect().height);
      const el = candidates[0];
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return {
        x: Math.max(0, Math.round(r.left - 3)),
        y: Math.max(0, Math.round(r.top - 3)),
        w: Math.round(r.width + 6),
        h: Math.round(r.height + 6),
      };
    });
    console.log('Full indexPopoverRect:', indexPopoverRect);
    if (indexPopoverRect) {
      await page.screenshot({
        path: path.join(TEX_DIR, 'popover-index-status.png'),
        type: 'png',
        clip: {
          x: indexPopoverRect.x,
          y: indexPopoverRect.y,
          width: Math.min(1920 - indexPopoverRect.x, indexPopoverRect.w),
          height: Math.min(1080 - indexPopoverRect.y, indexPopoverRect.h),
        },
      });
    }

    // 5. Pixel-identical Light & Dark aligned results
    await page.goto(`${baseUrl}/live-app/index.html?view=window&lang=zh-Hans&theme=light&appearance=liquid-glass`, {
      waitUntil: 'networkidle0',
    });
    await waitStable(page, 900);
    await injectTrafficLights(page);
    await injectSearchQuery(page, 'e');
    await clickSessionRow(page);
    await setVisualInputText(page, 'compute_rrf', false);
    await page.screenshot({ path: path.join(TEX_DIR, 'findex-results-light.png'), type: 'png' });

    await page.goto(`${baseUrl}/live-app/index.html?view=window&lang=zh-Hans&theme=dark&appearance=liquid-glass`, {
      waitUntil: 'networkidle0',
    });
    await waitStable(page, 900);
    await injectTrafficLights(page);
    await injectSearchQuery(page, 'e');
    await clickSessionRow(page);
    await setVisualInputText(page, 'compute_rrf', false);
    await page.screenshot({ path: path.join(TEX_DIR, 'findex-results-dark-aligned.png'), type: 'png' });

    // 6. Tightly cropped Quick Panel (dark) - ZERO ghost transparent border!
    await page.setViewport({ width: 920, height: 700, deviceScaleFactor: 2 });
    await page.goto(`${baseUrl}/live-app/index.html?view=panel&lang=zh-Hans&theme=dark&appearance=liquid-glass`, {
      waitUntil: 'networkidle0',
    });
    await waitStable(page, 900);
    await injectSearchQuery(page, 'e');
    await setVisualInputText(page, 'compute_rrf', false);
    const panelRect = await page.evaluate(() => {
      const inp = document.querySelector('[data-search-input]');
      let cur = inp ? inp.parentElement : null;
      let best = null;
      while (cur && cur !== document.body) {
        const r = cur.getBoundingClientRect();
        const t = cur.textContent || '';
        if (r.width >= 520 && r.width <= 900 && r.height >= 120 && r.height <= 680 && t.includes('session.rs')) {
          best = { x: Math.max(0, Math.floor(r.left)), y: Math.max(0, Math.floor(r.top)), w: Math.ceil(r.width), h: Math.ceil(r.height) };
          const cs = getComputedStyle(cur);
          if (parseFloat(cs.borderTopLeftRadius) >= 12) break;
        }
        cur = cur.parentElement;
      }
      return best;
    });
    console.log('Tight panelRect:', panelRect);
    if (panelRect) {
      await page.screenshot({
        path: path.join(TEX_DIR, 'findex-panel-dark.png'),
        type: 'png',
        omitBackground: true,
        clip: {
          x: panelRect.x,
          y: panelRect.y,
          width: Math.min(920 - panelRect.x, panelRect.w),
          height: Math.min(700 - panelRect.y, panelRect.h),
        },
      });
    } else {
      await page.screenshot({ path: path.join(TEX_DIR, 'findex-panel-dark.png'), type: 'png', omitBackground: true });
    }

    // 7. Tightly cropped Menu Bar Tray (dark)
    await page.setViewport({ width: 420, height: 600, deviceScaleFactor: 2 });
    await page.goto(`${baseUrl}/live-app/index.html?view=tray&lang=zh-Hans&theme=dark&appearance=liquid-glass`, {
      waitUntil: 'networkidle0',
    });
    await waitStable(page, 850);
    const trayRect = await page.evaluate(() => {
      const quitBtn = Array.from(document.querySelectorAll('button, div')).find((el) =>
        (el.textContent || '').trim() === '退出 Findex',
      );
      const topCard = document.querySelector('#root')?.firstElementChild;
      if (!quitBtn || !topCard) return null;
      const qr = quitBtn.getBoundingClientRect();
      const tr = topCard.getBoundingClientRect();
      return {
        x: Math.max(0, Math.floor(tr.left)),
        y: Math.max(0, Math.floor(tr.top)),
        w: Math.ceil(tr.width),
        h: Math.min(600, Math.ceil(qr.bottom - tr.top + 14)),
      };
    });
    console.log('Tight trayRect:', trayRect);
    if (trayRect) {
      await page.screenshot({
        path: path.join(TEX_DIR, 'findex-tray-dark.png'),
        type: 'png',
        clip: {
          x: trayRect.x,
          y: trayRect.y,
          width: Math.min(420 - trayRect.x, trayRect.w),
          height: Math.min(600 - trayRect.y, trayRect.h),
        },
      });
    }

    // 8. Settings View (dark) - taller viewport so bottom field is never half-clipped
    await page.setViewport({ width: 1200, height: 920, deviceScaleFactor: 2 });
    await page.goto(`${baseUrl}/live-app/index.html?view=settings&lang=zh-Hans&theme=dark&appearance=liquid-glass`, {
      waitUntil: 'networkidle0',
    });
    await waitStable(page, 900);
    await injectTrafficLights(page);
    await waitStable(page, 250);
    await page.screenshot({ path: path.join(TEX_DIR, 'findex-settings-dark.png'), type: 'png' });
    console.log('Captured findex-settings-dark.png');

    const sessionIdx = savedRows.findIndex((r) => r.title.includes('session.rs'));
    fs.writeFileSync(
      LAYOUT_OUT,
      JSON.stringify(
        {
          ...layoutInfo,
          rows: savedRows,
          sessionIdx: sessionIdx >= 0 ? sessionIdx : 0,
          previewPane: previewRect,
          filtersPopover: filtersPopoverRect,
          indexStatusPopover: indexPopoverRect,
          panelRect,
          trayRect,
        },
        null,
        2,
      ),
    );
    console.log('Updated live-layout.json');
  } finally {
    await browser.close();
    server.close();
  }
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
