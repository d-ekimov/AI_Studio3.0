import test from 'node:test';
import assert from 'node:assert/strict';
import {mountOwnerPreviewPage,OWNER_PREVIEW_PAGE_ENABLED} from '../owner-preview-bootstrap.mjs';
class El{constructor(tag){this.tag=tag;this.children=[];this.textContent='';}replaceChildren(...x){this.children=x;}}
const doc={createElement:t=>new El(t)};
test('release candidate disabled; no auth or mounting',()=>{const root=new El('main');let calls=0;assert.equal(OWNER_PREVIEW_PAGE_ENABLED,false);assert.equal(mountOwnerPreviewPage(root,{}, {enabled:false,document:doc,mount:()=>calls++}),null);assert.equal(calls,0);assert.equal(root.children[0].textContent,'Закрытая версия пока выключена.');});
test('enabled page only mounts read-only account and studio owner gates and clears both',()=>{const root=new El('main');const modes=[];let cleared=0;let closed=0;
 const controller=mountOwnerPreviewPage(root,{}, {enabled:true,document:doc,mount:(_root,_client,opts)=>{modes.push(opts.mode);return {clear:()=>cleared++,close:()=>closed++};}});
 assert.deepEqual(modes,['account','studio']);controller.clear();controller.close();assert.equal(cleared,2);assert.equal(closed,2);
});
