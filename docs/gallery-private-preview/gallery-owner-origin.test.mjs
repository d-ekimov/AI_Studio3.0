import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createGalleryHandler} from '../../supabase/functions/_shared/gallery-service.mjs';
const origin='https://d-ekimov.github.io';
const handler=createGalleryHandler({enabled:true,readOnly:true,baseUrl:'https://fixture.supabase.co',publishableKey:'fixture-anon',serviceRoleKey:'fixture-service',allowedOrigin:origin,fetcher:async()=>{throw new Error('No auth or network expected')},sourceFetch:async()=>{throw new Error('No source expected')}});
test('exact origin, private headers, foreign origins denied, unauthenticated calls denied',async()=>{
 const req=(method,origin)=>new Request('https://example.invalid/functions/v1/gallery',{method,headers:origin?{origin}:{}});
 const good=await handler(req('OPTIONS',origin));assert.equal(good.status,204);assert.equal(good.headers.get('access-control-allow-origin'),origin);assert.equal(good.headers.get('vary'),'Origin');assert.match(good.headers.get('access-control-expose-headers'),/content-encoding/);assert.equal(good.headers.get('cache-control'),'private, no-store');
 for(const bad of ['https://evil.example','https://d-ekimov.github.io.evil.example','null','http://d-ekimov.github.io']){const r=await handler(req('OPTIONS',bad));assert.equal(r.status,403);assert.equal(r.headers.get('access-control-allow-origin'),null);}
 const anon=await handler(req('POST',origin));assert.equal(anon.status,401);assert.equal(anon.headers.get('access-control-allow-origin'),origin);
 const entry=readFileSync(new URL('../../supabase/functions/ai-studio-gallery-preview/index.ts',import.meta.url),'utf8');assert.match(entry,/enabled: true/);assert.match(entry,/readOnly: true/);assert.ok(entry.includes("allowedOrigin: 'https://d-ekimov.github.io'"));
});
