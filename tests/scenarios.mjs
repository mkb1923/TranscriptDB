// Acceptance scenarios 1.3 (graduation) and 6.4 (official transcript), end to end in the browser.
// Writes to the database: run it only against a disposable university fixture, one scenario per fixture.
//   TDB_SMOKE_URL=http://127.0.0.1:<port> TDB_DEMO_PASSWORD=<fixture password> TDB_SCENARIO=1.3|6.4 TDB_EVIDENCE=<dir> node tests/scenarios.mjs
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { chromium } from 'playwright-core';

const base = process.env.TDB_SMOKE_URL;
const password = process.env.TDB_DEMO_PASSWORD;
const scenario = process.env.TDB_SCENARIO;
const evidence = process.env.TDB_EVIDENCE;
assert.match(base ?? '', /^http:\/\/127\.0\.0\.1:\d+$/);
assert.ok(password, 'Missing disposable fixture password');
assert.ok(['1.3','6.4'].includes(scenario), 'TDB_SCENARIO must be 1.3 or 6.4');
assert.ok(evidence, 'Missing TDB_EVIDENCE directory');
delete process.env.TDB_DEMO_PASSWORD;

const browser = await chromium.launch({ channel: process.env.TDB_BROWSER || 'msedge', headless: true });
const pages = [];
const log = msg => console.log('PASS ' + scenario + ' ' + msg);
async function login(name, locale = 'en-US') {
  const page = await browser.newPage({ baseURL: base, locale });
  pages.push(page);
  await page.goto('/Account/Login');
  await page.fill('#u', name);
  await page.fill('#p', password);
  await page.locator('form:has(#u) button[type=submit]').click();
  await page.locator('form[action="/Account/Logout"]').waitFor({ state: 'attached' });
  return page;
}
async function submit(page, button) {
  await Promise.all([page.waitForNavigation(), button.click()]);
  assert.equal(await page.locator('.flash.ok').count(), 1, (await page.locator('.flash').allTextContents()).join(' '));
}
async function pdf(page, url, file) {
  const res = await page.request.get(url, { maxRedirects: 0 });
  assert.equal(res.status(), 200, url);
  const body = await res.body();
  assert.equal(body.subarray(0, 5).toString(), '%PDF-');
  assert.match(body.subarray(-1024).toString('latin1'), /%%EOF/);
  if (file) writeFileSync(join(evidence, file), body);
  return body;
}
async function denied(page, url) {
  const res = await page.request.get(url, { maxRedirects: 0 });
  assert.equal(res.status(), 302, url);
  assert.match(res.headers().location ?? '', /\/Account\/(Denied|Login)/);
}
const kpi = async page => {
  await page.goto('/Registrar');
  const card = page.locator('a.card.kpi[href*="Graduation"] .value');
  return Number((await card.innerText()).trim());
};
const graduateForm = page => page.locator('form:has(button[value="graduate"])').filter({ hasText: 'NV100002' });

try {
  const reg = await login('registrar');
  const candidate = await login('nova.2');
  const other = await login('nova.1');
  if (scenario === '1.3') {
    const before = await kpi(reg);
    await reg.goto('/Portal?tab=registry');
    const form = graduateForm(reg);
    assert.equal(await form.count(), 1, 'NV100002 is not a graduation candidate');
    assert.match(await form.locator('a').innerText(), /4(?:[.,]0+)?\s*·\s*240(?:[.,]0+)?\s*(AKTS|ECTS)/);
    const listBefore = await reg.locator('form:has(button[value="graduate"])').count();
    await form.locator('select[name=term]').selectOption({ label: '2025-2026 Spring' });
    await form.locator('[name=reason]').fill('Scenario 1.3: graduation requirements reviewed');
    await form.locator('button[value=graduate]').click();
    await submit(reg, reg.locator('#confirm-ok'));
    assert.equal(await graduateForm(reg).count(), 0);
    assert.equal(await reg.locator('form:has(button[value="graduate"])').count(), listBefore - 1);
    const after = await kpi(reg);
    assert.equal(after, before - 1, `candidate counter ${before} -> ${after}`);
    log(`registrar graduated NV100002; candidate list ${listBefore} -> ${listBefore - 1}, counter ${before} -> ${after}`);
    await candidate.goto('/Portal?tab=record');
    assert.match(await candidate.locator('.obs').innerText(), /Graduated/);
    await pdf(candidate, '/Portal/Download?kind=record', '1.3-transcript-after-graduation.pdf');
    log('student status Graduated and own transcript PDF still available');
    await candidate.goto('/Portal?tab=documents');
    assert.equal(await candidate.locator('a[href*="kind=certificate"]').count(), 0);
    await denied(candidate, '/Portal/Download?kind=certificate');
    log('active student certificate no longer offered or downloadable');
  } else {
    await candidate.goto('/Portal?tab=documents');
    const request = candidate.locator('form:has(button[value=request])');
    await request.locator('[name=reason]').fill('Scenario 6.4 application');
    await submit(candidate, request.locator('button[value=request]'));
    await reg.goto('/Portal?tab=documents');
    const ticket = page => page.locator('div.toolbar:has(> b)').filter({ hasText: 'NV100002 · Scenario 6.4 application' });
    await submit(reg, ticket(reg).locator('button[value=document]'));
    await candidate.goto('/Portal?tab=documents');
    const url = await ticket(candidate).locator('a[href*="kind=official"]').getAttribute('href');
    writeFileSync(join(evidence, '6.4-url.txt'), url);
    await pdf(candidate, url, '6.4-official-owner.pdf');
    await pdf(reg, url, '6.4-official-registrar.pdf');
    log('nova.2 requested, registrar issued; owner and registrar downloaded a valid PDF');
    await denied(other, url);
    log('nova.1 is denied the other student\'s official transcript');
    await pdf(candidate, '/Portal/Download?kind=record', '6.4-live-record-before.pdf');
    // A later academic change: nova.2 selects a Fall 2026 course and the advisor approves it.
    await candidate.goto('/Portal?tab=basket');
    await submit(candidate, candidate.locator('.obs-row').filter({ hasText: 'N1105 / A' }).locator('button[value=add]'));
    await submit(candidate, candidate.locator('button[value=submit]'));
    const mentor = await login('mentor.1');
    await mentor.goto('/Portal');
    const link = await mentor.locator('#members a').filter({ hasText: 'NV100002' }).getAttribute('href');
    await mentor.goto(link);
    await submit(mentor, mentor.locator('button[value=approve]'));
    await candidate.goto('/Portal?tab=progress');
    assert.ok((await candidate.locator('.obs').innerText()).includes('N1105'), 'approved course missing from the live record');
    await pdf(candidate, url, '6.4-official-after-change.pdf');
    await pdf(candidate, '/Portal/Download?kind=record', '6.4-live-record-after.pdf');
    log('after a later approved enrollment (N1105) the issued transcript downloads again for comparison');
  }
} finally {
  await Promise.all(pages.map(page => page.close()));
  await browser.close();
}
