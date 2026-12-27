// Bounded recent history; original storage is never mutated.
export const HISTORY_LIMITS=Object.freeze({economy:100,standard:200,extended:500});
export function selectRecentHistory(history,{mode="standard",maxChars=60000}={}){
 if(!Array.isArray(history)||!Object.hasOwn(HISTORY_LIMITS,mode)||!Number.isSafeInteger(maxChars)||maxChars<0)throw new Error("invalid_history_budget");
 const selected=[];let used=2;
 for(let i=history.length-1;i>=0&&selected.length<HISTORY_LIMITS[mode];i--){
  const item=history[i];
  if(!item||!["user","assistant"].includes(item.role)||typeof item.content!=="string")throw new Error("invalid_history_message");
  const clean={role:item.role,content:item.content};
  const cost=JSON.stringify(clean).length+(selected.length?1:0);
  if(used+cost>maxChars)break;
  selected.push(clean);used+=cost;
 }
 return selected.reverse();
}
