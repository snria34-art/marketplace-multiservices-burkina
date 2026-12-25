begin;
select plan(3);
select ok(has_column_privilege('authenticated', 'public.profiles', 'group_buy_visible', 'UPDATE'),
  'a signed-in user can change their group buy visibility');
select ok(not has_column_privilege('authenticated', 'public.profiles', 'status', 'UPDATE'),
  'account status stays out of reach');
select ok(pg_get_functiondef('public.set_personal_code(text,text)'::regprocedure) like '%auth.jwt() -> ''amr''%'
          and pg_get_functiondef('public.set_personal_code(text,text)'::regprocedure) not like '%v_iat > extract%',
  'resetting the code needs a real recent sign-in, not a renewed token');
select * from finish();
rollback;
