import assert from 'node:assert/strict';
import { exerciseIntakes } from './intake.mjs';

// Runs only after the history comparison, on the disposable upgraded copy.
export async function exerciseCatalog(browser, base, password) {
  const admin = await browser.newPage({ locale: 'en-US' });
  const student = await browser.newPage({ locale: 'tr-TR' });
  async function login(page, name) {
    await page.goto(base + '/Account/Login');
    await page.fill('#u', name);
    await page.fill('#p', password);
    await page.locator('form:has(#u) button[type=submit]').click();
    await page.locator('form[action="/Account/Logout"]').waitFor({ state: 'attached' });
  }
  async function save(button, confirm = false) {
    if (confirm) {
      await button.click();
      button = admin.locator('#confirm-ok');
    }
    await Promise.all([admin.waitForNavigation(), button.click()]);
    const flash = admin.locator('.flash').first();
    assert.ok(await admin.locator('.flash.ok').count(), await flash.count() ? await flash.innerText() : admin.url());
  }
  async function choose(selector, code) {
    const option = admin.locator(selector + ' option').filter({ hasText: code });
    assert.equal(await option.count(), 1, 'Expected a unique option for ' + code);
    const id = await option.getAttribute('value');
    await admin.selectOption(selector, id);
    return id;
  }
  const structure = base + '/Admin/Structure';
  await login(admin, 'admin');
  await login(student, 'ayse.yildiz');
  await student.goto(structure);
  assert.equal(new URL(student.url()).pathname, '/Account/Denied');
  await admin.goto(structure);
  await admin.fill('#fc', 'TSTFAC');
  await admin.fill('#fnm', 'Test Faculty');
  await save(admin.locator('form[action="/Admin/CreateFaculty"] button'));
  const token = await admin.locator('form[action="/Admin/CreateDepartment"] input[name="__RequestVerificationToken"]').inputValue();
  const missing = await admin.request.post(base + '/Admin/CreateDepartment', {
    form: { code: 'TSTNONE', name: 'No faculty', __RequestVerificationToken: token }
  });
  assert.match(await missing.text(), /class="flash err"/);
  for (const code of ['TSTDEP1', 'TSTDEP2']) {
    await admin.fill('#dc', code);
    await admin.fill('#dn', 'Department ' + code);
    await choose('#df', 'TSTFAC');
    await save(admin.locator('form[action="/Admin/CreateDepartment"] button'));
    assert.equal(await admin.locator('tr').filter({ hasText: code }).count(), 1);
  }
  const programs = [];
  for (const code of ['TSTPRG1', 'TSTPRG2']) {
    await admin.goto(structure + '?tab=programs');
    await admin.fill('#pc', code);
    await admin.fill('#pn', 'Program ' + code);
    await choose('#pd', 'TSTDEP1');
    await save(admin.locator('form[action="/Admin/CreateProgram"] button'));
    await admin.goto(structure + '?tab=programs');
    const row = admin.locator('tr').filter({ hasText: code });
    assert.match(await row.innerText(), /TSTDEP1/);
    programs.push(await row.locator('a').getAttribute('href'));
  }
  await admin.goto(structure + '?tab=courses');
  await admin.fill('#cc', 'TST301');
  await admin.fill('#cn', 'Shared course');
  await choose('#cd', 'TSTDEP2');
  await admin.fill('#clc', '3');
  await admin.fill('#ccr', '6');
  await save(admin.locator('form[action="/Admin/CreateCourse"] button'));
  const course = admin.locator('#courses tr').filter({ hasText: 'TST301' });
  const id = await course.locator('[data-open-dialog="editcourse"]').getAttribute('data-set-id');
  for (const link of programs) {
    await admin.goto(base + link);
    assert.equal(await choose('#c', 'TST301'), id);
    await save(admin.locator('form[action*="SetProgramCourse"] button'));
    assert.equal(await admin.locator('.pc[title="Shared course"]').count(), 1);
  }
  console.log('PASS required faculty, departments and single cross-program course');
  async function offer(section, local, ects) {
    await admin.goto(base + '/Admin/Offerings');
    await admin.click('[data-open-dialog="newoff"]');
    assert.equal(await choose('#oc', 'TST301'), id);
    await admin.fill('#os', section);
    await save(admin.locator('#newoff .btn.primary'));
    const row = admin.locator('#offs tbody tr').filter({ hasText: 'TST301 ' + section });
    assert.equal(await row.locator('.credit-pair').innerText(), 'Local credits ' + local + '.0 · ECTS ' + ects + '.0');
    return row;
  }
  const old = await offer('A', 3, 6);
  await old.locator('[data-open-dialog="inst"]').click();
  await save(admin.locator('#inst .btn.primary'));
  await old.locator('select[name=status]').selectOption('Open');
  await save(old.locator('form[action="/Admin/OfferingStatus"] button'), true);
  await admin.goto(structure + '?tab=courses');
  await course.locator('[data-open-dialog="editcourse"]').click();
  assert.equal(Number(await admin.inputValue('#elocal')), 3);
  await admin.fill('#ename', 'Updated shared course');
  await admin.fill('#elocal', '4');
  await admin.fill('#eects', '7');
  await save(admin.locator('#editcourse .btn.primary'));
  for (const link of programs) {
    await admin.goto(base + link);
    assert.equal(await admin.locator('.pc[title="Updated shared course"]').count(), 1);
  }
  await offer('B', 4, 7);
  assert.equal(await old.locator('.credit-pair').innerText(), 'Local credits 3.0 · ECTS 6.0');
  await student.goto(base + '/Student/Registration');
  const visible = student.locator('#catalog tr').filter({ hasText: 'TST301' });
  assert.equal(await visible.locator('.local').innerText(), '3,0');
  assert.equal(await visible.locator('.ects').innerText(), '6,0');
  console.log('PASS shared edit, frozen section credits and Turkish student catalog');
  await exerciseIntakes(admin, student, base, save, choose, login);
}
