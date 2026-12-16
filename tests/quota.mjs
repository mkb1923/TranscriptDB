// OBS v3 quota demo in the browser (disposable university fixture after demo/University_Quota.sql):
// N1103/B available (8 left), N1104/B full (0 left), N1105/B last seat (1 left).
import assert from 'node:assert/strict';
export async function exerciseQuota(browser,base,password) {
  async function login(user,locale) {
    const page=await browser.newPage({locale,viewport:{width:1280,height:900}});
    await page.goto(base+'/Account/Login');
    await page.fill('#u',user); await page.fill('#p',password);
    await page.locator('form:has(#u) button[type=submit]').click();
    await page.locator('form[action="/Account/Logout"]').waitFor({state:'attached'});
    return page;
  }
  const row=(page,code)=>page.locator('.obs-row').filter({hasText:code});
  const open=async page=>{await page.goto(base+'/Portal?tab=basket');};
  const act=async(page,button,ok=true)=>{
    await Promise.all([page.waitForNavigation(),button.click()]);
    const flash=await page.locator('.flash').allTextContents().then(x=>x.join(' '));
    assert.equal(await page.locator(ok?'.flash.ok':'.flash.err').count(),1,flash);
    return flash;
  };
  // Turkish student: three states.
  const tr=await login('nova.14','tr-TR'); await open(tr);
  assert.equal(await row(tr,'N1103 / B').locator('button[value=add]').count(),1);
  assert.equal(await row(tr,'N1103 / B').locator('.quota-full').count(),0);
  assert.match(await row(tr,'N1103 / B').innerText(),/Kontenjan 8\b/);
  assert.equal(await row(tr,'N1105 / B').locator('button[value=add]').count(),1);
  assert.match(await row(tr,'N1105 / B').innerText(),/Kontenjan 1\b/);
  const fullTr=row(tr,'N1104 / B');
  assert.equal(await fullTr.count(),1,'full section must stay visible');
  assert.equal(await fullTr.locator('button[value=add]').count(),0);
  assert.equal(await fullTr.locator('button[disabled]').count(),1);
  assert.match(await fullTr.locator('.quota-full').innerText(),/Kontenjan dolu: bu şube şu anda seçilemez\./);
  assert.match(await fullTr.innerText(),/Kontenjan 0 · dolu/);
  // English student sees the English message.
  const en=await login('nova.15','en-US'); await open(en);
  assert.match(await row(en,'N1104 / B').locator('.quota-full').innerText(),/Section is full: it cannot be selected right now\./);
  // Available course is selectable; the last seat can be taken by the first student.
  await act(tr,row(tr,'N1103 / B').locator('button[value=add]'));
  await act(tr,row(tr,'N1105 / B').locator('button[value=add]'));
  await act(tr,tr.locator('button[value=submit]'));
  assert.match(await tr.locator('.obs').innerText(),/Bekliyor/);
  // Last seat is gone for the next student: now shown full and not selectable.
  await open(en);
  assert.equal(await row(en,'N1105 / B').locator('.quota-full').count(),1);
  assert.equal(await row(en,'N1105 / B').locator('button[value=add]').count(),0);
  assert.match(await row(en,'N1105 / B').innerText(),/Seats 0 · full/);
  // Bypass the interface: a student forces an add and a submit for the full section.
  const by=await login('nova.16','en-US'); await open(by);
  await act(by,row(by,'N1103 / B').locator('button[value=add]'));
  await open(by);
  const before=await row(by,'N1103 / B').innerText();
  const fullId=await row(by,'N1104 / B').locator('button[disabled]').getAttribute('data-section');
  assert.ok(fullId,'full section id');
  await by.evaluate(id=>{const f=document.querySelector('.obs-row form [name=section]').form; f.querySelector('[name=section]').value=id; f.querySelector('[value=add]').click();},fullId);
  await by.waitForLoadState('load'); await open(by);
  await act(by,by.locator('button[value=submit]'),false);
  const flash=await by.locator('.flash.err').innerText();
  assert.ok(flash.trim().length>0);
  await open(by);
  assert.match(await by.locator('.obs').innerText(),/Draft/);
  assert.equal(await by.locator('button[value=submit]').count()>0,true,'request stays editable');
  assert.equal(await row(by,'N1103 / B').innerText(),before,'failed submit must not reserve the available course');
  for (const p of [tr,en,by]) await p.close();
  console.log('PASS quota demo: available 8, full 0 visible but not selectable TR/EN, last seat taken then full, bypassed add refused at submit with no partial reservation');
}
