// Service-only branch claim mapping. No client-supplied system role is accepted here.
// This helper does not dispatch, calculate tokens, or authorize a provider request.
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const exact=(x,k)=>x&&typeof x==="object"&&!Array.isArray(x)&&Object.keys(x).length===k.length&&k.every(a=>Object.hasOwn(x,a));
const fail=()=>{throw Error("branch_context_unverified");};
export function verifiedBranchPrompt(claim,{expectedBranchId,expectedModel}){
 if(!exact(claim,["state","claim","branchId","model","responseLength","messages"])||claim.state!=="admitted"||!uuid.test(claim.claim)||!uuid.test(expectedBranchId)||claim.branchId!==expectedBranchId||claim.model!==expectedModel||typeof expectedModel!=="string"||!expectedModel.trim()||!["short","medium","long"].includes(claim.responseLength)||!Array.isArray(claim.messages)||claim.messages.length<1||claim.messages.length>40)fail();
 let bytes=0,system=0;const ids=new Set(),messages=[];
 for(const m of claim.messages){if(!exact(m,["id","role","content","attachments","citations","research_job_id"])||!uuid.test(m.id)||ids.has(m.id)||!["system","user","assistant"].includes(m.role)||typeof m.content!=="string"||!m.content.trim()||!Array.isArray(m.attachments)||m.attachments.length>8||!Array.isArray(m.citations)||m.citations.length>100||(m.research_job_id!==null&&!uuid.test(m.research_job_id)))fail();ids.add(m.id);
  const n=new TextEncoder().encode(m.content).length;bytes+=n;if(n>12000||bytes>60000)fail();
  if(m.role==="system"){system++;if(system!==1||messages.length!==0||n>6000||m.attachments.length||m.citations.length||m.research_job_id!==null)fail();}
  // Preserve references for existing owner-bound hydration; never use raw reference URLs here.
  messages.push(Object.freeze({id:m.id,role:m.role,content:m.content,attachments:m.attachments,citations:m.citations,research_job_id:m.research_job_id}));
 }
 if(messages.at(-1).role!=="user")fail();return Object.freeze({claimId:claim.claim,branchId:claim.branchId,model:claim.model,responseLength:claim.responseLength,utf8Bytes:bytes,messages:Object.freeze(messages)});
}
