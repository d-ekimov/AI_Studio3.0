import {execFileSync} from 'node:child_process';
const git=(...args)=>execFileSync('git',args,{encoding:'utf8'}).trim();
const base='2907cfb8b0122e545883a588061440f7b12a597d';
const delta=git('diff','--name-only',base,'HEAD','--','supabase/migrations/');
if(delta)throw Error('Release candidate contains an unapproved migration delta: '+delta);
const archived=[
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270001_multi_memory_draft.sql",
    "blob": "9ab3af896f7f126f8d404b769e3a2c893e04249f"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270002_multi_rounds_draft.sql",
    "blob": "f821b9231deb35ec139929f427ca96e1e3b07dae"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270003_multi_memory_search_draft.sql",
    "blob": "0542b134063bf39e317254a76644f4e793d1085f"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270004_multi_owner_create_draft.sql",
    "blob": "80c72322879f51bc68ae65a576f67ddfffe3eedc"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270005_multi_owner_history_draft.sql",
    "blob": "7f3e2015e7dad3ba1f70f2d7e84b8bdcc27a3d39"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270006_multi_archive_retrieval_draft.sql",
    "blob": "3a809b995004460558aadd30dc86b3223bbc50fc"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270007_multi_restore_draft.sql",
    "blob": "cf3d6b288b6ba38ccb78aa7398e7aa75bb22e635"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270008_multi_restore_settings_draft.sql",
    "blob": "1b7f05354d4b591887796ca91c9baba41b965c05"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270050_media_generation_tasks.sql",
    "blob": "7c0e3a92cb9dce84048fd35b14e3304b628159bc"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/202612270051_media_shared_budget.sql",
    "blob": "fb9c761c9cac111aa3d22ad6713421795037f549"
  },
  {
    "path": "supabase/drafts/archived-migration-fixtures/20261228190113_ravdic_closed_private_gallery_v1.sql",
    "blob": "4c8c1864dbb9e613245c26673ecbc5f750da5aba"
  }
];
for(const x of archived){if(git('rev-parse','HEAD:'+x.path)!==x.blob)throw Error('Historical fixture changed: '+x.path);}
console.log('RELEASE_MIGRATION_DIRECTORY_IDENTICAL_TO_ACCEPTED_MAIN_PASS',JSON.stringify({archived:archived.length,base}));
