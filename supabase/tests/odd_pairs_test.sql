-- =====================================================================
-- Tests for an odd number of players in pairs rounds.
-- Run against a database with the migrations applied (see README).
-- Every check prints PASS or raises an error.
-- =====================================================================
\set ON_ERROR_STOP 1
set client_min_messages = warning;

-- Test helpers (owned by postgres, callable by app users)
drop schema if exists tests cascade;
create schema tests;
create or replace function tests.expect_ok(label text, stmt text) returns void
language plpgsql as $$
begin
  execute stmt;
  raise warning 'PASS  %', label;
exception when others then
  raise exception 'FAIL  % (unexpected error: %)', label, sqlerrm;
end $$;

create or replace function tests.expect_fail(label text, stmt text) returns void
language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    raise warning 'PASS  % (blocked: %)', label, sqlerrm;
    return;
  end;
  raise exception 'FAIL  % (statement was allowed)', label;
end $$;

create or replace function tests.expect_count(label text, stmt text, expected int) returns void
language plpgsql as $$
declare n int;
begin
  execute 'select count(*) from (' || stmt || ') x' into n;
  if n = expected then
    raise warning 'PASS  % (% rows)', label, n;
  else
    raise exception 'FAIL  % (expected %, got %)', label, expected, n;
  end if;
end $$;

grant usage on schema tests to authenticated, anon;

create or replace function tests.expect_value(label text, stmt text, expected text) returns void
language plpgsql as $$
declare v text;
begin
  execute stmt into v;
  if v is not distinct from expected then
    raise warning 'PASS  % (%)', label, v;
  else
    raise exception 'FAIL  % (expected %, got %)', label, expected, v;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Test data: Pair 01 is admin, Pair 02-12 members. Round G: Greensome
-- tomorrow, sign-up closed. 9 signed up = odd.
-- ---------------------------------------------------------------------
insert into auth.users (id, email)
  select ('11111111-0000-0000-0000-0000000007' || lpad(i::text, 2, '0'))::uuid, 'p' || i || '@example.com'
  from generate_series(1, 12) i;
insert into members (id, user_id, full_name, is_admin, active)
  select ('00000000-0000-0000-0000-0000000007' || lpad(i::text, 2, '0'))::uuid,
         ('11111111-0000-0000-0000-0000000007' || lpad(i::text, 2, '0'))::uuid,
         'Pair ' || lpad(i::text, 2, '0'), i = 1, true
  from generate_series(1, 12) i;
update app_settings set timezone = 'UTC', reminders_mode = 'all' where id;
update seasons set is_current = false where is_current;
insert into seasons (id, year, is_current) values ('22222222-0000-0000-0000-000000000097', 2097, true);
insert into rounds (id, season_id, play_date, holes, format_id, start_time, signup_closes_at)
  select '33333333-0000-0000-0000-000000000701', '22222222-0000-0000-0000-000000000097',
         (now() at time zone 'UTC')::date + 1, 9, f.id, '14:00', now() - interval '1 hour'
    from game_formats f where f.name_en = 'Greensome';
-- Pair 02..10 sign up one minute apart: Pair 10 is the last
insert into signups (round_id, member_id, attending, created_at)
  select '33333333-0000-0000-0000-000000000701', ('00000000-0000-0000-0000-0000000007' || lpad(i::text, 2, '0'))::uuid, true,
         now() - make_interval(mins => 100 - i)
    from generate_series(2, 10) i;
update signups set attending_since = created_at where round_id = '33333333-0000-0000-0000-000000000701';

create temp table k as select job_key as key from app_private;
grant select on k to anon, authenticated;

select tests.expect_value('sizes: pairs 7, 9, 11, 13 players',
  $q$select array_to_string(startlist_group_sizes(7, true), ',') || ' ' || array_to_string(startlist_group_sizes(9, true), ',')
         || ' ' || array_to_string(startlist_group_sizes(11, true), ',') || ' ' || array_to_string(startlist_group_sizes(13, true), ',')$q$,
  '3,4 2,3,4 3,4,4 2,3,4,4');
select tests.expect_value('sizes: individual formats unchanged (9 = 3,3,3)',
  $q$select array_to_string(startlist_group_sizes(9, false), ',')$q$, '3,3,3');

-- ---------------------------------------------------------------------
-- Volunteer
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000705';
select tests.expect_ok('volunteer: Pair 05 can sit out', $q$select set_can_sit_out('33333333-0000-0000-0000-000000000701', true)$q$);
select tests.expect_fail('volunteer: member cannot see the candidate', $q$select * from sit_out_candidate('33333333-0000-0000-0000-000000000701')$q$);
select tests.expect_fail('volunteer: member cannot take others out', $q$select sit_out('33333333-0000-0000-0000-000000000701', '00000000-0000-0000-0000-000000000702')$q$);
select tests.expect_fail('volunteer: member cannot ask for players', $q$select request_player('33333333-0000-0000-0000-000000000701')$q$);
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000711';
select tests.expect_fail('volunteer: only when signed up', $q$select set_can_sit_out('33333333-0000-0000-0000-000000000701', true)$q$);
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000701';
select tests.expect_value('candidate: the volunteer first',
  $q$select full_name || ' ' || volunteer from sit_out_candidate('33333333-0000-0000-0000-000000000701')$q$, 'Pair 05 true');
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000705';
select tests.expect_ok('volunteer: Pair 05 changes their mind', $q$select set_can_sit_out('33333333-0000-0000-0000-000000000701', false)$q$);
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000701';
select tests.expect_value('candidate: otherwise the last to sign up',
  $q$select full_name || ' ' || volunteer from sit_out_candidate('33333333-0000-0000-0000-000000000701')$q$, 'Pair 10 false');

-- ---------------------------------------------------------------------
-- Ask for one more player
-- ---------------------------------------------------------------------
select tests.expect_value('draw: 9 in pairs = 2,3,4',
  $q$select draw_startlist('33333333-0000-0000-0000-000000000701')::text$q$, '9');
select tests.expect_ok('admin: ask for one more player', $q$select request_player('33333333-0000-0000-0000-000000000701')$q$);
commit;
select tests.expect_value('jobs: "need a player" to the 3 who are not playing',
  $q$select string_agg(full_name, ',' order by full_name) from jobs_due((select key from k)) where kind = 'need_player'$q$,
  'Pair 01,Pair 11,Pair 12');

-- Pair 11 signs up late -> even, no more requests
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000711';
select tests.expect_ok('late sign-up: Pair 11 joins', $q$select late_signup('33333333-0000-0000-0000-000000000701')$q$);
commit;
select tests.expect_count('jobs: even again - no more "need a player"',
  $q$select * from jobs_due((select key from k)) where kind = 'need_player'$q$, 0);
select tests.expect_value('pairs: 10 players and no lone player any more',
  $q$select count(*)::text || ' ' || (select count(*) from (select group_no, team from startlist where round_id = '33333333-0000-0000-0000-000000000701' group by 1, 2 having count(*) = 1) x)
       from startlist where round_id = '33333333-0000-0000-0000-000000000701'$q$, '10 0');

-- ---------------------------------------------------------------------
-- Pair 03 cancels late -> odd again; nobody comes -> the last one sits out
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000703';
select tests.expect_ok('late cancel: Pair 03', $q$select late_cancel('33333333-0000-0000-0000-000000000701')$q$);
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000701';
select tests.expect_value('candidate: the late sign-up is now the last one',
  $q$select full_name from sit_out_candidate('33333333-0000-0000-0000-000000000701')$q$, 'Pair 11');
select tests.expect_ok('admin: Pair 11 sits out', $q$select sit_out('33333333-0000-0000-0000-000000000701', '00000000-0000-0000-0000-000000000711')$q$);
select tests.expect_value('sit out: 8 players = 4,4, everyone in a pair',
  $q$select (select string_agg(c::text, ',' order by g) from (select group_no g, count(*) c from startlist where round_id = '33333333-0000-0000-0000-000000000701' group by 1) x)
       || ' ' || (select count(*) from (select group_no, team from startlist where round_id = '33333333-0000-0000-0000-000000000701' group by 1, 2 having count(*) <> 2) y)$q$,
  '4,4 0');
commit;
select tests.expect_value('sit out: marked, not attending',
  $q$select attending::text || ' ' || sat_out::text from signups where round_id = '33333333-0000-0000-0000-000000000701' and member_id = '00000000-0000-0000-0000-000000000711'$q$, 'false true');
select tests.expect_value('jobs: Pair 11 is told they sit out',
  $q$select full_name from jobs_due((select key from k)) where kind = 'sat_out'$q$, 'Pair 11');
select tests.expect_count('jobs: no Swish reminder for those who are out',
  $q$select * from jobs_due((select key from k)) where kind = 'swish' and full_name in ('Pair 11', 'Pair 03')$q$, 0);
select tests.expect_value('round_results: 8 x fee is expected (no fee for the two who are out)',
  $q$select (players = 8 and expected = 8 * fee)::text from round_results_core('22222222-0000-0000-0000-000000000097')$q$, 'true');

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000711';
update signups set sat_out = false, cancelled_late = true where round_id = '33333333-0000-0000-0000-000000000701' and member_id = '00000000-0000-0000-0000-000000000711';
commit;
select tests.expect_value('member: cannot change "sat out" or "cancelled late" themselves',
  $q$select sat_out::text || ' ' || cancelled_late::text from signups where round_id = '33333333-0000-0000-0000-000000000701' and member_id = '00000000-0000-0000-0000-000000000711'$q$, 'true false');
