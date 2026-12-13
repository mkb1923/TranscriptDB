import assert from 'node:assert/strict';

// Read-only checks for the original fictional university demo. No academic writes.
export async function checkStudent(session) {
  async function open(n, tab) {
    const page = await session('nova.' + n);
    const response = await page.goto('/Portal?tab=' + tab);
    assert.equal(response.status(), 200);
    assert.match(await page.locator('.obs .head .sub').innerText(), new RegExp('NV' + (100000 + n)));
    assert.equal(await page.locator('.obs nav a[href*="tab=registry"], .obs nav a[href*="tab=scores"]').count(), 0);
    return page;
  }
  async function denied(page, url) {
    const response = await page.request.get(url, { maxRedirects: 0 });
    assert.equal(response.status(), 302);
    assert.equal(new URL(response.headers().location, page.url()).pathname, '/Account/Denied');
  }
  const active = await open(13, 'overview');
  assert.match(await active.locator('.obs').innerText(), /Atlas 1\b/);
  for (const kind of ['record', 'schedule', 'exams', 'certificate']) {
    const pdf = await active.request.get('/Portal/Download?kind=' + kind);
    assert.equal(pdf.status(), 200);
    assert.equal((await pdf.body()).subarray(0, 5).toString(), '%PDF-');
  }
  console.log('PASS nova.13 advisor and four PDF downloads');

  const graduate = await open(1, 'record');
  assert.match(await graduate.locator('.obs h2').first().innerText(), /Mezun|Graduated/);
  await denied(graduate, '/Portal/Download?kind=certificate');
  const link = await graduate.locator('.obs nav a[href*="tab=record"]').getAttribute('href');
  const mid = new URL(link, graduate.url()).searchParams.get('mid');
  assert.match(mid, /^[1-9]\d*$/);
  await denied(active, '/Portal?tab=record&mid=' + mid);
  await denied(active, '/Portal/Download?kind=record&mid=' + mid);
  console.log('PASS graduate certificate restriction and student record isolation');

  const candidate = await open(2, 'record');
  assert.match(await candidate.locator('.obs').innerText(), /Aday|Candidate/);
  assert.deepEqual((await candidate.locator('.obs-stats .value').allInnerTexts()).slice(0, 2), ['4', '240 / 240']);
  const risk = await open(9, 'progress');
  assert.match(await risk.locator('.obs').innerText(), /\bDZ\b/);
  const unassigned = await open(12, 'overview');
  assert.match(await unassigned.locator('.obs').innerText(), /Atanmadı|Unassigned/);
  console.log('PASS nova.2 candidate, nova.9 attendance and nova.12 unassigned advisor');
}
