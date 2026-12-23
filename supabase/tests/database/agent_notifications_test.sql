-- Agent « Sentinelle technique » : seuls les échecs récents comptent.
begin;
select plan(2);

select ok(
  position('48 hours' in pg_get_functiondef('private.agent_eval(text)'::regprocedure)) > 0,
  'la règle des notifications regarde les 48 dernières heures');

select ok(
  (private.agent_eval('SENTINELLE')->>'status') in ('OK', 'ALERT'),
  'l''agent répond toujours');

select * from finish();
rollback;
