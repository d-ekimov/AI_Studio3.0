import test from 'node:test';
import assert from 'node:assert/strict';
import {createOwnWalletReadPreview,validSnapshot,formatMinor} from './wallet-read-preview.mjs';
const A='10000000-0000-4000-8000-000000000001',B='10000000-0000-4000-8000-000000000002',id1='40000000-0000-4000-8000-000000000001',id2='40000000-0000-4000-8000-000000000002',time='2026-12-28T15:03:00.123456+00:00';
const snapshot=()=>({state:'ready',currency:'RUB',minorUnits:2,balanceMinor:'123456789012345',reservedMinor:'45',availableMinor:'123456789012300',funds:[{fundType:'bonus',balanceMinor:'100',reservedMinor:'45',availableMinor:'55'},{fundType:'cash',balanceMinor:'123456789012245',reservedMinor:'0',availableMinor:'123456789012245'}],spendingRestricted:false,depositsRestricted:false,currencyEnabled:true,commercialEnabled:false});
const row=id=>({id,createdAt:time,operation:'charge',amountMinor:'-12',balanceAfterMinor:'88',product:'ai_studio'});
const page=(rows,next=null)=>({kind:'ledger',currency:'RUB',rows,next,commercialEnabled:false});
function fixture(){const f={id:A,token:'synthetic-token-a',current:'aal1',next:'aal1',calls:[],response:snapshot(),mutate:null};
 f.auth={getUser:async()=>({data:{user:{id:f.id}}}),getSession:async()=>({data:{session:{user:{id:f.id},access_token:f.token}}}),mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:f.current,nextLevel:f.next}})}};
 f.rpc=async(name,args)=>{f.calls.push([name,args]);const data=typeof f.response==='function'?f.response(name,args):f.response;if(f.mutate)f.mutate();return{data};};return f;}
test('default off, no calls; verified account and conditional MFA required',async()=>{
 const f=fixture();assert.equal((await createOwnWalletReadPreview(f).snapshot()).state,'not_enabled');assert.equal(f.calls.length,0);
 const c=createOwnWalletReadPreview(f,{enabled:true});f.next='aal2';assert.equal((await c.snapshot()).state,'denied');assert.equal(f.calls.length,0);f.current='aal2';assert.equal((await c.snapshot()).state,'ok');assert.deepEqual(f.calls,[['ravdic_wallet_snapshot_v1',{p_expected:A,p_currency:'RUB'}]]);
});
test('exact money and fund totals; no floats, no legacy balance arithmetic',()=>{
 const x=snapshot();assert.ok(validSnapshot(x,'RUB'));assert.equal(formatMinor(x.balanceMinor,2),'1234567890123.45');assert.equal(formatMinor('-12',2),'-0.12');assert.throws(()=>formatMinor(123,2));
 for(const change of [x=>x.balanceMinor=1,x=>x.availableMinor='0',x=>x.funds[0].availableMinor='0',x=>x.funds[1].fundType='bonus',x=>x.commercialEnabled=true,x=>x.legacyBalance='100',x=>x.funds[0].idempotency='private']){const x=snapshot();change(x);assert.equal(validSnapshot(x,'RUB'),false);}
});
test('missing and inconsistent wallet states keep unknown values explicit',()=>{
 const x={...snapshot(),state:'not_created',balanceMinor:null,reservedMinor:null,availableMinor:null,funds:[],spendingRestricted:null,depositsRestricted:null};assert.ok(validSnapshot(x,'RUB'));assert.equal(validSnapshot({...x,balanceMinor:'0'},'RUB'),false);
 const mismatch={...snapshot(),state:'reconciliation_required',availableMinor:null,funds:[]};assert.ok(validSnapshot(mismatch,'RUB'));assert.equal(validSnapshot({...mismatch,availableMinor:'0'},'RUB'),false);
});
test('bounded exact keyset history preserves microsecond cursor and excludes duplicate rows',async()=>{
 const f=fixture(),c=createOwnWalletReadPreview(f,{enabled:true});
 f.response=(_name,args)=>args.p_before_id===null?page([row(id2)],{id:id2,createdAt:time}):page([row(id1)]);
 const r=await c.history({limit:1,maxPages:2});assert.equal(r.state,'ok');assert.deepEqual(r.rows.map(x=>x.id),[id2,id1]);assert.equal(f.calls[1][1].p_before_time,time);assert.equal(f.calls[1][1].p_before_id,id2);assert.ok(Object.isFrozen(r.rows[0]));
 f.response=page([row(id1)],{id:id1,createdAt:time});assert.equal((await c.history({limit:1,maxPages:2})).state,'invalid_response');
});
test('wrong cursor, extra fields, wrong currency and live commercial flag rejected',async()=>{
 const f=fixture(),c=createOwnWalletReadPreview(f,{enabled:true});
 for(const d of [page([{...row(id1),idempotencyKey:'secret'}]),page([row(id1)],{id:id2,createdAt:time}),{...page([row(id1)]),currency:'USD'},{...page([row(id1)]),commercialEnabled:true}]){f.response=d;assert.equal((await c.history({limit:1})).state,'invalid_response');}
 assert.equal((await c.history({limit:51})).state,'invalid');
});
test('payment pending status stays distinct from wallet credit, no external ids',async()=>{
 const f=fixture(),c=createOwnWalletReadPreview(f,{enabled:true});const p={id:id1,createdAt:time,status:'pending',amountMinor:'900',refundedMinor:'0',updatedAt:time};f.response={kind:'payments',currency:'RUB',commercialEnabled:false,rows:[p],next:null};
 const r=await c.history({kind:'payments'});assert.equal(r.state,'ok');assert.equal(r.rows[0].status,'pending');assert.equal(f.calls[0][1].p_kind,'payments');
 f.response.rows=[{...p,externalPaymentId:'private'}];assert.equal((await c.history({kind:'payments'})).state,'invalid_response');
});
test('account switch, token refresh and invalidation suppress late data',async()=>{
 for(const mutate of [f=>{f.id=B;f.token='b';},f=>{f.token='rotated';},(_f,c)=>c.invalidate()]){const f=fixture(),c=createOwnWalletReadPreview(f,{enabled:true});f.mutate=()=>mutate(f,c);assert.equal((await c.snapshot()).state,'account_changed');}
});
test('history account switches during second page returns no partial data',async()=>{
 const f=fixture(),c=createOwnWalletReadPreview(f,{enabled:true});f.response=(_name,args)=>args.p_before_id===null?page([row(id2)],{id:id2,createdAt:time}):page([row(id1)]);f.mutate=()=>{if(f.calls.length===2)f.id=B;};const r=await c.history({limit:1,maxPages:2});assert.equal(r.state,'account_changed');assert.equal(r.rows,undefined);
});

test('history enforces timestamp microseconds and UUID descending order from deployed SQL',async()=>{
 const f=fixture(),c=createOwnWalletReadPreview(f,{enabled:true});const older={...row(id2),createdAt:'2026-12-28T15:03:00.123455Z'};
 f.response=page([row(id1),older]);assert.equal((await c.history({limit:2})).state,'ok');
 f.response=page([older,row(id1)]);assert.equal((await c.history({limit:2})).state,'invalid_response');
 f.response=page([row(id1),row(id2)]);assert.equal((await c.history({limit:2})).state,'invalid_response');
});
