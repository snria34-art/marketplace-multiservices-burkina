begin;
select plan(4);
select is((public.get_app_status() ->> 'min_android_build')::integer, 0,
  'no Android version is blocked by default');
select ok(has_function_privilege('anon', 'public.get_app_status()', 'EXECUTE'),
  'everyone can read the app status');
select ok(not has_function_privilege('anon', 'public.owner_set_app_status(boolean,boolean,text,integer)', 'EXECUTE'),
  'visitors cannot change the minimum Android version');
select ok(position('private.is_owner()' in pg_get_functiondef('public.owner_set_app_status(boolean,boolean,text,integer)'::regprocedure)) > 0,
  'only the owner sets the minimum Android version');
select * from finish();
rollback;
