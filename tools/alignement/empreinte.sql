-- Empreinte du schéma (lecture seule) : une ligne par objet, avec un hachage
-- de sa définition. Même requête sur la base en ligne et sur une base
-- refaite depuis le dépôt : les lignes qui diffèrent sont l'écart.
with ext as (
  select objid from pg_depend where deptype = 'e'
), sch as (
  select oid, nspname from pg_namespace where nspname in ('public', 'private')
)
select kind || E'\t' || name || E'\t' || h from (
  select 'function' as kind, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as name,
         md5(pg_get_functiondef(p.oid)) as h
  from pg_proc p join sch n on n.oid = p.pronamespace
  where p.oid not in (select objid from ext) and p.prokind in ('f', 'p')
  union all
  select 'function_norm', n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
         md5(lower(regexp_replace(regexp_replace(pg_get_functiondef(p.oid), '--[^\n]*', '', 'g'), '\s+', '', 'g')))
  from pg_proc p join sch n on n.oid = p.pronamespace
  where p.oid not in (select objid from ext) and p.prokind in ('f', 'p')
  union all
  select 'function_acl', n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
         concat_ws(',', 'anon=' || has_function_privilege('anon', p.oid, 'EXECUTE'),
                        'auth=' || has_function_privilege('authenticated', p.oid, 'EXECUTE'))
  from pg_proc p join sch n on n.oid = p.pronamespace
  where p.oid not in (select objid from ext) and p.prokind in ('f', 'p')
  union all
  select 'table', n.nspname || '.' || c.relname || ':' || c.relkind::text,
         md5(coalesce((select string_agg(a.attname || ' ' || format_type(a.atttypid, a.atttypmod) || case when a.attnotnull then ' nn' else '' end
                                         || coalesce(' d=' || pg_get_expr(d.adbin, d.adrelid), ''), ', ' order by a.attname)
                       from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                       where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped), '')
             || ' rls=' || c.relrowsecurity)
  from pg_class c join sch n on n.oid = c.relnamespace
  where c.relkind in ('r', 'p') and c.oid not in (select objid from ext)
  union all
  select 'table_acl', n.nspname || '.' || c.relname,
         concat_ws(',', 'anon=' || coalesce((select string_agg(pr, '') from unnest(array['SELECT','INSERT','UPDATE','DELETE']) pr where has_table_privilege('anon', c.oid, pr)), ''),
                        'auth=' || coalesce((select string_agg(pr, '') from unnest(array['SELECT','INSERT','UPDATE','DELETE']) pr where has_table_privilege('authenticated', c.oid, pr)), ''))
  from pg_class c join sch n on n.oid = c.relnamespace
  where c.relkind in ('r', 'p', 'v', 'm') and c.oid not in (select objid from ext)
  union all
  select 'column_acl', n.nspname || '.' || c.relname || '.' || a.attname,
         concat_ws(',', 'anon=' || coalesce((select string_agg(pr, '') from unnest(array['SELECT','INSERT','UPDATE']) pr where has_column_privilege('anon', c.oid, a.attnum, pr) and not has_table_privilege('anon', c.oid, pr)), ''),
                        'auth=' || coalesce((select string_agg(pr, '') from unnest(array['SELECT','INSERT','UPDATE']) pr where has_column_privilege('authenticated', c.oid, a.attnum, pr) and not has_table_privilege('authenticated', c.oid, pr)), ''))
  from pg_class c join sch n on n.oid = c.relnamespace join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
  where c.relkind in ('r', 'p', 'v', 'm') and c.oid not in (select objid from ext)
  union all
  select 'view', n.nspname || '.' || c.relname, md5(pg_get_viewdef(c.oid))
  from pg_class c join sch n on n.oid = c.relnamespace
  where c.relkind in ('v', 'm') and c.oid not in (select objid from ext)
  union all
  select 'index', n.nspname || '.' || c.relname, md5(regexp_replace(pg_get_indexdef(c.oid), ' INDEX \S+ ON ', ' INDEX ON '))
  from pg_class c join sch n on n.oid = c.relnamespace
  where c.relkind = 'i' and c.oid not in (select objid from ext)
  union all
  select 'constraint', n.nspname || '.' || t.relname || '.' || co.conname, md5(pg_get_constraintdef(co.oid))
  from pg_constraint co join pg_class t on t.oid = co.conrelid join sch n on n.oid = t.relnamespace
  where t.oid not in (select objid from ext)
  union all
  select 'policy', po.schemaname || '.' || po.tablename || '.' || po.policyname,
         md5(concat_ws('|', po.permissive, po.cmd, po.roles::text, po.qual, po.with_check))
  from pg_policies po where po.schemaname in ('public', 'private', 'storage')
  union all
  select 'trigger', n.nspname || '.' || c.relname || '.' || tg.tgname, md5(pg_get_triggerdef(tg.oid))
  from pg_trigger tg join pg_class c on c.oid = tg.tgrelid join pg_namespace n on n.oid = c.relnamespace
  where not tg.tgisinternal and n.nspname in ('public', 'private', 'storage', 'auth')
  union all
  select 'cron', j.jobname, md5(j.schedule || '|' || regexp_replace(j.command, '\s+', ' ', 'g'))
  from cron.job j
  union all
  select 'bucket', b.id, md5(concat_ws('|', b.public, b.file_size_limit, b.allowed_mime_types::text))
  from storage.buckets b
) x
order by 1;
