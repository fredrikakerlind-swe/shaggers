-- =====================================================================
-- Tests for the draw and start lists (step 3).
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
-- Test data: 17 members (m01 is admin), one Stableford round in two days
-- whose sign-up has just closed, and one Greensome round (pairs)
-- ---------------------------------------------------------------------
insert into auth.users (id, email)
  select ('11111111-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, 'm' || i || '@example.com'
  from generate_series(1, 17) i;
insert into members (id, user_id, full_name, is_admin)
  select ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid,
         ('11111111-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid,
         'Member ' || i, i = 1
  from generate_series(1, 17) i;

insert into seasons (id, year) values ('22222222-0000-0000-0000-000000000098', 2098);
insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at)
  select '33333333-0000-0000-0000-000000000101', '22222222-0000-0000-0000-000000000098',
         (now() at time zone 'Europe/Stockholm')::date + 2, 9, id, now() - interval '1 hour'
  from game_formats where name_en = 'Stableford';
insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at)
  select '33333333-0000-0000-0000-000000000102', '22222222-0000-0000-0000-000000000098',
         (now() at time zone 'Europe/Stockholm')::date + 3, 9, id, now() - interval '1 hour'
  from game_formats where name_en = 'Greensome';
-- An open round (sign-up still open)
insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at)
  select '33333333-0000-0000-0000-000000000103', '22222222-0000-0000-0000-000000000098',
         (now() at time zone 'Europe/Stockholm')::date + 9, 9, id, now() + interval '5 days'
  from game_formats where name_en = 'Stableford';

-- 14 players in the Stableford round: 1-3 want early, 12-14 late
insert into signups (round_id, member_id, attending, tee_preference)
  select '33333333-0000-0000-0000-000000000101',
         ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, true,
         case when i <= 3 then 'early' when i >= 12 then 'late' else 'none' end
  from generate_series(1, 14) i;
-- 10 players in the Greensome round
insert into signups (round_id, member_id, attending)
  select '33333333-0000-0000-0000-000000000102',
         ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, true
  from generate_series(1, 10) i;
create temp table t as select '33333333-0000-0000-0000-000000000101'::uuid as r1,
                              '33333333-0000-0000-0000-000000000102'::uuid as r2,
                              '33333333-0000-0000-0000-000000000103'::uuid as r3;
grant select on t to authenticated, anon;

-- ---------------------------------------------------------------------
-- Group sizes
-- ---------------------------------------------------------------------
select tests.expect_value('4 players: one fourball',          'select startlist_group_sizes(4)::text',  '{4}');
select tests.expect_value('5 players: 2 + 3',                 'select startlist_group_sizes(5)::text',  '{2,3}');
select tests.expect_value('6 players: two threeballs',        'select startlist_group_sizes(6)::text',  '{3,3}');
select tests.expect_value('7 players: threeball first, 3 + 4', 'select startlist_group_sizes(7)::text',  '{3,4}');
select tests.expect_value('13 players: 3 + 3 + 3 + 4',        'select startlist_group_sizes(13)::text', '{3,3,3,4}');
select tests.expect_value('14 players: 3 + 3 + 4 + 4',        'select startlist_group_sizes(14)::text', '{3,3,4,4}');
select tests.expect_value('16 players: four fourballs',       'select startlist_group_sizes(16)::text', '{4,4,4,4}');
select tests.expect_value('14 players in pairs: 2+4+4+4',     'select startlist_group_sizes(14, true)::text', '{2,4,4,4}');

-- ---------------------------------------------------------------------
-- The daily job draws the rounds whose sign-up has closed
-- ---------------------------------------------------------------------
begin;
set local role anon;
select tests.expect_value('daily job draws both closed rounds', 'select auto_draw_due_rounds()::text', '2');
select tests.expect_value('...and nothing more the next day',   'select auto_draw_due_rounds()::text', '0');
select tests.expect_fail ('not logged in: cannot read start lists', 'select * from startlist');
select tests.expect_fail ('not logged in: cannot draw', $q$select draw_startlist((select r1 from t))$q$);
commit;

select tests.expect_count('everyone who said yes is in the list', $q$select * from startlist where round_id = (select r1 from t)$q$, 14);
select tests.expect_value('14 players make 4 groups',
  $q$select count(distinct group_no)::text from startlist where round_id = (select r1 from t)$q$, '4');
select tests.expect_value('threeballs first: 3, 3, 4, 4',
  $q$select string_agg(n::text, ',' order by group_no) from (select group_no, count(*) n from startlist where round_id = (select r1 from t) group by group_no) x$q$, '3,3,4,4');
select tests.expect_value('early starters are all in the first group',
  $q$select max(s.group_no)::text from startlist s join signups g using (round_id, member_id) where round_id = (select r1 from t) and g.tee_preference = 'early'$q$, '1');
select tests.expect_value('late starters are all in the last group',
  $q$select min(s.group_no)::text from startlist s join signups g using (round_id, member_id) where round_id = (select r1 from t) and g.tee_preference = 'late'$q$, '4');
select tests.expect_count('no teams in an individual format', $q$select * from startlist where round_id = (select r1 from t) and team is not null$q$, 0);

select tests.expect_value('pairs (Greensome): 10 players make 2 + 4 + 4',
  $q$select string_agg(n::text, ',' order by group_no) from (select group_no, count(*) n from startlist where round_id = (select r2 from t) group by group_no) x$q$, '2,4,4');
select tests.expect_count('pairs: every team has exactly 2 players',
  $q$select team from startlist where round_id = (select r2 from t) group by group_no, team having count(*) <> 2$q$, 0);

-- ---------------------------------------------------------------------
-- Members: nothing visible until published, and no changes
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000105';
select tests.expect_count('member sees no start list before it is published', 'select * from startlist', 0);
select tests.expect_fail ('member cannot draw', $q$select draw_startlist((select r1 from t))$q$);
select tests.expect_fail ('member cannot call the inner draw', $q$select draw_startlist_internal((select r1 from t))$q$);
select tests.expect_fail ('member cannot move herself to another group',
  $q$insert into startlist (round_id, member_id, group_no) values ((select r1 from t), '00000000-0000-0000-0000-000000000105', 1)$q$);
select tests.expect_fail ('member cannot sign up late while sign-up is open', $q$select late_signup((select r3 from t))$q$);
commit;

-- ---------------------------------------------------------------------
-- The admin draws again and publishes
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000101';
select tests.expect_value('admin draws again', $q$select draw_startlist((select r1 from t))::text$q$, '14');
select tests.expect_ok   ('admin moves a player to another group',
  $q$update startlist set group_no = 2 where round_id = (select r1 from t) and member_id = '00000000-0000-0000-0000-000000000107'$q$);
select tests.expect_ok   ('admin publishes', $q$update rounds set startlist_published_at = now() where id = (select r1 from t)$q$);
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000105';
select tests.expect_count('member sees the published start list', $q$select * from startlist where round_id = (select r1 from t)$q$, 14);
select tests.expect_count('...but not the unpublished one', $q$select * from startlist where round_id = (select r2 from t)$q$, 0);
commit;

-- Put the list back to 3,3,4,4 for the late sign-up tests
select draw_startlist_internal((select r1 from t));
update rounds set startlist_published_at = now() where id = (select r1 from t);

-- ---------------------------------------------------------------------
-- Late sign-ups: only while there is room
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000115';
select tests.expect_value('late sign-up 1 goes into the LAST threeball (3,4,4,4: threeball still first)', $q$select late_signup((select r1 from t))::text$q$, '2');
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000116';
select tests.expect_value('late sign-up 2 (wants late) goes into the latest ball with room', $q$select late_signup((select r1 from t), 'late')::text$q$, '1');
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000117';
select tests.expect_fail ('late sign-up 3: all groups are full', $q$select late_signup((select r1 from t))$q$);
commit;
select tests.expect_count('late sign-ups are marked as late',
  $q$select * from signups where round_id = (select r1 from t) and is_late$q$, 2);
select tests.expect_value('now four fourballs',
  $q$select string_agg(n::text, ',' order by group_no) from (select group_no, count(*) n from startlist where round_id = (select r1 from t) group by group_no) x$q$, '4,4,4,4');

-- ---------------------------------------------------------------------
-- Someone who drops out leaves the start list
-- ---------------------------------------------------------------------
update signups set attending = false where round_id = (select r1 from t) and member_id = '00000000-0000-0000-0000-000000000102';
select tests.expect_count('a player who says no is removed from the list',
  $q$select * from startlist where round_id = (select r1 from t) and member_id = '00000000-0000-0000-0000-000000000102'$q$, 0);
delete from signups where round_id = (select r1 from t) and member_id = '00000000-0000-0000-0000-000000000103';
select tests.expect_count('a removed sign-up is removed from the list',
  $q$select * from startlist where round_id = (select r1 from t)$q$, 14);

-- ---------------------------------------------------------------------
-- Mixing: players who have played together before are split up
-- ---------------------------------------------------------------------
-- Season 2097: two earlier rounds where the same four foursomes played
-- together (1-4, 5-8, 9-12, 13-16). The new draw can avoid every repeat.
insert into seasons (id, year) values ('22222222-0000-0000-0000-000000000097', 2097);
insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at)
  select ('33333333-0000-0000-0000-00000000020' || i)::uuid, '22222222-0000-0000-0000-000000000097',
         date '2097-05-01' + i * 7, 9, (select id from game_formats where name_en = 'Stableford'), timestamptz '2097-01-01'
  from generate_series(1, 3) i;
insert into startlist (round_id, member_id, group_no, position)
  select ('33333333-0000-0000-0000-00000000020' || r)::uuid,
         ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, (i - 1) / 4 + 1, (i - 1) % 4 + 1
  from generate_series(1, 2) r, generate_series(1, 16) i;
insert into signups (round_id, member_id, attending)
  select '33333333-0000-0000-0000-000000000203',
         ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, true
  from generate_series(1, 16) i;

select tests.expect_value('history: players 1 and 2 have played together twice',
  $q$select times::text from startlist_history('33333333-0000-0000-0000-000000000203')
     where a = '00000000-0000-0000-0000-000000000101' and b = '00000000-0000-0000-0000-000000000102'$q$, '2');

do $$
declare
  repeats int;
  total int := 0;
begin
  -- Draw ten times: every draw must avoid all repeats
  for i in 1..10 loop
    perform draw_startlist_internal('33333333-0000-0000-0000-000000000203');
    select count(*) into repeats
      from startlist x
      join startlist y on y.round_id = x.round_id and y.group_no = x.group_no and y.member_id > x.member_id
      join startlist_history('33333333-0000-0000-0000-000000000203') h on h.a = x.member_id and h.b = y.member_id
     where x.round_id = '33333333-0000-0000-0000-000000000203';
    total := total + repeats;
  end loop;
  if total = 0 then
    raise warning 'PASS  mixing: 10 draws in a row, nobody plays with an earlier partner again';
  else
    raise exception 'FAIL  mixing: % repeat pairs in 10 draws', total;
  end if;
end $$;
