-- =====================================================================
-- Security tests for the Shaggers schema.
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

-- ---------------------------------------------------------------------
-- Test data (as the database owner)
-- ---------------------------------------------------------------------
-- Peter is added as a member before he has logged in ...
insert into members (id, full_name, is_admin) values ('00000000-0000-0000-0000-0000000000a1', 'Peter Bambury', true);
insert into member_contacts (member_id, email) values ('00000000-0000-0000-0000-0000000000a1', 'peter@example.com');
insert into auth.users (id, email) values ('11111111-0000-0000-0000-0000000000a1', 'Peter@Example.com');

-- ... Anna logs in first and is added as a member afterwards
insert into auth.users (id, email) values ('11111111-0000-0000-0000-0000000000b2', 'anna@example.com');
insert into members (id, full_name, sponsor_id) values ('00000000-0000-0000-0000-0000000000b2', 'Anna Andersson', '00000000-0000-0000-0000-0000000000a1');
insert into member_contacts (member_id, email) values ('00000000-0000-0000-0000-0000000000b2', 'anna@example.com');

insert into members (id, full_name) values ('00000000-0000-0000-0000-0000000000c3', 'Carl Carlsson');
insert into member_contacts (member_id, email) values ('00000000-0000-0000-0000-0000000000c3', 'carl@example.com');
insert into auth.users (id, email) values ('11111111-0000-0000-0000-0000000000c3', 'carl@example.com');

-- A stranger who logged in but is not a member
insert into auth.users (id, email) values ('11111111-0000-0000-0000-0000000000d4', 'stranger@example.com');

do $$ begin
  if (select count(*) from members where user_id is not null) <> 3 then
    raise exception 'FAIL  auto-linking logins to members';
  end if;
  raise warning 'PASS  logins are linked to members by e-mail (both orders)';
end $$;

-- A future season with an open round and a played round
insert into seasons (id, year, annual_fee, round_fee) values ('22222222-0000-0000-0000-000000000027', 2099, 1400, 175);
insert into rounds (id, season_id, play_date, holes, format_id)
  select '33333333-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000027', '2099-05-02', 9, id
  from game_formats where name_en = 'Stableford';
insert into rounds (id, season_id, play_date, holes, format_id)
  select '33333333-0000-0000-0000-000000000002', id, '2026-05-03', 9, (select id from game_formats where name_en = 'Greensome')
  from seasons where year = 2026;
-- the 2026 opener, already played (sign-up closed)
create temp table t_ids as
  select (select id from rounds where play_date = '2026-04-19') as opener,
         (select id from seasons where year = 2026) as s2026;
grant select on t_ids to authenticated;

-- =====================================================================
-- As ANNA (ordinary member)
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000b2';

select tests.expect_count('member sees the schedule', 'select * from rounds', 29);
select tests.expect_count('member sees all member names', 'select * from members', 3);
select tests.expect_count('member sees only own contact details', 'select * from member_contacts', 1);
select tests.expect_ok   ('member can change own language and hcp',
  $q$update members set language = 'sv', hcp = 18.4 where id = '00000000-0000-0000-0000-0000000000b2'$q$);
select tests.expect_fail ('member cannot make herself admin',
  $q$update members set is_admin = true where id = '00000000-0000-0000-0000-0000000000b2'$q$);
select tests.expect_fail ('member cannot edit another member',
  $q$do $d$ begin update members set full_name = 'X' where id = '00000000-0000-0000-0000-0000000000c3'; if not found then raise exception 'no rows'; end if; end $d$$q$);
select tests.expect_fail ('member cannot change Swish number',
  $q$do $d$ begin update app_settings set swish_number = '123'; if not found then raise exception 'no rows'; end if; end $d$$q$);
select tests.expect_fail ('member cannot add a round',
  $q$insert into rounds (season_id, play_date, holes) select s2026, '2026-06-01', 9 from t_ids$q$);

-- Sign-up
select tests.expect_ok   ('member signs up for an open round',
  $q$insert into signups (round_id, member_id, attending, tee_preference) values ('33333333-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b2', true, 'early')$q$);
select tests.expect_ok   ('member changes her answer',
  $q$update signups set attending = false where round_id = '33333333-0000-0000-0000-000000000001'$q$);
select tests.expect_fail ('member cannot sign up after the deadline',
  $q$insert into signups (round_id, member_id, attending) select opener, '00000000-0000-0000-0000-0000000000b2', true from t_ids$q$);
select tests.expect_fail ('member cannot sign up someone else',
  $q$insert into signups (round_id, member_id, attending) values ('33333333-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000c3', true)$q$);

-- Payments
select tests.expect_ok   ('member marks round fee as paid (amount taken from season: 175)',
  $q$insert into payments (member_id, season_id, round_id, kind, amount, marked_paid_at, verified_at)
     values ('00000000-0000-0000-0000-0000000000b2', '22222222-0000-0000-0000-000000000027', '33333333-0000-0000-0000-000000000001', 'round', 1, now(), now())$q$);
select tests.expect_count('...amount was corrected and payment is NOT verified',
  $q$select * from payments where amount = 175 and verified_at is null$q$, 1);
select tests.expect_ok   ('member marks annual fee as paid',
  $q$insert into payments (member_id, season_id, kind, amount, marked_paid_at)
     values ('00000000-0000-0000-0000-0000000000b2', '22222222-0000-0000-0000-000000000027', 'annual', 0, now())$q$);
select tests.expect_count('...annual amount from season (1400)', $q$select * from payments where kind = 'annual' and amount = 1400$q$, 1);
select tests.expect_ok   ('member tries to verify her own payment (silently ignored)',
  $q$update payments set verified_at = now() where kind = 'annual'$q$);
select tests.expect_count('...still unverified', $q$select * from payments where verified_at is not null$q$, 0);

-- Scores
select tests.expect_ok   ('member logs front 9 on a played round',
  $q$insert into scores (round_id, member_id, part, points, hcp) select opener, '00000000-0000-0000-0000-0000000000b2', 'front9', 21, 18.4 from t_ids$q$);
select tests.expect_ok   ('member logs back 9 on a played round',
  $q$insert into scores (round_id, member_id, part, points, hcp) select opener, '00000000-0000-0000-0000-0000000000b2', 'back9', 17, 18.4 from t_ids$q$);
select tests.expect_ok   ('member tries to confirm her own score (silently ignored)',
  $q$update scores set status = 'confirmed', points = 22 where part = 'front9'$q$);
select tests.expect_count('...still submitted, points updated', $q$select * from scores where status = 'submitted' and points = 22$q$, 1);
select tests.expect_fail ('member cannot log a score for a future round',
  $q$insert into scores (round_id, member_id, part, points) values ('33333333-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b2', 'front9', 20)$q$);
select tests.expect_fail ('no individual front 9 in Greensome',
  $q$insert into scores (round_id, member_id, part, points) values ('33333333-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000b2', 'front9', 20)$q$);
select tests.expect_ok   ('team score in Greensome',
  $q$insert into scores (round_id, member_id, part, points) values ('33333333-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000b2', 'team', 19)$q$);
select tests.expect_fail ('no team score in an individual format',
  $q$insert into scores (round_id, member_id, part, points) select opener, '00000000-0000-0000-0000-0000000000b2', 'team', 20 from t_ids$q$);
commit;

-- =====================================================================
-- As CARL (another member) – privacy
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000c3';
select tests.expect_count('member cannot see others'' payments', 'select * from payments', 0);
select tests.expect_count('member cannot see others'' unconfirmed scores', 'select * from scores', 0);
select tests.expect_count('member sees others'' sign-ups', 'select * from signups', 1);
commit;

-- =====================================================================
-- As a STRANGER (logged in, not a member) and as ANON
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000d4';
select tests.expect_count('stranger sees no rounds',  'select * from rounds', 0);
select tests.expect_count('stranger sees no members', 'select * from members', 0);
select tests.expect_fail ('stranger cannot sign up',
  $q$insert into signups (round_id, member_id, attending) values ('33333333-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b2', true)$q$);
select tests.expect_count('stranger is not admin', 'select 1 where public.is_admin()', 0);
commit;

begin;
set local role anon;
select tests.expect_fail('anonymous visitor cannot read rounds', 'select * from rounds');
commit;

-- =====================================================================
-- As PETER (admin)
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000a1';
select tests.expect_count('admin check says yes', 'select 1 where public.is_admin()', 1);
select tests.expect_count('admin sees all contact details', 'select * from member_contacts', 3);
select tests.expect_count('admin sees all payments', 'select * from payments', 2);
select tests.expect_ok   ('admin verifies a payment',
  $q$update payments set verified_at = now(), verified_by = '00000000-0000-0000-0000-0000000000a1' where kind = 'round'$q$);
select tests.expect_ok   ('admin confirms scores',
  $q$update scores set status = 'confirmed'$q$);
select tests.expect_ok   ('admin gives a 1 point late-payment penalty on front 9',
  $q$update scores set penalty = 1 where part = 'front9'$q$);
select tests.expect_ok   ('admin changes Swish number',
  $q$update app_settings set swish_number = '0701234567'$q$);
select tests.expect_ok   ('admin makes Carl admin',
  $q$update members set is_admin = true where id = '00000000-0000-0000-0000-0000000000c3'$q$);
select tests.expect_ok   ('admin removes Carl''s admin rights',
  $q$update members set is_admin = false where id = '00000000-0000-0000-0000-0000000000c3'$q$);
select tests.expect_fail ('the last admin cannot remove himself',
  $q$update members set is_admin = false where id = '00000000-0000-0000-0000-0000000000a1'$q$);
commit;

-- =====================================================================
-- After confirmation: Anna can no longer change her score; Carl sees it
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000b2';
select tests.expect_fail ('member cannot change a confirmed score',
  $q$do $d$ begin update scores set points = 30 where part = 'front9'; if not found then raise exception 'no rows'; end if; end $d$$q$);
select tests.expect_fail ('member cannot change a verified payment',
  $q$do $d$ begin update payments set marked_paid_at = null where kind = 'round'; if not found then raise exception 'no rows'; end if; end $d$$q$);
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000c3';
select tests.expect_count('other members see confirmed scores', 'select * from scores', 3);
select tests.expect_count('leaderboard: Anna 21 (22-1) + 17 = 38 in 2026, team 19 → 57',
  $q$select * from season_leaderboard where full_name = 'Anna Andersson' and total_points = 57$q$, 1);
commit;

-- =====================================================================
-- Admin helpers
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000b2';
select tests.expect_fail('member cannot create a season',
  $q$select create_season_from((select s2026 from t_ids), 2027)$q$);
select tests.expect_fail('member cannot change the current season',
  $q$select set_current_season('22222222-0000-0000-0000-000000000027')$q$);
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000a1';
select tests.expect_ok('admin creates 2027 from 2026',
  $q$select create_season_from((select s2026 from t_ids), 2027)$q$);
select tests.expect_count('2027 has the same rounds, all on the same weekday',
  $q$select * from rounds r join seasons s on s.id = r.season_id
     where s.year = 2027 and extract(dow from r.play_date) in (0, 6)$q$, 28);
select tests.expect_count('opener moved to Sunday 18 April 2027',
  $q$select * from rounds where play_date = '2027-04-18' and title_en = 'Season opener'$q$, 1);
select tests.expect_count('sign-up deadline Thursday 15 April 20:00',
  $q$select * from rounds where play_date = '2027-04-18'
     and signup_closes_at = '2027-04-15 20:00 Europe/Stockholm'::timestamptz$q$, 1);
select tests.expect_ok('admin makes 2027 the current season',
  $q$select set_current_season((select id from seasons where year = 2027))$q$);
select tests.expect_count('only one current season',
  $q$select * from seasons where is_current$q$, 1);
commit;

-- =====================================================================
-- What the admin app does
-- =====================================================================
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000a1';
select tests.expect_ok('admin adds a member with a sponsor',
  $q$with m as (insert into members (full_name, sponsor_id) values ('Nils Nilsson', '00000000-0000-0000-0000-0000000000a1') returning id)
     insert into member_contacts (member_id, email) select id, 'nils@example.com' from m$q$);
select tests.expect_ok('admin signs up a member after the deadline (late sign-up)',
  $q$insert into signups (round_id, member_id, attending, is_late) select opener, '00000000-0000-0000-0000-0000000000c3', true, true from t_ids$q$);
select tests.expect_count('...and it is marked as late', $q$select * from signups where is_late$q$, 1);
select tests.expect_ok('admin verifies a payment the member never marked',
  $q$insert into payments (member_id, season_id, round_id, kind, amount, verified_at)
     select '00000000-0000-0000-0000-0000000000c3', s2026, opener, 'round', 150, now() from t_ids$q$);
select tests.expect_ok('admin enters a confirmed score for a member',
  $q$insert into scores (round_id, member_id, part, points, hcp, status)
     select opener, '00000000-0000-0000-0000-0000000000c3', 'front9', 19, 22.0, 'confirmed' from t_ids$q$);
select tests.expect_count('...confirmed by Peter',
  $q$select * from scores where member_id = '00000000-0000-0000-0000-0000000000c3'
     and confirmed_by = '00000000-0000-0000-0000-0000000000a1'$q$, 1);
select tests.expect_ok('admin saves the member app address',
  $q$update app_settings set member_app_url = 'https://shaggers.example'$q$);
commit;

-- =====================================================================
-- Keep-alive (the daily scheduled call)
-- =====================================================================
begin;
set local role anon;
select tests.expect_ok   ('not logged in: the daily keep-alive call works', 'select public.keepalive()');
select tests.expect_fail ('not logged in: cannot read the keep-alive table', 'select * from keepalive');
select tests.expect_fail ('not logged in: cannot write the keep-alive table', 'update keepalive set ping_count = 0');
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000b2';
select tests.expect_count('member cannot read the keep-alive table', 'select * from keepalive', 0);
set local request.jwt.claim.sub = '11111111-0000-0000-0000-0000000000a1';
select tests.expect_count('admin can read the keep-alive table', 'select * from keepalive', 1);
commit;
