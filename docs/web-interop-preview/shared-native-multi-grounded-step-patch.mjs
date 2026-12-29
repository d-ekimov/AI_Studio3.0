// Apply after native research binding patch; derive persisted answers from exact native research receipts.
const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_grounded_source_mismatch");return s.replace(o,()=>n);};
export function patchNativeGroundedClaim(source){
 const a="if j.native_multi_round_id is not null then raise exception 'Native research answer requires exact attempt';end if;";
 return once(source,a,"if j.native_multi_round_id is not null and not ravdic_shared_route_private.native_multi_answer_authorized(j.id,p_request,p_model) then raise exception 'Native research answer requires exact attempt';end if;");
}
export function patchNativeMultiGroundedStep(source){
 let s=once(source,"declare r public.multi_rounds%rowtype; i int; n int;","declare r public.multi_rounds%rowtype; recovered public.multi_rounds%rowtype; i int; n int;");
 s=once(s," if p_action='status' then\n  -- Replay only local persistence from the durable received payload, never the provider.",` if p_action='status' then
  IF r.plan?'researchMode' AND r.attempt_id IS NOT NULL AND ((r.status='claimed' AND st='sent') OR (r.status='settlement_unknown' AND st='unknown')) AND ravdic_shared_route_private.native_multi_grounded_receipt(p_user,r.id,curr->>'modelId',r.attempt_id) IS NOT NULL THEN
   SELECT * INTO recovered FROM public.multi_041_step(p_round,p_user,'receive',r.attempt_id,'{}'::jsonb) LIMIT 1;
   IF recovered.id IS NOT NULL THEN RETURN QUERY SELECT * FROM public.multi_041_step(p_round,p_user,'finish',r.attempt_id,'{}'::jsonb);RETURN;END IF;
  END IF;
  -- Replay only local persistence from the durable received payload, never the provider.`);
 const recv=` elsif p_action='receive' then
  if r.status<>'claimed' or r.attempt_id is distinct from p_attempt or st<>'sent' or i>=n
   or p_result->>'modelId' is distinct from curr->>'modelId' or coalesce(length(p_result->>'text'),0) not between 1 and 100000 then return;end if;
  update public.multi_041_attempts set status='received',provider_ref=v_provider_ref,http_status=http_code,reported_model=v_reported_model,response=p_result where id=p_attempt and status='sent';
  if not found then return;end if;`;
 s=once(s,recv,` elsif p_action='receive' then
  IF r.plan?'researchMode' THEN
   IF r.attempt_id IS DISTINCT FROM p_attempt OR i>=n OR NOT ((r.status='claimed' AND st='sent') OR (r.status='settlement_unknown' AND st='unknown')) THEN RETURN;END IF;
   p_result:=ravdic_shared_route_private.native_multi_grounded_receipt(p_user,r.id,curr->>'modelId',p_attempt);
   IF p_result IS NULL THEN RETURN;END IF;v_provider_ref:=NULL;http_code:=NULL;v_reported_model:=NULL;
  ELSE
   if r.status<>'claimed' or r.attempt_id is distinct from p_attempt or st<>'sent' or i>=n
   or p_result->>'modelId' is distinct from curr->>'modelId' or coalesce(length(p_result->>'text'),0) not between 1 and 100000 then return;end if;
  END IF;
  update public.multi_041_attempts set status='received',provider_ref=v_provider_ref,http_status=http_code,reported_model=v_reported_model,response=p_result,reason=CASE WHEN status='unknown' THEN 'reconciled_exact_receipt' ELSE reason END where id=p_attempt and (status='sent' OR (r.plan?'researchMode' AND status='unknown'));
  if not found then return;end if;
  IF r.plan?'researchMode' THEN r.status:='claimed';r.reason:=NULL;END IF;`);
 s=once(s,"r.steps:=jsonb_set(r.steps,array[i::text],curr||jsonb_build_object('status','received','receivedAt',now_at,'providerRef',v_provider_ref,'reportedModel',v_reported_model));","r.steps:=jsonb_set(r.steps,array[i::text],(CASE WHEN r.plan?'researchMode' THEN curr-'reason'-'finishedAt' ELSE curr END)||jsonb_build_object('status','received','receivedAt',now_at,'providerRef',v_provider_ref,'reportedModel',v_reported_model));");
 const ins=`insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,participant_id,content,round_id,speaker,avatar)
  values(r.branch_id,r.chat_id,r.user_id,next_seq,'assistant',curr->>'modelId',p_result->>'text',r.id,r.plan->'participants'->i->>'name',r.plan->'participants'->i->>'avatar');`;
 s=once(s,ins,`insert into public.multi_memory_messages(branch_id,chat_id,user_id,sequence_no,role,participant_id,content,round_id,speaker,avatar,research_job_id,citations)
  values(r.branch_id,r.chat_id,r.user_id,next_seq,'assistant',curr->>'modelId',p_result->>'text',r.id,r.plan->'participants'->i->>'name',r.plan->'participants'->i->>'avatar',CASE WHEN r.plan?'researchMode' THEN (p_result->>'researchId')::uuid ELSE NULL END,CASE WHEN r.plan?'researchMode' THEN p_result->'citations' ELSE '[]'::jsonb END);`);
 s=once(s," elsif p_action in ('skip','reconcile') then\n  if i>=n","
 elsif p_action in ('skip','reconcile') then\n  IF p_action='reconcile' AND r.plan?'researchMode' AND r.status='settlement_unknown' AND st='unknown' AND ravdic_shared_route_private.native_multi_grounded_receipt(p_user,r.id,curr->>'modelId',r.attempt_id) IS NOT NULL THEN RETURN QUERY SELECT * FROM public.multi_041_step(p_round,p_user,'status',NULL,'{}'::jsonb);RETURN;END IF;\n  if i>=n");
 return s;
}
export function patchNativeGroundedChat(source){
 let s=once(source,"export async function groundedChat({body,user,env,fetcher,provider,messages}) {","export async function groundedChat({body,user,env,fetcher,provider,messages,claimReceipt,maxOutputTokens=4096}) {");
 s=once(s,'const receipt=await store.rpc("research_answer_claim",{p_job:job.id,p_request:body.answerRequestId,p_model:body.model});','const receipt=typeof claimReceipt==="function"?await claimReceipt({job,model:body.model,requestId:body.answerRequestId}):await store.rpc("research_answer_claim",{p_job:job.id,p_request:body.answerRequestId,p_model:body.model});');
 s=once(s,'max_tokens:4096,stream:false});\n  diagnostic=describe(result,"draft");','max_tokens:Math.min(4096,Math.max(1,Number.isSafeInteger(maxOutputTokens)?maxOutputTokens:4096)),stream:false});\n  diagnostic=describe(result,"draft");');
 return s;
}
