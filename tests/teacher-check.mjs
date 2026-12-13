import assert from 'node:assert/strict';

// Read-only checks against the seeded Fall 2026 university. Never submit grade or attendance forms.
export async function checkTeacher(session) {
  const teacher = await session('mentor.1');
  const other = await session('mentor.2');
  async function open(page, path) {
    assert.equal((await page.goto(path)).status(), 200);
    assert.equal(await page.locator('.obs').count(), 1, path);
  }
  const link = (page, table, text) => page.locator('#' + table + ' a').filter({hasText: text}).getAttribute('href');
  await open(teacher, '/Portal');
  await open(other, '/Portal');
  const advisee = await link(teacher, 'members', 'NV100013');
  const absenceCase = await link(teacher, 'members', 'NV100009');
  const section = await link(teacher, 'sections', 'N1101 / A');
  assert.doesNotMatch(await teacher.locator('#members').innerText(), /NV100012|NV100014/);
  assert.match(await other.locator('#members').innerText(), /NV100014/);
  assert.doesNotMatch(await other.locator('#members').innerText(), /NV100013/);
  assert.match(await other.locator('#sections').innerText(), /N1102 \/ A/);
  await open(teacher, advisee);
  assert.match(await teacher.locator('.obs').innerText(), /NV100013/);
  await open(teacher, absenceCase);
  await open(teacher, await teacher.locator('.obs a[href*="tab=progress"]').getAttribute('href'));
  const summary = teacher.locator('.obs tr').filter({hasText:'DZ'}).filter({hasText:'Teori'});
  assert.deepEqual((await summary.locator('td').allInnerTexts()).slice(2), ['240','480','480','0','240','0','70','DZ']);
  for (const path of [advisee, section]) {
    await other.goto(path);
    assert.equal(new URL(other.url()).pathname, '/Account/Denied', path);
  }
  console.log('PASS advisor and instructor scope including denied cross-access');
  await open(teacher, section);
  assert.match(await teacher.locator('.obs').innerText(), /Design Studio 1/);
  const scores = await teacher.locator('a[href*="tab=scores"]').getAttribute('href');
  const attendance = await teacher.locator('a[href*="tab=attendance"]').getAttribute('href');
  await open(teacher, scores);
  const roster = await teacher.locator('.obs table tbody').allInnerTexts();
  assert.ok(roster.some(t => [5,8,9,10,11].every(i => t.includes('NV' + (100000+i)))), 'N1101/A gradebook');
  await open(teacher, attendance);
  const meetings = await teacher.locator('.obs a[href*="session="]').evaluateAll(links => links.map(a => a.href));
  assert.ok(meetings.length >= 4, 'Missing N1101/A meetings');
  for (const [i, url] of meetings.slice(-4).reverse().entries()) {
    await open(teacher, url);
    const mark = number => teacher.locator('label.field').filter({hasText:number}).locator('select').inputValue();
    assert.equal(await mark('NV100008'), 'Present');
    assert.equal(await mark('NV100009'), i%2 ? 'Absent' : 'Present');
  }
  console.log('PASS N1101/A gradebook and four attendance records for nova.8 and nova.9');
}
