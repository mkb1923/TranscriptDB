import assert from 'node:assert/strict';
import { chromium } from 'playwright-core';
import { createInterface } from 'node:readline';
import { mkdirSync, appendFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const baseURL = process.argv[2] ?? 'http://localhost:5080';
assert.match(baseURL, /^http:\/\/localhost:50[89][0-9]$/);
const anonymous = process.argv.includes('--public');
const dir = fileURLToPath(new URL('../logs/',import.meta.url));
mkdirSync(dir, {recursive:true});
const path = join(dir,'roles-'+new Date().toISOString().replace(/[:.]/g,'-')+'.txt');
const log = msg => { console.log(msg); appendFileSync(path,msg+'\n','utf8'); };
let password = '';
if (!anonymous) {
  if (process.stdin.isTTY) throw Error('Run Roller.cmd for the masked password prompt.');
  const lines = createInterface({input:process.stdin});
  for await (const line of lines) {password=line.replace(/^\uFEFF/,'');break;}
  if(!password) throw Error('Empty demo password.');
}
const browser = await chromium.launch({channel:process.env.TDB_BROWSER || 'msedge', headless:true});
const pages = new Map();
let loginFailed = false;
let failed = 0;
async function session(user) {
  if (pages.has(user)) return pages.get(user);
  if (loginFailed) throw Error('Stopped after a failed login.');
  const page = await browser.newPage({baseURL, locale:'tr-TR', viewport:{width:1366,height:860}});
  page.setDefaultTimeout(8000);
  await page.goto('/Account/Login');
  assert.equal(new URL(page.url()).origin,baseURL);
  await page.fill('#u',user);
  await page.fill('#p',password);
  // Keep credentials on the local demo. Block any subsequent write to academic endpoints.
  await page.route('**/*', route=>{
    const req=route.request(), url=new URL(req.url());
    const safe=req.method()==='GET' || req.method()==='HEAD' ||
      (req.method()==='POST' && ['/Account/Login','/Account/Logout'].includes(url.pathname));
    return url.origin===baseURL && safe ? route.continue() : route.abort();
  });
  await Promise.all([page.waitForNavigation(), page.locator('form:has(#u) button[type=submit]').click()]);
  if (!(await page.locator('form[action="/Account/Logout"]').count())) {
    loginFailed=true;
    throw Error('Login failed for '+user+'. Check the local demo password and running instance.');
  }
  pages.set(user,page);
  assert.ok((await page.locator('body').textContent()).includes(user),'Account menu mismatch: '+user);
  assert.equal((await page.reload()).status(),200);
  log('PASS session '+user+' '+new URL(page.url()).pathname);
  return page;
}

async function publicChecks(){
  const page = await browser.newPage({baseURL,locale:'tr-TR'});
  assert.equal((await page.goto('/Account/Login')).status(),200);
  assert.equal(new URL(page.url()).origin,baseURL);
  assert.equal(await page.locator('form:has(#u) input#p[type=password]').count(),1);
  assert.ok((await page.locator('.demo-accounts').innerText()).includes('nova.13'),'Expected the university demo.');
  log('PASS university login page');
  for(const endpoint of ['/Student','/Instructor','/Registrar','/Admin','/Portal','/Portal/Download?kind=record']){
    const result=await page.request.get(endpoint,{maxRedirects:0});
    assert.equal(result.status(),302,endpoint);
    assert.equal(new URL(result.headers().location,baseURL).pathname,'/Account/Login');
    log('PASS anonymous blocked '+endpoint);
  }
  await page.close();
}
try {
  log('OBS '+baseURL+' '+new Date().toISOString());
  await publicChecks();
  if(!anonymous){
    const {checkStudent}=await import('./student-check.mjs');
    const {checkTeacher}=await import('./teacher-check.mjs');
    const {checkStaff}=await import('./staff-check.mjs');
    for (const [name,check] of [['student',checkStudent],['teacher',checkTeacher],['staff',checkStaff]]){
      try { await check(session); log('PASS '+name); }
      catch(err) {
        failed++;
        const trace=String(err.stack).split('\n').find(row=>row.includes('-check.mjs')) || '';
        const detail=String(err.message).split('\n').slice(0,5).join(' ').slice(0,300);
        log(('FAIL '+name+' '+detail+' '+trace).replaceAll(password,'[redacted]'));
        if(loginFailed) break;
      }
    }
  }
} catch(err) {
  failed++;
  log('FAIL '+String(err.message).split('\n')[0].slice(0,180));
} finally {
  password='';
  for(const [user,page] of pages){
    try {
      await Promise.all([page.waitForNavigation(),page.locator('form[action="/Account/Logout"]').evaluate(f=>f.requestSubmit())]);
      const resp=await page.request.get('/Portal',{maxRedirects:0});
      assert.equal(resp.status(),302);
      assert.equal(new URL(resp.headers().location,baseURL).pathname,'/Account/Login');
    } catch { failed++;log('FAIL logout '+user); }
  }
  await browser.close();
  log((failed?'FAIL':'PASS')+' '+(anonymous?'public checks':'role checks and logout')+' | '+pages.size+' signed-in accounts | '+failed+' failures');
  process.exitCode=failed ? 1 : 0;
}
