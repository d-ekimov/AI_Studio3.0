import {spawn} from "node:child_process";import assert from "node:assert/strict";
const sql=args=>spawn("psql",["-h","127.0.0.1","-U","postgres","-d","ravdic_gallery_fixture","-v","ON_ERROR_STOP=1","-At","-c",args],{env:{...process.env,PGPASSWORD:"local_fixture_only"}});
const capture=child=>new Promise((resolve,reject)=>{let out="",err="";child.stdout.on("data",x=>out+=x);child.stderr.on("data",x=>err+=x);child.on("error",reject);child.on("close",code=>resolve({code,out,err}));});
const task="'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa5'",owner="'11111111-1111-4111-8111-111111111111'";
const importer=sql("BEGIN; SELECT id FROM public.media_generation_tasks WHERE user_id="+owner+" AND id="+task+" FOR UPDATE; INSERT INTO ravdic_media_gallery_private.assets(user_id,task_id,result_index,kind,source_hash,state,import_inflight) VALUES("+owner+","+task+",0,'image',repeat('a',64),'fetching',true); SELECT pg_sleep(1); COMMIT;");
const first=capture(importer);await new Promise(r=>setTimeout(r,300));const archive=await capture(sql("SELECT public.media_task_archive("+owner+","+task+");"));assert.equal((await first).code,0);assert.notEqual(archive.code,0);assert.match(archive.err,/gallery_cleanup_required/);
const check=await capture(sql("SELECT archived FROM public.media_generation_tasks WHERE id="+task));assert.equal(check.out.trim(),"f");
console.log("GALLERY_ARCHIVE_RACE_PASS task lock serializes live gallery import and archive");
