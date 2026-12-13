import assert from 'node:assert/strict';

async function visit(page, path, expected = '/Portal') {
  const response = await page.goto(path);
  assert.equal(new URL(page.url()).pathname, expected, path);
  assert.ok(response.ok(), path);
}
const deny = (page, path) => visit(page, path, '/Account/Denied');
const graduateForm = page => page.locator('form:has(button[value="graduate"])').filter({hasText:'NV100002'});

// The regular demo check only navigates and reads. It never submits an academic change.
export async function checkStaff(session) {
  const reg = await session('registrar');
  const admin = await session('admin');
  await visit(reg, '/Portal');
  const row = id => reg.locator('#members tr').filter({hasText:id});
  assert.match(await row('NV100001').innerText(), /Mezun|Graduated/);
  const alreadyGraduated = /Mezun|Graduated/.test(await row('NV100002').innerText());
  const registry = await row('NV100012').locator('a').getAttribute('href');
  await visit(reg, registry);
  for (const op of ['advisor','status','admit'])
    assert.equal(await reg.locator('button[value="'+op+'"]').count(),1,op);
  assert.equal(await graduateForm(reg).count(),alreadyGraduated ? 0 : 1);
  if (!alreadyGraduated)
    assert.match(await graduateForm(reg).locator('a').innerText(), /4(?:[.,]0+)?\s*·\s*240(?:[.,]0+)?\s*(AKTS|ECTS)/);
  const target = alreadyGraduated ? null : await graduateForm(reg).getAttribute('id');
  await visit(reg,'/Registrar','/Registrar');
  const total = Number(await reg.locator('a[href="/Registrar/Graduation"] .value').innerText());
  await visit(reg,'/Registrar/Graduation','/Registrar/Graduation');
  assert.equal(await reg.locator('#grad .badge.b-ok').count(),total,'Graduation dashboard total');
  const candidate = reg.locator('#grad tr').filter({hasText:'NV100002'});
  assert.equal(await candidate.count(),alreadyGraduated ? 0 : 1);
  if (!alreadyGraduated) {
    assert.match(await candidate.innerText(),/240\s*\/\s*240/);
    assert.equal(await candidate.locator('form').count(),0);
    assert.ok(target && /^candidate-\d+$/.test(target));
    await candidate.locator('a[href$="#'+target+'"]').click();
    await reg.locator('#'+target).waitFor({state:'visible'});
    assert.match(await reg.locator('#'+target).innerText(),/NV100002/);
  }
  await visit(reg,'/Registrar/Students?q=NV100002','/Registrar/Students');
  const listed = reg.locator('table tr').filter({hasText:'NV100002'});
  if (!alreadyGraduated) assert.match(await listed.innerText(),/240\s+4([,.]0+)?\s/);
  console.log('PASS Registrar mixed graduation totals, student list and candidate link');
  await visit(reg, '/Portal?tab=documents');
  assert.ok(await reg.locator('.obs .card').count() > 0);
  assert.equal(await reg.locator('button[value="request"]').count(),0);
  await deny(reg,'/Admin/Security');
  await visit(admin,'/Portal?tab=calendar');
  for (const op of ['room','calendar','limits'])
    assert.equal(await admin.locator('button[value="'+op+'"]').count(),1,op);
  await deny(admin,registry);
  await deny(admin,'/Registrar/Graduation');
  console.log('PASS Registrar records, graduation status, document queue, Admin settings and cross-role denials');
}

// Mutating actions are reserved for the restored, disposable university copy in Prova.cmd.
export async function exerciseStaff(browser, base, password) {
  assert.equal(process.env.TDB_STAGE, 'university');
  assert.match(base, /^http:\/\/127\.0\.0\.1:\d+$/);
  assert.match(process.env.ConnectionStrings__TranscriptDb ?? '', /Initial Catalog=TranscriptDB_Test_[0-9a-f]{32}(;|$)/i);
  const pages = [];
  async function login(name) {
    const page = await browser.newPage({baseURL:base, locale:'en-US'});
    pages.push(page);
    await page.goto('/Account/Login');
    await page.fill('#u',name);
    await page.fill('#p',password);
    await page.locator('form:has(#u) button[type=submit]').click();
    await page.locator('form[action="/Account/Logout"]').waitFor({state:'attached'});
    return page;
  }
  async function submit(page, button) {
    await Promise.all([page.waitForNavigation(),button.click()]);
    assert.equal(await page.locator('.flash.ok').count(),1,(await page.locator('.flash').allTextContents()).join(' '));
  }
  try {
    const reg = await login('registrar');
    const candidate = await login('nova.2');
    const graduate = await login('nova.1');
    await visit(reg,'/Portal?tab=registry');
    const form = graduateForm(reg);
    await form.locator('select[name=term]').selectOption({label:'2025-2026 Spring'});
    await form.locator('[name=reason]').fill('Graduation evidence reviewed');
    await form.locator('button[value=graduate]').click();
    await submit(reg,reg.locator('#confirm-ok'));
    assert.equal(await graduateForm(reg).count(),0);
    await visit(candidate,'/Portal?tab=record');
    assert.match(await candidate.locator('.obs').innerText(),/Graduated/);
    await visit(candidate,'/Portal?tab=documents');
    assert.equal(await candidate.locator('a[href*="kind=certificate"]').count(),0);
    const request = candidate.locator('form:has(button[value=request])');
    await request.locator('[name=reason]').fill('Graduate application');
    await submit(candidate,request.locator('button[value=request]'));
    await visit(reg,'/Portal?tab=documents');
    const ticket = page => page.locator('div.toolbar:has(> b)').filter({hasText:'NV100002 · Graduate application'});
    await submit(reg,ticket(reg).locator('button[value=document]'));
    await visit(candidate,'/Portal?tab=documents');
    const url = await ticket(candidate).locator('a[href*="kind=official"]').getAttribute('href');
    for(const page of [candidate,reg]){
      const pdf = await page.request.get(url,{maxRedirects:0});
      assert.equal(pdf.status(),200);
      assert.equal((await pdf.body()).subarray(0,5).toString(),'%PDF-');
    }
    await deny(graduate,url);
    console.log('PASS Registrar graduation, certificate removal, official transcript issuance, PDF access and unrelated graduate denial');
  } finally {
    await Promise.all(pages.map(page => page.close()));
  }
}
