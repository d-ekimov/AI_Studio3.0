begin;
create index multi_archive_lexical_idx on public.multi_memory_messages using gin(to_tsvector('simple',content));
create function public.multi_search_archive(p_user uuid,p_chat uuid,p_branch uuid,p_query text,p_limit integer)
returns table(id uuid,content text,participant_id text,role text)
language sql stable set search_path='' as $$
 with words as (
 select distinct w from regexp_split_to_table(lower(left(p_query,12000)),'[^[:alnum:]]+') w where length(w)>=3 limit 64
 ), q as (
 select to_tsquery('simple',string_agg(quote_literal(w),' | ')) query from words
 )
 select m.id,m.content,m.participant_id,m.role
 from public.multi_memory_messages m cross join q
 where m.user_id=p_user and m.chat_id=p_chat and m.branch_id=p_branch
 and to_tsvector('simple',m.content) @@ q.query
 order by ts_rank(to_tsvector('simple',m.content),q.query) desc,m.sequence_no desc
 limit greatest(0,least(p_limit,100));
$$;
revoke all on function public.multi_search_archive(uuid,uuid,uuid,text,integer) from public,anon,authenticated;
grant execute on function public.multi_search_archive(uuid,uuid,uuid,text,integer) to service_role;
commit;
