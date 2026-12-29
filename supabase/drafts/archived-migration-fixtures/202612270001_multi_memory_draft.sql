-- Staging draft: review and test before applying. Server-only access.
begin;
create table public.multi_memory_chats (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(),
 unique(id,user_id)
);
create table public.multi_memory_branches (
 id uuid primary key default gen_random_uuid(),
 chat_id uuid not null,
 user_id uuid not null,
 foreign key(chat_id,user_id) references public.multi_memory_chats(id,user_id) on delete cascade,
 unique(id,chat_id,user_id)
);
create table public.multi_memory_messages (
 id uuid primary key default gen_random_uuid(),
 branch_id uuid not null,
 chat_id uuid not null,
 user_id uuid not null,
 sequence_no bigint not null check(sequence_no>=0),
 role text not null check(role in ('user','assistant')),
 participant_id text,
 content text not null,
 created_at timestamptz not null default now(),
 foreign key(branch_id,chat_id,user_id) references public.multi_memory_branches(id,chat_id,user_id) on delete cascade,
 unique(branch_id,sequence_no),
 unique(id,branch_id,chat_id,user_id)
);
create table public.multi_memory_records (
 id uuid primary key default gen_random_uuid(),
 branch_id uuid not null,
 chat_id uuid not null,
 user_id uuid not null,
 participant_id text,
 visibility text not null check(visibility in ('shared','private')),
 content text not null check(length(content) between 1 and 12000),
 pinned boolean not null default false,
 active boolean not null default true,
 created_at timestamptz not null default now(),
 check(visibility='shared' or participant_id is not null),
 foreign key(branch_id,chat_id,user_id) references public.multi_memory_branches(id,chat_id,user_id) on delete cascade,
 unique(id,branch_id,chat_id,user_id)
);
create table public.multi_memory_sources (
 memory_id uuid not null,
 message_id uuid not null,
 branch_id uuid not null,
 chat_id uuid not null,
 user_id uuid not null,
 primary key(memory_id,message_id),
 foreign key(memory_id,branch_id,chat_id,user_id) references public.multi_memory_records(id,branch_id,chat_id,user_id) on delete cascade,
 foreign key(message_id,branch_id,chat_id,user_id) references public.multi_memory_messages(id,branch_id,chat_id,user_id) on delete cascade
);
create index multi_memory_scope_idx on public.multi_memory_records(user_id,chat_id,branch_id,visibility,participant_id) where active;
create index multi_memory_lexical_idx on public.multi_memory_records using gin(to_tsvector('simple',content)) where active;
alter table public.multi_memory_chats enable row level security;
alter table public.multi_memory_branches enable row level security;
alter table public.multi_memory_messages enable row level security;
alter table public.multi_memory_records enable row level security;
alter table public.multi_memory_sources enable row level security;
revoke all on public.multi_memory_chats,public.multi_memory_branches,public.multi_memory_messages,public.multi_memory_records,public.multi_memory_sources from public,anon,authenticated;
grant select,insert,update,delete on public.multi_memory_chats,public.multi_memory_branches,public.multi_memory_messages,public.multi_memory_records,public.multi_memory_sources to service_role;
commit;
