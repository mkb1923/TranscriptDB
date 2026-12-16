// Only the disposable demo instance started by role-smoke.ps1 is a valid target.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { chromium } from 'playwright-core';
import { exerciseChanges } from './access-notices.mjs';
import { exercisePortal } from './portal.mjs';
import { exerciseDecisions } from './decisions.mjs';
import { exerciseQuota } from './quota.mjs';
import { exerciseCatalog } from './catalog.mjs';

const base = process.env.TDB_SMOKE_URL;
const password = process.env.TDB_DEMO_PASSWORD;
assert.match(base ?? '', /^http:\/\/127\.0\.0\.1:\d+$/);
assert.ok(password, 'Missing disposable fixture password');
delete process.env.TDB_DEMO_PASSWORD;

const roles = [
  ['ayse.yildiz', 'Student'],
  ['akara', 'Instructor'],
  ['registrar', 'Registrar'],
  ['admin', 'Admin'],
];
const browser = await chromium.launch({ channel: process.env.TDB_BROWSER || 'msedge', headless: true });
try {
  for (const [user, route] of roles) {
    const page = await browser.newPage({ locale: 'en-US' });
    try {
      await page.goto(base + '/Account/Login');
      await page.locator('#u').fill(user);
      await page.locator('#p').fill(password);
      await page.locator('form:has(#u) button[type="submit"]').click();
      await page.waitForURL(url => url.origin === base && url.pathname === '/' + route, { timeout: 15000 });
      for (let attempt = 0; attempt < 2; attempt++) {
        if (attempt) assert.equal((await page.reload()).status(), 200);
        assert.equal(new URL(page.url()).pathname, '/' + route);
        await page.locator('form[action="/Account/Logout"]').waitFor({ state: 'attached' });
        assert.ok((await page.locator('#main').innerText()).trim().length > 0);
        assert.ok((await page.locator('body').textContent()).includes(user));
      }
      console.log('PASS ' + route + ' login and dashboard reload');
      if (route === 'Student' && process.env.TDB_EVIDENCE) {
        const stage = process.env.TDB_STAGE;
        assert.equal((await page.goto(base + '/Student/Transcript')).status(), 200);
        const grades = page.locator('#main table tbody tr:has(.grade)');
        assert.ok(await grades.count() > 0, 'No historical grades to compare');
        const rows = await page.locator('#main table tbody tr').allTextContents();
        const digest = createHash('sha256').update(JSON.stringify(rows)).digest('hex');
        const path = join(process.env.TDB_EVIDENCE, 'transcript-before.sha256');
        if (stage === 'before') writeFileSync(path, digest, { flag: 'wx' });
        else assert.equal(digest, readFileSync(path, 'utf8'), 'Transcript changed');
        console.log('PASS ' + stage + ' transcript (' + rows.length + ' rows)');
      }
    } finally { await page.close(); }
  }
  if (process.env.TDB_STAGE === 'upgraded') await exerciseChanges(browser, base, password);
  if (process.env.TDB_STAGE === 'university') {
    await exercisePortal(browser, base, password);
    await exerciseDecisions(browser, base, password);
    await exerciseQuota(browser, base, password);
    if (process.env.TDB_TEST_AWARD === '1') {
      const {exerciseStaff} = await import('./staff-check.mjs');
      await exerciseStaff(browser, base, password);
    }
  }
  if (process.env.TDB_STAGE === 'catalog') await exerciseCatalog(browser, base, password);
} finally { await browser.close(); }
