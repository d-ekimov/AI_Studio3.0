// Only used for server-claimed canonical messages, not the public chat validator.
export function splitVerifiedSystem(messages){
 if(!Array.isArray(messages)||!messages.length||messages.length>40)throw Error("canonical_prompt_invalid");
 let system=null,total=0;const regular=[];
 for(const m of messages){if(!m||typeof m.content!=="string"||!m.content.trim()||!["system","user","assistant"].includes(m.role))throw Error("canonical_prompt_invalid");
  const bytes=new TextEncoder().encode(m.content).length;total+=bytes;if(total>60000||bytes>12000)throw Error("canonical_prompt_invalid");
  if(m.role==="system"){if(system||regular.length||bytes>6000||!Array.isArray(m.attachments)||m.attachments.length||!Array.isArray(m.citations)||m.citations.length||m.research_job_id!==null||typeof m.id!=="string")throw Error("canonical_system_invalid");system=Object.freeze({role:"system",content:m.content});}
  else regular.push(m);
 }
 if(!regular.length||regular.at(-1).role!=="user")throw Error("canonical_prompt_invalid");return Object.freeze({system,regular});
}
