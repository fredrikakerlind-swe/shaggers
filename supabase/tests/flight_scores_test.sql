-- =====================================================================
-- Tests for scores by flight, published results and prize facts.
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
-- Test data: 8 members (Flight 1 is admin). Season 2097.
--   Round P: Stableford, played yesterday, start list published:
--            ball 1 = Flight 2, 3, 4 · ball 2 = Flight 5, 6, 7. Flight 8 plays
--            but is not in the start list.
--   Round G: Greensome, played today, ball 1 = Flight 2+3 (A), 4+5 (B).
--   Round F: Stableford tomorrow.
--   Round U: Stableford yesterday, start list NOT published.
-- ---------------------------------------------------------------------
insert into auth.users (id, email)
  select ('11111111-0000-0000-0000-0000000005' || lpad(i::text, 2, '0'))::uuid, 'f' || i || '@example.com'
  from generate_series(1, 8) i;
insert into members (id, user_id, full_name, is_admin, active, hcp)
  select ('00000000-0000-0000-0000-0000000005' || lpad(i::text, 2, '0'))::uuid,
         ('11111111-0000-0000-0000-0000000005' || lpad(i::text, 2, '0'))::uuid,
         'Flight ' || i, i = 1, true, 10 + i
  from generate_series(1, 8) i;

update app_settings set timezone = 'UTC', reminders_mode = 'all' where id;
update seasons set is_current = false where is_current;
insert into seasons (id, year, is_current) values ('22222222-0000-0000-0000-000000000097', 2097, true);

insert into rounds (id, season_id, play_date, holes, format_id, start_time, startlist_published_at)
  select x.id::uuid, '22222222-0000-0000-0000-000000000097', (now() at time zone 'UTC')::date + x.d, 9, f.id, '14:00',
         case when x.pub then now() - interval '2 days' end
    from (values ('33333333-0000-0000-0000-000000000501', -1, 'Stableford', true),
                 ('33333333-0000-0000-0000-000000000502',  0, 'Greensome',  true),
                 ('33333333-0000-0000-0000-000000000503',  1, 'Stableford', true),
                 ('33333333-0000-0000-0000-000000000504', -1, 'Stableford', false)) x(id, d, fmt, pub)
    join game_formats f on f.name_en = x.fmt;

insert into signups (round_id, member_id, attending)
  select r.id, ('00000000-0000-0000-0000-0000000005' || lpad(i::text, 2, '0'))::uuid, true
    from rounds r, generate_series(2, 8) i
   where r.season_id = '22222222-0000-0000-0000-000000000097';

insert into startlist (round_id, member_id, group_no, position, team) values
  ('33333333-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000502', 1, 1, null),
  ('33333333-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000503', 1, 2, null),
  ('33333333-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000504', 1, 3, null),
  ('33333333-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000505', 2, 1, null),
  ('33333333-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000506', 2, 2, null),
  ('33333333-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000507', 2, 3, null),
  ('33333333-0000-0000-0000-000000000502', '00000000-0000-0000-0000-000000000502', 1, 1, 'A'),
  ('33333333-0000-0000-0000-000000000502', '00000000-0000-0000-0000-000000000503', 1, 2, 'A'),
  ('33333333-0000-0000-0000-000000000502', '00000000-0000-0000-0000-000000000504', 1, 3, 'B'),
  ('33333333-0000-0000-0000-000000000502', '00000000-0000-0000-0000-000000000505', 1, 4, 'B'),
  ('33333333-0000-0000-0000-000000000503', '00000000-0000-0000-0000-000000000502', 1, 1, null),
  ('33333333-0000-0000-0000-000000000503', '00000000-0000-0000-0000-000000000503', 1, 2, null),
  ('33333333-0000-0000-0000-000000000504', '00000000-0000-0000-0000-000000000502', 1, 1, null),
  ('33333333-0000-0000-0000-000000000504', '00000000-0000-0000-0000-000000000503', 1, 2, null);

-- Round P payments: Flight 2 marked paid before tee off, Flight 3 after, the rest not at all
insert into payments (member_id, season_id, round_id, kind, amount, marked_paid_at) values
  ('00000000-0000-0000-0000-000000000502', '22222222-0000-0000-0000-000000000097', '33333333-0000-0000-0000-000000000501', 'round', 150,
   ((now() at time zone 'UTC')::date - 1 + time '13:00') at time zone 'UTC'),
  ('00000000-0000-0000-0000-000000000503', '22222222-0000-0000-0000-000000000097', '33333333-0000-0000-0000-000000000501', 'round', 150,
   ((now() at time zone 'UTC')::date - 1 + time '16:00') at time zone 'UTC');

create temp table k as select job_key as key from app_private;
grant select on k to anon, authenticated;

-- ---------------------------------------------------------------------
-- Formats: which count as "unassisted"
-- ---------------------------------------------------------------------
select tests.expect_value('format: Stableford is unassisted', $q$select unassisted::text from game_formats where name_en = 'Stableford'$q$, 'true');
select tests.expect_value('format: Red Tees is unassisted',   $q$select unassisted::text from game_formats where name_en = 'Red Tees'$q$, 'true');
select tests.expect_value('format: String is not',            $q$select unassisted::text from game_formats where name_en = 'String'$q$, 'false');
select tests.expect_value('format: 3 Club is not',            $q$select unassisted::text from game_formats where name_en = '3 Club'$q$, 'false');
select tests.expect_value('format: Greensome is not',         $q$select unassisted::text from game_formats where name_en = 'Greensome'$q$, 'false');
select tests.expect_value('format: Better Ball is not',       $q$select unassisted::text from game_formats where name_en = 'Better Ball'$q$, 'false');

-- ---------------------------------------------------------------------
-- Logged out: nothing
-- ---------------------------------------------------------------------
begin;
set local role anon;
select tests.expect_fail('anon: cannot log flight scores',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[]')$q$);
select tests.expect_fail('anon: cannot read a flight', $q$select * from flight_scores('33333333-0000-0000-0000-000000000501')$q$);
select tests.expect_fail('anon: cannot publish results', $q$select publish_results('33333333-0000-0000-0000-000000000501')$q$);
commit;

-- ---------------------------------------------------------------------
-- Flight 3 logs the scores for ball 1 of round P
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000503';
select tests.expect_count('flight: Flight 3 sees the 3 players of the ball',
  $q$select * from flight_scores('33333333-0000-0000-0000-000000000501')$q$, 3);
select tests.expect_value('flight: the first in the ball is Flight 2',
  $q$select full_name from flight_scores('33333333-0000-0000-0000-000000000501') where first$q$, 'Flight 2');
select tests.expect_value('flight: Flight 3 logs three scores',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[
     {"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"20","hcp":"18"},
     {"member_id":"00000000-0000-0000-0000-000000000503","part":"front9","points":"18","hcp":"12,5"},
     {"member_id":"00000000-0000-0000-0000-000000000504","part":"front9","points":"15","hcp":"10"}]')::text$q$, '3');
select tests.expect_value('flight: saving the same again changes nothing',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[
     {"member_id":"00000000-0000-0000-0000-000000000504","part":"front9","points":"15","hcp":"10"}]')::text$q$, '0');
select tests.expect_value('flight: the ball now shows the scores and who logged them',
  $q$select (scores->0->>'points') || ' by ' || (scores->0->>'by') from flight_scores('33333333-0000-0000-0000-000000000501') where full_name = 'Flight 4'$q$,
  '15 by Flight 3');
select tests.expect_value('flight: comma in the handicap is read as a decimal point',
  $q$select scores->0->>'hcp' from flight_scores('33333333-0000-0000-0000-000000000501') where full_name = 'Flight 3'$q$, '12.5');
select tests.expect_fail('flight: cannot log for a player in another ball',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[{"member_id":"00000000-0000-0000-0000-000000000505","part":"front9","points":"30"}]')$q$);
select tests.expect_fail('flight: cannot log before the round is played',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000503', '[{"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"30"}]')$q$);
select tests.expect_fail('flight: start list not published - only your own score',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000504', '[{"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"30"}]')$q$);
select tests.expect_ok('flight: start list not published - your own score is fine',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000504', '[{"member_id":"00000000-0000-0000-0000-000000000503","part":"front9","points":"11"}]')$q$);
select tests.expect_fail('flight: Greensome has no individual score',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000502', '[{"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"20"}]')$q$);
select tests.expect_value('flight: Greensome team score for both teams',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000502', '[
     {"member_id":"00000000-0000-0000-0000-000000000502","part":"team","points":"23","hcp":"16"},
     {"member_id":"00000000-0000-0000-0000-000000000503","part":"team","points":"23","hcp":"12"},
     {"member_id":"00000000-0000-0000-0000-000000000504","part":"team","points":"19","hcp":"8"},
     {"member_id":"00000000-0000-0000-0000-000000000505","part":"team","points":"19","hcp":"14"}]')::text$q$, '4');
select tests.expect_fail('member: cannot see who has not Swished', $q$select * from late_payers('33333333-0000-0000-0000-000000000501')$q$);
select tests.expect_fail('member: cannot publish results', $q$select publish_results('33333333-0000-0000-0000-000000000501')$q$);
commit;

-- Flight 8 plays round P but is not in the start list: own score only
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000508';
select tests.expect_count('flight: not in the start list - no ball to show',
  $q$select * from flight_scores('33333333-0000-0000-0000-000000000501')$q$, 0);
select tests.expect_ok('flight: not in the start list - own score is fine',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[{"member_id":"00000000-0000-0000-0000-000000000508","part":"front9","points":"9"}]')$q$);
select tests.expect_fail('flight: not in the start list - nobody else',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[{"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"9"}]')$q$);
commit;

select tests.expect_value('scores: logged by Flight 3 for Flight 2',
  $q$select b.full_name from scores s join members b on b.id = s.submitted_by
      where s.round_id = '33333333-0000-0000-0000-000000000501' and s.member_id = '00000000-0000-0000-0000-000000000502'$q$, 'Flight 3');
select tests.expect_value('scores: own score is logged by yourself',
  $q$select b.full_name from scores s join members b on b.id = s.submitted_by
      where s.round_id = '33333333-0000-0000-0000-000000000501' and s.member_id = '00000000-0000-0000-0000-000000000508'$q$, 'Flight 8');

-- ---------------------------------------------------------------------
-- Notifications: "check your score" (only for scores someone else logged)
-- ---------------------------------------------------------------------
update scores set submitted_at = now() - interval '10 minutes';
select tests.expect_count('jobs: check-your-score for the 5 players logged by someone else',
  $q$select * from jobs_due((select key from k)) where kind = 'score_check'$q$, 5);
select tests.expect_value('jobs: says who logged it and the points',
  $q$select extra || ' ' || amount from jobs_due((select key from k)) where kind = 'score_check' and full_name = 'Flight 4' and round_id = '33333333-0000-0000-0000-000000000501'$q$,
  'Flight 3 15');

-- Flight 2 corrects their own score: now logged by themselves, no message
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000502';
select tests.expect_value('flight: Flight 2 corrects their own score',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[{"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"21","hcp":"18"}]')::text$q$, '1');
commit;
update scores set submitted_at = now() - interval '10 minutes';
select tests.expect_count('jobs: no check-your-score for a score you logged yourself',
  $q$select * from jobs_due((select key from k)) where kind = 'score_check' and full_name = 'Flight 2' and round_id = '33333333-0000-0000-0000-000000000501'$q$, 0);

-- ---------------------------------------------------------------------
-- Admin publishes round P
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000501';
select tests.expect_value('admin: late payers are those who did not Swish before tee off',
  $q$select string_agg(full_name, ', ' order by full_name) from late_payers('33333333-0000-0000-0000-000000000501')$q$,
  'Flight 3, Flight 4, Flight 5, Flight 6, Flight 7, Flight 8');
select tests.expect_ok('admin: publishes the results', $q$select publish_results('33333333-0000-0000-0000-000000000501', true)$q$);
select tests.expect_count('admin: every score of the round is confirmed',
  $q$select * from scores where round_id = '33333333-0000-0000-0000-000000000501' and status <> 'confirmed'$q$, 0);
select tests.expect_value('admin: late Swish gives the deduction',
  $q$select penalty::text from scores where round_id = '33333333-0000-0000-0000-000000000501' and member_id = '00000000-0000-0000-0000-000000000503'$q$, '1');
select tests.expect_value('admin: paid in time - no deduction',
  $q$select penalty::text from scores where round_id = '33333333-0000-0000-0000-000000000501' and member_id = '00000000-0000-0000-0000-000000000502'$q$, '0');
select tests.expect_ok('admin: publishing again is fine', $q$select publish_results('33333333-0000-0000-0000-000000000501', true)$q$);
select tests.expect_value('admin: the deduction is never given twice',
  $q$select penalty::text from scores where round_id = '33333333-0000-0000-0000-000000000501' and member_id = '00000000-0000-0000-0000-000000000503'$q$, '1');
select tests.expect_value('admin: the round is marked as published',
  $q$select (results_published_at is not null)::text from rounds where id = '33333333-0000-0000-0000-000000000501'$q$, 'true');
select tests.expect_value('admin: the winner is Flight 2',
  $q$select winner_names || ' ' || winner_points from round_results('22222222-0000-0000-0000-000000000097') where round_id = '33333333-0000-0000-0000-000000000501'$q$,
  'Flight 2 21');
commit;

-- Without deductions
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000501';
select tests.expect_ok('admin: publish Greensome without deductions', $q$select publish_results('33333333-0000-0000-0000-000000000502', false)$q$);
select tests.expect_count('admin: no deductions given',
  $q$select * from scores where round_id = '33333333-0000-0000-0000-000000000502' and penalty > 0$q$, 0);
commit;

-- After publishing, the flight can no longer change confirmed scores
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000503';
select tests.expect_value('flight: confirmed scores are left alone',
  $q$select submit_flight_scores('33333333-0000-0000-0000-000000000501', '[{"member_id":"00000000-0000-0000-0000-000000000502","part":"front9","points":"36"}]')::text$q$, '0');
select tests.expect_value('flight: the confirmed score is unchanged',
  $q$select scores->0->>'points' from flight_scores('33333333-0000-0000-0000-000000000501') where full_name = 'Flight 2'$q$, '21');
commit;

-- Results notification: everybody, with the winner
update rounds set results_published_at = now() - interval '10 minutes'
 where id = '33333333-0000-0000-0000-000000000501';
select tests.expect_count('jobs: results message to all 8 members',
  $q$select * from jobs_due((select key from k)) where kind = 'results' and round_id = '33333333-0000-0000-0000-000000000501'$q$, 8);
select tests.expect_value('jobs: results message names the winner',
  $q$select extra || ' ' || amount from jobs_due((select key from k)) where kind = 'results' and full_name = 'Flight 5' and round_id = '33333333-0000-0000-0000-000000000501'$q$,
  'Flight 2 21');
select tests.expect_count('jobs: no check-your-score once confirmed',
  $q$select * from jobs_due((select key from k)) where kind = 'score_check' and round_id = '33333333-0000-0000-0000-000000000501'$q$, 0);

-- ---------------------------------------------------------------------
-- Prize facts
-- ---------------------------------------------------------------------
insert into season_hcp (season_id, member_id, hcp_start, hcp_end) values
  ('22222222-0000-0000-0000-000000000097', '00000000-0000-0000-0000-000000000502', 20.0, 15.0);
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000501';
select tests.expect_value('prizes: unassisted counts Stableford, not the Greensome team score',
  $q$select unassisted_total::text from prize_stats('22222222-0000-0000-0000-000000000097') where full_name = 'Flight 2'$q$, '21');
select tests.expect_value('prizes: unassisted is after the late-Swish deduction',
  $q$select unassisted_total::text from prize_stats('22222222-0000-0000-0000-000000000097') where full_name = 'Flight 3'$q$, '17');
select tests.expect_value('prizes: exact handicaps entered by the admin are used (20 -> 15 = 25 %)',
  $q$select hcp_change_pct::text from prize_stats('22222222-0000-0000-0000-000000000097') where full_name = 'Flight 2'$q$, '25.0');
select tests.expect_value('prizes: otherwise first and last logged handicap (10 -> 8 = 20 %)',
  $q$select hcp_change_pct::text from prize_stats('22222222-0000-0000-0000-000000000097') where full_name = 'Flight 4'$q$, '20.0');
select tests.expect_value('prizes: Green Jacket counts the team score too (21 + 23)',
  $q$select season_total::text from prize_stats('22222222-0000-0000-0000-000000000097') where full_name = 'Flight 2'$q$, '44');
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000502';
select tests.expect_count('member: cannot read the exact handicaps table', 'select * from season_hcp', 0);
select tests.expect_fail('member: cannot write the exact handicaps table',
  $q$insert into season_hcp (season_id, member_id, hcp_start) values ('22222222-0000-0000-0000-000000000097', '00000000-0000-0000-0000-000000000502', 1)$q$);
commit;
