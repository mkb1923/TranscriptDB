import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

export async function exerciseChanges(browser, base, password) {
  const { instructor, recipient, outsider, offering, otherStudent } = JSON.parse(process.env.TDB_AUDIENCE);
  const campus = 'University ' + randomUUID();
  const section = 'Section ' + randomUUID();
  async function login(name, locale = 'en-US') {
    const page = await browser.newPage({ locale });
    await page.goto(base + '/Account/Login');
    await page.fill('#u', name);
    await page.fill('#p', password);
    await page.locator('form:has(#u) button[type=submit]').click();
    await page.locator('form[action="/Account/Logout"]').waitFor({ state: 'attached', timeout: 10000 });
    return page;
  }
  async function deny(page, path) {
    await page.goto(base + path);
    assert.equal(new URL(page.url()).pathname, '/Account/Denied', path);
  }
  async function publish(page, audience, body) {
    await page.goto(base + '/Notifications');
    await page.locator('details:has(#audience) summary').click();
    await page.selectOption('#audience', String(audience));
    await page.fill('#body', body);
    const form = page.locator('form[action="/Notifications/Publish"]');
    const payload = { audience: String(audience), body,
      requestKey: await form.locator('[name=requestKey]').inputValue(),
      __RequestVerificationToken: await form.locator('[name=__RequestVerificationToken]').inputValue() };
    await form.locator('button').click();
    await page.locator('.flash.ok').waitFor({ timeout: 7000 });
    // Replay precisely the same form as a network retry.
    const response = await page.request.post(base + '/Notifications/Publish', { form: payload });
    assert.equal(response.status(), 200);
    assert.match(await response.text(), /class="flash ok"/);
  }
  const admin = await login('admin');
  const teacher = await login(instructor);
  await publish(admin, 0, campus);
  await publish(teacher, offering, section);
  const student = await login(recipient, 'tr-TR');
  const outside = await login(outsider);
  for (const page of [student, outside]) {
    await page.goto(base + '/Notifications');
    assert.equal(await page.locator('li').filter({ hasText: campus }).count(), 1);
    assert.equal(await page.locator('li').filter({ hasText: section }).count(), page === student ? 1 : 0);
    assert.equal(await page.locator('#audience').count(), 0);
  }
  const notice = student.locator('li').filter({ hasText: section });
  assert.match(await notice.innerText(), /Şube duyurusu/);
  const read = notice.locator('form');
  const action = await read.getAttribute('action');
  const token = await read.locator('[name=__RequestVerificationToken]').inputValue();
  const count = async () => Number((await student.locator('a.icon-btn[href="/Notifications"]').getAttribute('aria-label')).match(/\((\d+)\)/)[1]);
  const n = await count();
  await read.locator('button').click();
  await notice.locator('button').waitFor({ state: 'detached' });
  assert.equal(await count(), n - 1);
  await student.request.post(base + action, { form: { __RequestVerificationToken: token } });
  await student.reload();
  assert.equal(await count(), n - 1);
  assert.equal(await outside.locator('li.unread').filter({ hasText: campus }).count(), 1);
  console.log('PASS TR/EN announcement audience, replay and per-account read state');

  await deny(student, '/Registrar/Student/' + otherStudent);
  await deny(student, '/Admin/Security');
  await deny(teacher, '/Admin/Security');
  await deny(admin, '/Instructor');
  await deny(admin, '/Registrar/Graduation');
  await deny(admin, '/Registrar/Student/' + otherStudent);
  async function changeRole(grant) {
    await admin.goto(base + '/Admin/Users?q=' + encodeURIComponent(instructor));
    await admin.locator('[data-set-who="' + instructor + '"]').click();
    await admin.selectOption('#mr', 'Registrar');
    await admin.locator('button[name=grant][value=' + grant + ']').click();
    await admin.locator('.flash.ok').waitFor({ timeout: 7000 });
  }
  await changeRole(true);
  const dual = await login(instructor);
  await dual.goto(base + '/Registrar');
  assert.equal(new URL(dual.url()).pathname, '/Registrar');
  await changeRole(false);
  await dual.goto(base + '/Registrar');
  assert.equal(new URL(dual.url()).pathname, '/Account/Login');
  const remaining = await login(instructor);
  await remaining.goto(base + '/Instructor');
  assert.equal(new URL(remaining.url()).pathname, '/Instructor');
  await deny(remaining, '/Registrar');
  await admin.goto(base + '/Admin/Security?table=User_Roles');
  for (const op of ['INSERT', 'DELETE']) {
    const rows = admin.locator('#audit tbody tr').filter({ hasText: op }).filter({ hasText: 'admin' });
    assert.ok(await rows.count() > 0, 'No attributed ' + op);
  }
  await admin.goto(base + '/Admin/Security?tab=logins');
  assert.ok(await admin.locator('tbody tr').filter({ hasText: instructor }).count() > 0);
  console.log('PASS role revocation, remaining role, academic boundaries and administrative audit');
}
