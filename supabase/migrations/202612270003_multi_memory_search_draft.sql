begin;
create function public.multi_search_memory(p_user uuid,p_chat uuid,p_branch uuid,p_participant text,p_query text,p_limit integer default 100)
returns table(id uuid,chat_id uuid,branch_id uuid,participant_id text,visibility text,content text,pinned boolean,active boolean,source_ids uuid[])
language sql stable set search_path='' as $$
 with terms as (
  select coalesce(string_agg(quote_literal(word),' | '),'') as query
  from (select distinct word from regexp_split_to_table(lower(left(p_query,12000)), '[^[:alnum:]]+') as t(word) where length(word)>=3 limit 128) t
 ), q as (select to_tsquery('simple',query) as ts from terms),
 candidates as (
  select r.* from public.multi_memory_records r cross join q
  where r.user_id=p_user and r.chat_id=p_chat and r.branch_id=p_branch and r.active
  and (r.visibility='shared' or (r.visibility='private' and r.participant_id=p_participant))
  and (r.pinned or to_tsvector('simple',r.content) @@ q.ts)
  order by r.pinned desc,ts_rank(to_tsvector('simple',r.content),q.ts) desc,r.id
  limit greatest(1,least(coalesce(p_limit,100),200))
 )
 select c.id,c.chat_id,c.branch_id,c.participant_id,c.visibility,c.content,c.pinned,c.active,
 array(select s.message_id from public.multi_memory_sources s where s.memory_id=c.id order by s.message_id)
 from candidates c;
$$;
revoke all on function public.multi_search_memory(uuid,uuid,uuid,text,text,integer) from public,anon,authenticated;
grant execute on function public.multi_search_memory(uuid,uuid,uuid,text,text,integer) to service_role;
commit;
