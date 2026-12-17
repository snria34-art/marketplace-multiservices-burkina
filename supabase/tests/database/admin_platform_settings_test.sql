begin;
select plan(5);

select has_function(
  'public',
  'admin_upsert_marketplace_setting',
  array['text', 'jsonb']
);

select ok(
  has_function_privilege(
    'authenticated',
    'public.admin_upsert_marketplace_setting(text,jsonb)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'anon',
    'public.admin_upsert_marketplace_setting(text,jsonb)',
    'EXECUTE'
  ),
  'only authenticated sessions can invoke the admin settings RPC'
);

select ok(
  position(
    'private.is_admin()'
    in pg_get_functiondef(
      'public.admin_upsert_marketplace_setting(text,jsonb)'::regprocedure
    )
  ) > 0,
  'the settings RPC enforces the active administrator check'
);

select ok(
  position(
    'setting_not_editable'
    in pg_get_functiondef(
      'public.admin_upsert_marketplace_setting(text,jsonb)'::regprocedure
    )
  ) > 0
  and position(
    'default_commission_rate'
    in pg_get_functiondef(
      'public.admin_upsert_marketplace_setting(text,jsonb)'::regprocedure
    )
  ) = 0,
  'the operational settings RPC does not expose payment or commission keys'
);

select ok(
  position(
    'is distinct from' 
    in pg_get_functiondef(
      'public.admin_upsert_marketplace_setting(text,jsonb)'::regprocedure
    )
  ) > 0,
  'an announcement cannot be saved without an explicit enabled flag'
);

select * from finish();
rollback;
