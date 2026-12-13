import assert from 'node:assert/strict';

export async function exerciseIntakes(admin, student, base, save, choose, login) {
  // Create the alternatives through the same restricted administrator endpoint.
  await admin.goto(base + '/Admin/Structure?tab=courses');
  const form = admin.locator('form[action="/Admin/CreateCourse"]');
  const token = await form.locator('[name=__RequestVerificationToken]').inputValue();
  const departmentId = await choose('#cd', 'TSTDEP2');
  for (let i = 1; i <= 6; i++) {
    const response = await admin.request.post(base + '/Admin/CreateCourse', { form: {
      departmentId, code: 'POOL' + i, name: 'Option ' + i, credits: '6', localCredits: '3',
      __RequestVerificationToken: token
    }});
    assert.match(await response.text(), /class="flash ok"/);
  }
  await admin.goto(base + '/Admin/Structure?tab=programs');
  await admin.getByText('CME-BSC', { exact: true }).click();
  await admin.locator('a[href*="/Plans?program="]').click();
  const action = op => admin.locator('button[name=operation][value="' + op + '"]');
  const plans = base + '/Plans';
  for (const year of [2023, 2026]) {
    await admin.fill('#year', String(year));
    await save(action('create'));
    if (year === 2023) {
      await admin.fill('#poolName', 'Design choices');
      await admin.fill('#min', '12');
      await save(action('pool'));
      for (let i = 1; i <= 6; i++) {
        await choose('#course', 'POOL' + i);
        await choose('#pool', 'Design choices');
        await admin.selectOption('#term', '4');
        await save(action('add'));
      }
      await student.goto(plans);
      assert.equal(await student.locator('[name=picks]').count(), 0, 'Draft leaked');
    } else {
      await choose('#course', 'TST301');
      await save(action('add'));
    }
    await save(action('publish'), true);
    assert.equal(await action('publish').count(), 0);
  }
  await student.goto(plans + '?year=2026');
  assert.match(await student.locator('#main h1').innerText(), /2023/);
  assert.doesNotMatch(await student.locator('#main').innerText(), /TST301/);
  const choices = student.locator('input[name=picks]');
  assert.equal(await choices.count(), 6);
  for (const index of [0, 1]) await choices.nth(index).check();
  await student.locator('#preview button').click();
  assert.match(await student.locator('[data-pool].b-ok').innerText(), /12,0 \/ 12,0/);
  const later = await student.context().browser().newPage({ locale: 'en-US' });
  await login(later, 'berk.guler');
  await later.goto(plans);
  assert.match(await later.locator('#main h1').innerText(), /2026/);
  assert.match(await later.locator('#main').innerText(), /TST301/);
  await admin.goto(base + '/Admin/Structure?tab=courses');
  await admin.locator('[data-set-code=POOL1]').click();
  await admin.fill('#ename', 'After publication');
  await admin.fill('#eects', '9');
  await save(admin.locator('#editcourse .btn.primary'));
  await student.reload();
  const original = student.locator('tbody tr').filter({ hasText: 'POOL1' });
  assert.match(await original.innerText(), /Option 1/);
  assert.match(await student.locator('[data-pool].b-ok').innerText(), /12,0 \/ 12,0/);
  console.log('PASS published 2023/2026 intake separation, two of six electives, frozen catalog');
}
