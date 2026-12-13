import assert from 'node:assert/strict';
export async function exercisePortal(browser,base,password) {
  async function login(user,locale) {
    const page=await browser.newPage({locale,viewport:{width:390,height:844}});
    await page.goto(base+'/Account/Login');
    await page.fill('#u',user);
    await page.fill('#p',password);
    await page.locator('form:has(#u) button[type=submit]').click();
    await page.locator('form[action="/Account/Logout"]').waitFor({state:'attached'});
    return page;
  }
  const learner=await login('nova.13','tr-TR');
  const get=async(page,path)=>{
    assert.equal((await page.goto(base+path)).status(),200);
    assert.equal(await page.locator('.obs').count(),1);
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1));
    assert.doesNotMatch(await page.locator('.obs').innerText(),/Obs_\w+/);
  };
  const act=async(page,button)=>{
    await Promise.all([page.waitForNavigation(),button.click()]);
    assert.equal(await page.locator('.flash.ok').count(),1,await page.locator('.flash').allTextContents().then(x=>x.join(' ')));
  };
  for (const tab of ['overview','basket','record','progress','documents']) await get(learner,'/Portal?tab='+tab);
  await learner.locator('[data-theme-toggle]').click();
  await get(learner,'/Portal?tab=basket');
  for (const code of ['N1101','N1102']) {
    const row=learner.locator('.obs-row').filter({hasText:code+' / A'});
    await act(learner,row.locator('button[value=add]'));
  }
  assert.match(await learner.locator('.obs').innerText(),/çakışması/);
  await act(learner,learner.locator('button[value=submit]'));
  assert.match(await learner.locator('.obs').innerText(),/Bekliyor/);
  await get(learner,'/Portal?tab=progress');
  assert.doesNotMatch(await learner.locator('.obs').innerText(),/N110[12]/);
  const mentor=await login('mentor.1','en-US');
  await get(mentor,'/Portal');
  const link=await mentor.locator('#members a').filter({hasText:'NV100013'}).getAttribute('href');
  await get(mentor,link);
  await act(mentor,mentor.locator('button[value=approve]'));
  await get(learner,'/Portal?tab=progress');
  const timetable=await learner.locator('.obs .card').first().innerText();
  for(const code of ['N1101','N1102']) assert.ok(timetable.includes(code),code+' missing from approved timetable');
  const stranger=await login('mentor.2','en-US');
  await stranger.goto(base+link);
  assert.equal(new URL(stranger.url()).pathname,'/Account/Denied');
  for(const kind of ['record','schedule','exams','certificate']){
    const result=await learner.request.get(base+'/Portal/Download?kind='+kind);
    assert.equal((await result.body()).subarray(0,5).toString(),'%PDF-');
  }
  const grad=await login('nova.1','en-US');
  await get(grad,'/Portal?tab=record');
  assert.match(await grad.locator('.obs').innerText(),/Graduated/);
  assert.equal((await grad.request.get(base+'/Portal/Download?kind=certificate',{maxRedirects:0})).status(),302);
  console.log('PASS mobile TR/EN, class warning, atomic approval, advisor scope, PDFs and graduate');
}
