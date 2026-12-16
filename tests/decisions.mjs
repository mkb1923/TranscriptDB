// OBS v3 regression in the browser: course selection wording and advisor Return / Reject.
// Runs on the disposable university fixture only (TDB_STAGE=university). Uses nova.11 / mentor.1,
// so it does not touch the nova.13 approval checked by portal.mjs.
import assert from 'node:assert/strict';
export async function exerciseDecisions(browser,base,password) {
  async function login(user,locale) {
    const page=await browser.newPage({locale,viewport:{width:1280,height:900}});
    await page.goto(base+'/Account/Login');
    await page.fill('#u',user);
    await page.fill('#p',password);
    await page.locator('form:has(#u) button[type=submit]').click();
    await page.locator('form[action="/Account/Logout"]').waitFor({state:'attached'});
    return page;
  }
  const text=page=>page.locator('.obs').innerText();
  const act=async(page,button,ok=true)=>{
    await Promise.all([page.waitForNavigation(),button.click()]);
    const flash=await page.locator('.flash').allTextContents().then(x=>x.join(' '));
    assert.equal(await page.locator(ok?'.flash.ok':'.flash.err').count(),1,flash);
    return flash;
  };
  // Student, Turkish: new wording, select two courses, submit for advisor approval.
  const learner=await login('nova.11','tr-TR');
  await learner.goto(base+'/Portal?tab=basket');
  let body=await text(learner);
  for (const term of ['Dönem ders seçimi','Dersi seç']) assert.ok(body.includes(term),'missing TR term '+term);
  assert.doesNotMatch(await learner.locator('body').innerText(),/[Ss]epet/);
  for (const code of ['N1103','N1104']) {
    const row=learner.locator('.obs-row').filter({hasText:code+' / A'});
    await act(learner,row.locator('button[value=add]'));
  }
  body=await text(learner);
  for (const term of ['Ders kayıt talebi','Seçimi kaldır','Ders seçimini danışman onayına gönder']) assert.ok(body.includes(term),'missing TR term '+term);
  await act(learner,learner.locator('button[value=submit]'));
  assert.match(await text(learner),/Bekliyor/);

  // Advisor, English: explanation, wording, and the reason is required for Return / Reject.
  const mentor=await login('mentor.1','en-US');
  await mentor.goto(base+'/Portal');
  const link=await mentor.locator('#members a').filter({hasText:'NV100011'}).getAttribute('href');
  await mentor.goto(base+link);
  body=await text(mentor);
  for (const term of ['Registration request','Return: the request goes back to the student','Reject: the request is closed for good','Reason (required for Return / Reject)'])
    assert.ok(body.includes(term),'missing EN text '+term);
  assert.doesNotMatch(await mentor.locator('body').innerText(),/[Bb]asket/);
  const reason=mentor.locator('input[name=reason]');
  for (const [op,value] of [['return',''],['reject',''],['return','   ']]) {
    await reason.fill(value);
    await mentor.locator(`button[value=${op}]`).click();
    await mentor.waitForTimeout(300);
    assert.equal(new URL(mentor.url()).pathname+new URL(mentor.url()).search,link,'form was sent with a blank reason');
    assert.equal(await reason.evaluate(e=>e.validity.valid),false,'browser accepted blank reason');
  }
  // Bypass the browser check: the server must still refuse a whitespace-only reason.
  await reason.evaluate(e=>{e.removeAttribute('required');e.removeAttribute('pattern');e.value=' \t ';});
  await act(mentor,mentor.locator('button[value=return]'),false);
  assert.match(await text(mentor),/Pending/);
  // Return with a reason.
  await mentor.locator('input[name=reason]').fill('Add N1105 instead of N1104');
  await act(mentor,mentor.locator('button[value=return]'));
  assert.match(await text(mentor),/Returned/);

  // Student sees the return and its reason, edits and resubmits.
  await learner.goto(base+'/Portal?tab=basket');
  body=await text(learner);
  assert.ok(body.includes('İade edildi') && body.includes('Add N1105 instead of N1104'),'return not shown to student');
  await learner.goto(base+'/Notifications');
  assert.ok((await learner.locator('#main').innerText()).includes('düzeltme için iade edildi'),'return notice missing');
  await learner.goto(base+'/Portal?tab=basket');
  const item=learner.locator('form.toolbar').filter({hasText:'N1104 / A'}).filter({has:learner.locator('button[value=remove]')});
  await act(learner,item.locator('button[value=remove]'));
  await act(learner,learner.locator('.obs-row').filter({hasText:'N1105 / A'}).locator('button[value=add]'));
  await act(learner,learner.locator('button[value=submit]'));
  assert.match(await text(learner),/Bekliyor/);

  // Advisor rejects with a reason.
  await mentor.goto(base+link);
  await mentor.locator('input[name=reason]').fill('Load not suitable this term');
  await act(mentor,mentor.locator('button[value=reject]'));
  assert.match(await text(mentor),/Rejected/);

  // Student: rejected request is closed (no edit or submit) and nothing was enrolled; a new selection is possible.
  await learner.goto(base+'/Portal?tab=basket');
  body=await text(learner);
  assert.ok(body.includes('Reddedildi') && body.includes('Load not suitable this term'),'rejection not shown');
  assert.equal(await learner.locator('button[value=remove]').count(),0,'rejected request still editable');
  assert.equal(await learner.locator('button[value=submit]').count(),0,'rejected request can be resubmitted');
  await learner.goto(base+'/Notifications');
  assert.ok((await learner.locator('#main').innerText()).includes('reddedildi'),'reject notice missing');
  await learner.goto(base+'/Portal?tab=progress');
  assert.doesNotMatch(await text(learner),/N110[345]/,'returned or rejected courses were enrolled');
  await learner.goto(base+'/Portal?tab=basket');
  await act(learner,learner.locator('.obs-row').filter({hasText:'N1103 / A'}).locator('button[value=add]'));
  assert.ok(await learner.locator('button[value=submit]').count()===1,'new request not started after rejection');

  // Another advisor cannot reach the request.
  const stranger=await login('mentor.2','en-US');
  await stranger.goto(base+link);
  assert.equal(new URL(stranger.url()).pathname,'/Account/Denied');
  for (const p of [learner,mentor,stranger]) await p.close();
  console.log('PASS course selection wording TR/EN, advisor explanation, blank reason refused in browser and server, return/edit/resubmit, reject closed, no enrollment');
}
