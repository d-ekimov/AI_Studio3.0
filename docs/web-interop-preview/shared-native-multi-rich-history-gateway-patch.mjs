// Apply after native cleanup, with explicit rich restore action and proof of included historical messages.
export function patchNativeMultiRichHistoryGateway(source){
 const once=(s,o,n)=>{if(s.split(o).length!==2)throw Error("native_rich_history_gateway_source_mismatch");return s.replace(o,()=>n);};
 if(!source.includes('if(body.action==="multi-cleanup-run")')||source.includes('if(body.action==="multi-restore-rich")'))throw Error("native_rich_history_gateway_source_mismatch");
 const a='        if(body.action==="multi-restore"){';
 let r=once(source,a,`        if(body.action==="multi-restore-rich"){
          if(body.clientControlsVersion!==1||body.richHistoryVersion!==1||Object.keys(body).some(k=>!["action","clientControlsVersion","richHistoryVersion","chatId","branchId","before"].includes(k))||!uuid(body.chatId)||!uuid(body.branchId)||(body.before!=null&&(!Number.isSafeInteger(body.before)||body.before<0))||typeof multiRuntime.restoreRichMessages!=="function")throw new GatewayError(400,"Некорректный запрос истории.");
          return json(200,await multiRuntime.restoreRichMessages({userId:user.id,chatId:body.chatId,branchId:body.branchId,before:body.before??null}));
        }
`+a);
 return once(r,'prove:args=>multiRuntime.proveAttachment({...args,session:session.session,aal:session.aal}),supabaseUrl','prove:args=>multiRuntime.proveAttachment({...args,session:session.session,aal:session.aal}),proveHistorical:args=>multiRuntime.proveHistoricalAttachment({...args,session:session.session,aal:session.aal}),supabaseUrl');
}
