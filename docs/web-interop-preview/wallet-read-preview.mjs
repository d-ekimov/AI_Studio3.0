import {verifiedPanelBinding,samePanelBinding} from '../../owner-panel-read-transport.mjs';
// Disabled read-only wallet compatibility contract. No live site / APK integration or payment route.
const uid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const currency=v=>typeof v==='string'&&/^[A-Z]{3}$/.test(v);
const amount=v=>typeof v==='string'&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
const signed=v=>typeof v==='string'&&/^(0|-?[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)>=-9223372036854775808n&&BigInt(v)<=9223372036854775807n;
const exact=(v,keys)=>v!==null&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(v).length===keys.length&&keys.every(k=>Object.hasOwn(v,k));
const timestamp=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$/.test(v)&&Number.isFinite(Date.parse(v));
function micros(s){const m=/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:\d{2})$/.exec(s);return BigInt(Date.parse(m[1]+m[3]))*1000n+BigInt((m[2]||'').padEnd(6,'0'));}
const earlier=(a,b)=>micros(a.createdAt)<micros(b.createdAt)||micros(a.createdAt)===micros(b.createdAt)&&a.id.toLowerCase()<b.id.toLowerCase();
const copy=v=>Object.freeze(JSON.parse(JSON.stringify(v),(_k,x)=>x&&typeof x==='object'?Object.freeze(x):x));
const error=state=>({state});
const snapshotKeys=['state','currency','minorUnits','balanceMinor','reservedMinor','availableMinor','funds','spendingRestricted','depositsRestricted','currencyEnabled','commercialEnabled'];
const fundKeys=['fundType','balanceMinor','reservedMinor','availableMinor'];
const ledgerOps=new Set(['deposit','charge','refund','adjustment','chargeback','deposit_refund','debt_repayment']);
const paymentStates=new Set(['pending','processing','succeeded','failed','cancelled','partially_refunded','refunded','chargeback']);
const fundValid=f=>exact(f,fundKeys)&&['cash','bonus'].includes(f.fundType)&&amount(f.balanceMinor)&&amount(f.reservedMinor)&&amount(f.availableMinor)&&BigInt(f.reservedMinor)<=BigInt(f.balanceMinor)&&BigInt(f.balanceMinor)-BigInt(f.reservedMinor)===BigInt(f.availableMinor);
export function validSnapshot(x,c){
 if(!exact(x,snapshotKeys)||x.currency!==c||!currency(c)||!Number.isInteger(x.minorUnits)||x.minorUnits<0||x.minorUnits>6||x.commercialEnabled!==false||typeof x.currencyEnabled!=='boolean'||!Array.isArray(x.funds)||x.funds.length>2)return false;
 if(x.state==='not_created')return x.balanceMinor===null&&x.reservedMinor===null&&x.availableMinor===null&&x.funds.length===0&&x.spendingRestricted===null&&x.depositsRestricted===null;
 if(!amount(x.balanceMinor)||!amount(x.reservedMinor)||typeof x.spendingRestricted!=='boolean'||typeof x.depositsRestricted!=='boolean')return false;
 if(x.state==='reconciliation_required')return x.availableMinor===null&&x.funds.length===0;
 return x.state==='ready'&&amount(x.availableMinor)&&BigInt(x.balanceMinor)-BigInt(x.reservedMinor)===BigInt(x.availableMinor)&&x.funds.every(fundValid)&&new Set(x.funds.map(f=>f.fundType)).size===x.funds.length&&['balanceMinor','reservedMinor','availableMinor'].every(k=>x.funds.reduce((a,f)=>a+BigInt(f[k]),0n)===BigInt(x[k]));
}
const cursorValid=v=>exact(v,['createdAt','id'])&&timestamp(v.createdAt)&&typeof v.id==='string'&&uid.test(v.id);
function ledgerRow(x){return exact(x,['id','createdAt','operation','amountMinor','balanceAfterMinor','product'])&&typeof x.id==='string'&&uid.test(x.id)&&timestamp(x.createdAt)&&ledgerOps.has(x.operation)&&signed(x.amountMinor)&&amount(x.balanceAfterMinor)&&(x.product===null||typeof x.product==='string'&&/^[a-z][a-z0-9_]{0,79}$/.test(x.product));}
function paymentRow(x){return exact(x,['id','createdAt','status','amountMinor','refundedMinor','updatedAt'])&&typeof x.id==='string'&&uid.test(x.id)&&timestamp(x.createdAt)&&timestamp(x.updatedAt)&&paymentStates.has(x.status)&&amount(x.amountMinor)&&x.amountMinor!=='0'&&amount(x.refundedMinor)&&BigInt(x.refundedMinor)<=BigInt(x.amountMinor);}
function validPage(x,c,kind,limit,cursor){
 if(!exact(x,['kind','currency','rows','next','commercialEnabled'])||x.kind!==kind||x.currency!==c||x.commercialEnabled!==false||!Array.isArray(x.rows)||x.rows.length>limit||!x.rows.every(kind==='ledger'?ledgerRow:paymentRow)||new Set(x.rows.map(r=>r.id)).size!==x.rows.length||x.rows.some(r=>cursor?.id===r.id))return false;
 let previous=cursor;for(const row of x.rows){if(previous&&!earlier(row,previous))return false;previous=row;}
 if(x.next===null)return true;
 return x.rows.length===limit&&cursorValid(x.next)&&x.rows.at(-1).id===x.next.id&&x.rows.at(-1).createdAt===x.next.createdAt;
}
export function formatMinor(v,minorUnits){
 if(!signed(v)||!Number.isInteger(minorUnits)||minorUnits<0||minorUnits>6)throw Error('invalid exact amount');
 const n=BigInt(v),a=n<0n?-n:n,scale=10n**BigInt(minorUnits);
 return (n<0n?'-':'')+(a/scale).toString()+(minorUnits?'.'+(a%scale).toString().padStart(minorUnits,'0'):'');
}
export function createOwnWalletReadPreview(client,{enabled=false,readTransport}={}){
 let epoch=0;
 function invalidate(){epoch++;readTransport?.invalidate();}
 async function bind(){
  if(readTransport)return verifiedPanelBinding(client);
  try{
   const u=await client.auth.getUser(),s=await client.auth.getSession(),m=await client.auth.mfa.getAuthenticatorAssuranceLevel();
   const id=u?.data?.user?.id,session=s?.data?.session;
   if(u?.error||s?.error||m?.error||typeof id!=='string'||!uid.test(id)||session?.user?.id!==id||typeof session.access_token!=='string'||!session.access_token||!['aal1','aal2'].includes(m?.data?.currentLevel)||(m.data.nextLevel==='aal2'&&m.data.currentLevel!=='aal2'))return null;
   return {id,token:session.access_token};
  }catch{return null;}
 }
 async function start(){const mark=epoch,b=await bind();return b&&mark===epoch?{mark,...b}:null;}
 async function current(b){if(b.mark!==epoch)return false;if(readTransport)return await samePanelBinding(client,b)&&b.mark===epoch;const now=await bind();return b.mark===epoch&&now?.id===b.id&&now?.token===b.token;}
 async function read(b,name,args){
  if(!(await current(b)))return error('account_changed');
  try{const r=await (readTransport?readTransport.rpc(b,name,{p_expected:b.id,...args}):client.rpc(name,{p_expected:b.id,...args}));if(!(await current(b)))return error('account_changed');if(r?.error)return error(r.error.code==='42501'?'denied':'unavailable');return {state:'ok',data:r?.data};}catch{return error('unavailable');}
 }
 async function snapshot(c='RUB'){
  if(enabled!==true)return error('not_enabled');if(!currency(c))return error('invalid');
  const b=await start();if(!b)return error('denied');
  const r=await read(b,'ravdic_wallet_snapshot_v1',{p_currency:c});if(r.state!=='ok')return r;if(!validSnapshot(r.data,c))return error('invalid_response');return {state:'ok',readOnly:true,data:copy(r.data)};
 }
 async function history({currency:c='RUB',kind='ledger',limit=20,maxPages=5,cursor=null}={}){
  if(enabled!==true)return error('not_enabled');if(!currency(c)||!['ledger','payments'].includes(kind)||!Number.isInteger(limit)||limit<1||limit>50||!Number.isInteger(maxPages)||maxPages<1||maxPages>20||(cursor!==null&&!cursorValid(cursor)))return error('invalid');
  const b=await start();if(!b)return error('denied');
  const rows=[],ids=new Set();let next=cursor;
  for(let i=0;i<maxPages;i++){
   const r=await read(b,'ravdic_wallet_history_v1',{p_currency:c,p_kind:kind,p_limit:limit,p_before_time:next?.createdAt??null,p_before_id:next?.id??null});
   if(r.state!=='ok')return r;
   if(!validPage(r.data,c,kind,limit,next))return error('invalid_response');
   for(const row of r.data.rows){if(ids.has(row.id))return error('invalid_response');ids.add(row.id);rows.push(row);}
   next=r.data.next;if(next===null)break;
  }
  if(!(await current(b)))return error('account_changed');
  return {state:'ok',readOnly:true,kind,currency:c,rows:copy(rows),next:next?copy(next):null};
 }
 return Object.freeze({snapshot,history,invalidate});
}
