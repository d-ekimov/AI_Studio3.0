// Minimal provider-reported usage. No prices, currency conversion, estimates of
// token counts from content, raw provider metadata, or untrusted keys.
const count = n => Number.isSafeInteger(n) && n >= 0;
const credit = n => typeof n === "number" && Number.isFinite(n) && n >= 0 && n <= Number.MAX_SAFE_INTEGER;
const object = value => value !== null && typeof value === "object" && !Array.isArray(value);
const own = (value,key) => object(value) && Object.hasOwn(value,key);
export function tokenReceipt(model,stage,usage) {
 const tokens={};
 for(const name of ["prompt_tokens","completion_tokens","total_tokens"]){
  if(own(usage,name)&&count(usage[name]))tokens[name]=usage[name];
 }
 const pair=Object.hasOwn(tokens,"prompt_tokens")&&Object.hasOwn(tokens,"completion_tokens");
 const validTotal=!own(usage,"total_tokens") || (Object.hasOwn(tokens,"total_tokens")&&pair&&
   Number.isSafeInteger(tokens.prompt_tokens+tokens.completion_tokens)&&tokens.total_tokens===tokens.prompt_tokens+tokens.completion_tokens);
 // Two reported counters are the minimum; total is optional, never synthesized.
 const reported=pair&&Number.isSafeInteger(tokens.prompt_tokens+tokens.completion_tokens)&&validTotal;
 return {version:1,provider:"genapi",model,stage,unit:"tokens",status:reported?"reported":"unknown",
  reconciliation_required:!reported,tokens};
}
export function tavilyReceipt(stage,reserved,usage) {
 if(!Number.isSafeInteger(reserved)||reserved<0||reserved>2)throw new Error("Некорректный резерв поиска.");
 const reported=own(usage,"credits")&&credit(usage.credits);
 const actual=reported?usage.credits:null;
 return {version:1,provider:"tavily",stage,unit:"credits",status:reported?"reported":"unknown",
  reconciliation_required:!reported||actual>reserved,reported_credits:actual,reserved_credits:reserved,
  accounting_credits:reported?actual:reserved,accounting_basis:reported?"reported":"reservation_fallback"};
}
// The existing answer+verification row used these two keys. Preserve the keys,
// reduce their contents to validated counters, and add canonical stage receipts.
// Missing/not-started stage remains null, not an unexplained zero token charge.
export function answerUsage(answer,verification) {
 const counts=receipt=>receipt&&Object.keys(receipt.tokens).length?receipt.tokens:null;
 return {answer:counts(answer),verification:counts(verification),receipts:{answer:answer??null,verification:verification??null}};
}
