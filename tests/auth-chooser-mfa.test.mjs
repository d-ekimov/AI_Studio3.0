import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
const html=readFileSync(new URL('../auth.html',import.meta.url),'utf8').replace(/\r\n/g,'\n');
function cut(begin,end) {
  const a=html.indexOf(begin),b=html.indexOf(end,a+begin.length);
  assert.ok(a>=0&&b>a,begin);
  return html.slice(a,b);
}
function fixture(){
  const events={}, calls=[], notices=[];
  let assurance='aal1',verifyOutcome='ok',challengeError=false,redirect=null;
  const make=()=>({value:'',required:true,disabled:false,hidden:false,innerHTML:'',parent:{hidden:false},classList:{toggle(){}},setAttribute(){},closest(){return this.parent},focus(){},addEventListener(e,fn){events[e]=fn}});
  const elements=Object.fromEntries(['emailInput','passwordInput','nameInput','nameField','loginTab','registerTab','forgotRow','heading','description','loginMfaField','loginMfaCode','submitButton','googleButton'].map(k=>[k,make()]));
  elements.emailInput.value='synthetic@example.test';elements.passwordInput.value='synthetic-password';
  const context={
    ...elements,currentMode:'login',busy:false,recoveryMode:false,authUrl:'https://demo.example.test/auth.html',profileUrl:'https://demo.example.test/profile.html',
    document:{getElementById(id){assert.ok(elements[id],id);return elements[id]}},
    window:{location:{replace(url){redirect=url}}},
    authForm:{addEventListener(name,fn){events['form:'+name]=fn}},
    showNotice(msg,type=''){notices.push({msg,type})},setBusy(v){context.busy=v;elements.submitButton.disabled=v},
    getTurnstileToken(){throw Error('MFA must not request CAPTCHA again')},resetTurnstile(){throw Error('Unexpected reset')},
    showRecoveryMode(){throw Error('Unexpected recovery')},
    supabase:{auth:{
      signInWithOAuth:async(options)=>{calls.push(['oauth',options]);return {error:null}},
      mfa:{
        getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:assurance,nextLevel:'aal2'},error:null}),
        listFactors:async()=>({data:{totp:[{id:'factor-fixture',status:'verified'}]},error:null}),
        challenge:async({factorId})=>{calls.push(['challenge',factorId]);return challengeError?{error:Error('fixture challenge unavailable')}:{data:{id:'fixture-challenge-'+calls.filter(c=>c[0]==='challenge').length},error:null}},
        verify:async(options)=>{calls.push(['verify',options]);if(verifyOutcome==='throw')throw Error('fixture network uncertainty');if(verifyOutcome==='error')return {error:Error('fixture rejection')};if(typeof verifyOutcome==='object')return verifyOutcome.promise;assurance='aal2';return {error:null}}
      }
    }}
  };
  vm.createContext(context);
  const scope=cut('let mfaFactorId = null;','function showNotice(');
  vm.runInContext(scope,context);
  vm.runInContext(cut('function setMode(mode) {','loginTab.addEventListener'),context);
  vm.runInContext(cut('authForm.addEventListener("submit",','document.getElementById("googleButton").addEventListener("click",'),context);
  vm.runInContext(cut('document.getElementById("googleButton").addEventListener("click",','document.getElementById("forgotButton").addEventListener("click",'),context);
  return {elements,calls,notices,events,context,start:()=>vm.runInContext('continueOrRequestMfa()',context),submit:()=>events['form:submit']({preventDefault(){}}),setVerify(v){verifyOutcome=v},setChallengeError(v){challengeError=v},redirect:()=>redirect,setAal(v){assurance=v}};
}
const plain=x=>JSON.parse(JSON.stringify(x));

test('Google uses account selection without changing callback, scopes or credentials',async()=>{
  const f=fixture();await f.events.click();
  const c=plain(f.calls[0]);assert.deepEqual(c,['oauth',{provider:'google',options:{redirectTo:'https://demo.example.test/auth.html',queryParams:{prompt:'select_account'}}}]);
});
test('MFA phase hides and empties autofilled credentials, then awaits verified factor',async()=>{
  const f=fixture();await f.start();
  for(const k of ['emailInput','passwordInput']){assert.equal(f.elements[k].value,'');assert.equal(f.elements[k].disabled,true);assert.equal(f.elements[k].parent.hidden,true)}
  assert.equal(f.elements.loginMfaCode.value,'');assert.equal(f.elements.loginMfaCode.required,true);
  assert.deepEqual(f.calls,[['challenge','factor-fixture']]);assert.equal(f.redirect(),null);
});
test('rejected code is cleared and next user submission uses fresh challenge; leading zero preserved',async()=>{
  const f=fixture();await f.start();f.setVerify('error');f.elements.loginMfaCode.value='123456';await f.submit();
  assert.equal(f.elements.loginMfaCode.value,'');assert.equal(f.redirect(),null);assert.equal(f.calls.filter(c=>c[0]==='verify').length,1);
  assert.match(f.notices.at(-1).msg,/Код не принят/);
  f.setVerify('ok');f.elements.loginMfaCode.value='012345';await f.submit();
  const verifies=plain(f.calls.filter(c=>c[0]==='verify'));
  assert.equal(verifies.length,2);assert.notEqual(verifies[0][1].challengeId,verifies[1][1].challengeId);assert.equal(verifies[1][1].code,'012345');assert.equal(f.redirect(),'https://demo.example.test/profile.html');
});
test('uncertain network result never reuses prior challenge and does not auto-submit',async()=>{
  const f=fixture();await f.start();f.setVerify('throw');f.elements.loginMfaCode.value='123456';await f.submit();
  assert.equal(f.calls.filter(c=>c[0]==='verify').length,1);assert.equal(f.redirect(),null);assert.equal(f.elements.loginMfaCode.value,'');
  f.setVerify('ok');f.elements.loginMfaCode.value='654321';await f.submit();
  assert.equal(f.calls.filter(c=>c[0]==='challenge').length,2);assert.equal(f.redirect(),'https://demo.example.test/profile.html');
});
test('unavailable fresh challenge sends no verification; no stale code survives',async()=>{
  const f=fixture();await f.start();f.setVerify('error');f.elements.loginMfaCode.value='123456';await f.submit();
  f.setChallengeError(true);f.elements.loginMfaCode.value='654321';await f.submit();
  assert.equal(f.calls.filter(c=>c[0]==='verify').length,1);assert.equal(f.redirect(),null);assert.equal(f.elements.loginMfaCode.value,'');
  f.setChallengeError(false);f.setVerify('ok');f.elements.loginMfaCode.value='001234';await f.submit();
  assert.equal(f.calls.filter(c=>c[0]==='verify').length,2);assert.equal(f.redirect(),'https://demo.example.test/profile.html');
});
test('busy guard prevents double submission and invalid code never calls backend',async()=>{
  const f=fixture();await f.start();f.elements.loginMfaCode.value='12345';await f.submit();assert.equal(f.calls.filter(c=>c[0]==='verify').length,0);
  let resolve;const promise=new Promise(r=>resolve=r);f.setVerify({promise});f.elements.loginMfaCode.value='123456';const p=f.submit();await Promise.resolve();await f.submit();assert.equal(f.calls.filter(c=>c[0]==='verify').length,1);f.setAal('aal2');resolve({error:null});await p;
});
test('MFA view cannot switch to registration branch while a challenge exists',()=>{
  assert.match(html,/function setMode\(mode\) \{\s*if \(mfaChallengeId\) return;/);
  assert.match(html,/currentMode = "login";\s*\/\/ The verified factor/);
});
test('returning to normal sign-in after a completed challenge restores credential fields',async()=>{
  const f=fixture();await f.start();f.elements.loginMfaCode.value='123456';await f.submit();
  vm.runInContext('setMode("login")',f.context);
  for(const k of ['emailInput','passwordInput']){assert.equal(f.elements[k].disabled,false);assert.equal(f.elements[k].required,true);assert.equal(f.elements[k].parent.hidden,false)}
  assert.equal(f.elements.loginMfaField.hidden,true);assert.equal(f.elements.loginMfaCode.required,false);
});