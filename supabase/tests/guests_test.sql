-- =====================================================================
-- Tests for guests, late cancellations and rebalancing the balls.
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
-- Test data: Guest 1 is admin, Guest 2-15 members, "Henric" a guest.
--   Round R: tomorrow, sign-up closed an hour ago.
--   Round P: played yesterday (Stableford), results for the pot.
--   Round T: Greensome tomorrow (pairs).
-- ---------------------------------------------------------------------
insert into auth.users (id, email)
  select ('11111111-0000-0000-0000-0000000006' || lpad(i::text, 2, '0'))::uuid, 'g' || i || '@example.com'
  from generate_series(1, 15) i;
insert into members (id, user_id, full_name, is_admin, active, hcp)
  select ('00000000-0000-0000-0000-0000000006' || lpad(i::text, 2, '0'))::uuid,
         ('11111111-0000-0000-0000-0000000006' || lpad(i::text, 2, '0'))::uuid,
         'Guest ' || lpad(i::text, 2, '0'), i = 1, true, 10 + i
  from generate_series(1, 15) i;
insert into members (id, full_name, is_guest, active, hcp, sponsor_id)
  values ('00000000-0000-0000-0000-000000000699', 'Henric (guest)', true, false, 15, '00000000-0000-0000-0000-000000000602');

update app_settings set timezone = 'UTC', reminders_mode = 'all' where id;
update seasons set is_current = false where is_current;
insert into seasons (id, year, is_current) values ('22222222-0000-0000-0000-000000000098', 2098, true);

insert into rounds (id, season_id, play_date, holes, format_id, start_time, signup_closes_at)
  select x.id::uuid, '22222222-0000-0000-0000-000000000098', (now() at time zone 'UTC')::date + x.d, 9, f.id, '14:00', now() - interval '1 hour'
    from (values ('33333333-0000-0000-0000-000000000601',  1, 'Stableford'),
                 ('33333333-0000-0000-0000-000000000602', -1, 'Stableford'),
                 ('33333333-0000-0000-0000-000000000603',  1, 'Greensome')) x(id, d, fmt)
    join game_formats f on f.name_en = x.fmt;

-- Round R: Guest 02-13 and Henric = 13 players
insert into signups (round_id, member_id, attending)
  select '33333333-0000-0000-0000-000000000601', ('00000000-0000-0000-0000-0000000006' || lpad(i::text, 2, '0'))::uuid, true
    from generate_series(2, 13) i;
insert into signups (round_id, member_id, attending) values
  ('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000699', true);

create temp table k as select job_key as key from app_private;
grant select on k to anon, authenticated;

create or replace function tests.sizes(p_round uuid) returns text language sql as $$
  select string_agg(c::text, ',' order by group_no)
    from (select group_no, count(*) c from startlist where round_id = p_round group by group_no) x
$$;
grant execute on function tests.sizes(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- Guests
-- ---------------------------------------------------------------------
select tests.expect_fail('guest: can never be an active member',
  $q$update members set active = true where id = '00000000-0000-0000-0000-000000000699'$q$);

-- ---------------------------------------------------------------------
-- Draw, cancellations and rebalancing (as the admin)
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000601';
select tests.expect_value('draw: 13 players incl. the guest = 3,3,3,4',
  $q$select draw_startlist('33333333-0000-0000-0000-000000000601')::text || ' ' || tests.sizes('33333333-0000-0000-0000-000000000601')$q$, '13 3,3,3,4');
select tests.expect_value('draw: the guest has a ball',
  $q$select count(*)::text from startlist where round_id = '33333333-0000-0000-0000-000000000601' and member_id = '00000000-0000-0000-0000-000000000699'$q$, '1');
select tests.expect_value('balanced: right after the draw', $q$select startlist_balanced('33333333-0000-0000-0000-000000000601')::text$q$, 'true');

-- Two players in the same threeball drop out -> a oneball is left
update signups set attending = false
 where round_id = '33333333-0000-0000-0000-000000000601'
   and member_id in (select member_id from startlist where round_id = '33333333-0000-0000-0000-000000000601'
                      and group_no = 2 and member_id <> '00000000-0000-0000-0000-000000000605' order by position limit 2);
select tests.expect_value('cancel: the two leave the start list (11 left)',
  $q$select count(*)::text from startlist where round_id = '33333333-0000-0000-0000-000000000601'$q$, '11');
select tests.expect_value('balanced: not any more', $q$select startlist_balanced('33333333-0000-0000-0000-000000000601')::text$q$, 'false');
select tests.expect_value('rebalance: moves only the lone player',
  $q$select rebalance_startlist('33333333-0000-0000-0000-000000000601')::text$q$, '1');
select tests.expect_value('rebalance: 11 players = 3,4,4 (threeball first)',
  $q$select tests.sizes('33333333-0000-0000-0000-000000000601')$q$, '3,4,4');
select tests.expect_value('balanced: again', $q$select startlist_balanced('33333333-0000-0000-0000-000000000601')::text$q$, 'true');

-- Peter adds a member after the draw: straight into the threeball
insert into signups (round_id, member_id, attending) values
  ('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000614', true);
select tests.expect_value('place: a new player goes into the threeball (ball 1)',
  $q$select place_in_startlist('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000614')::text$q$, '1');
select tests.expect_value('place: now 4,4,4',
  $q$select tests.sizes('33333333-0000-0000-0000-000000000601')$q$, '4,4,4');
insert into signups (round_id, member_id, attending) values
  ('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000615', true);
select tests.expect_value('place: no room - left without a ball (0)',
  $q$select place_in_startlist('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000615')::text$q$, '0');
select tests.expect_value('balanced: someone without a ball = not balanced',
  $q$select startlist_balanced('33333333-0000-0000-0000-000000000601')::text$q$, 'false');
select tests.expect_ok('rebalance: 13 players', $q$select rebalance_startlist('33333333-0000-0000-0000-000000000601')$q$);
select tests.expect_value('rebalance: 13 players = 3,3,3,4 and everybody has a ball',
  $q$select tests.sizes('33333333-0000-0000-0000-000000000601') || ' ' || (select count(*) from startlist where round_id = '33333333-0000-0000-0000-000000000601')$q$, '3,3,3,4 13');
select tests.expect_value('balanced: yes', $q$select startlist_balanced('33333333-0000-0000-0000-000000000601')::text$q$, 'true');
insert into signups (round_id, member_id, attending) values
  ('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000601', true);
select tests.expect_value('place: joins the LAST threeball, so threeballs still go first',
  $q$select place_in_startlist('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000601')::text
         || ' ' || tests.sizes('33333333-0000-0000-0000-000000000601')$q$, '3 3,3,4,4');
select tests.expect_value('balanced: still', $q$select startlist_balanced('33333333-0000-0000-0000-000000000601')::text$q$, 'true');
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000603';
select tests.expect_fail('member: cannot rebalance', $q$select rebalance_startlist('33333333-0000-0000-0000-000000000601')$q$);
select tests.expect_fail('member: cannot place others', $q$select place_in_startlist('33333333-0000-0000-0000-000000000601', '00000000-0000-0000-0000-000000000603')$q$);
commit;

-- ---------------------------------------------------------------------
-- Late cancellation by a member
-- ---------------------------------------------------------------------
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000605';
select tests.expect_ok('late cancel: Guest 05 cancels in the app', $q$select late_cancel('33333333-0000-0000-0000-000000000601')$q$);
select tests.expect_fail('late cancel: not signed up any more', $q$select late_cancel('33333333-0000-0000-0000-000000000601')$q$);
commit;
select tests.expect_value('late cancel: marked as late and out of the start list',
  $q$select s.cancelled_late::text || ' ' || (select count(*) from startlist sl where sl.round_id = s.round_id and sl.member_id = s.member_id)
       from signups s where s.round_id = '33333333-0000-0000-0000-000000000601' and s.member_id = '00000000-0000-0000-0000-000000000605'$q$, 'true 0');
select tests.expect_value('jobs: the admin is told who cancelled',
  $q$select full_name || ': ' || extra from jobs_due((select key from k)) where kind = 'late_cancel'$q$, 'Guest 01: Guest 05');
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000606';
select tests.expect_fail('late cancel: round already played',
  $q$select late_cancel('33333333-0000-0000-0000-000000000602')$q$);
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000605';
update signups set cancelled_late = false where round_id = '33333333-0000-0000-0000-000000000601' and member_id = '00000000-0000-0000-0000-000000000605';
commit;
select tests.expect_value('late cancel: the member cannot remove the mark',
  $q$select cancelled_late::text from signups where round_id = '33333333-0000-0000-0000-000000000601' and member_id = '00000000-0000-0000-0000-000000000605'$q$, 'true');
-- Signing up again clears the late-cancel mark
update signups set attending = true where round_id = '33333333-0000-0000-0000-000000000601' and member_id = '00000000-0000-0000-0000-000000000605';
select tests.expect_value('late cancel: signing up again clears the mark',
  $q$select cancelled_late::text from signups where round_id = '33333333-0000-0000-0000-000000000601' and member_id = '00000000-0000-0000-0000-000000000605'$q$, 'false');

-- ---------------------------------------------------------------------
-- Pairs (Greensome): 10 players = 2,4,4; one drops out -> 3,3,3 with teams
-- ---------------------------------------------------------------------
insert into signups (round_id, member_id, attending)
  select '33333333-0000-0000-0000-000000000603', ('00000000-0000-0000-0000-0000000006' || lpad(i::text, 2, '0'))::uuid, true
    from generate_series(2, 11) i;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000601';
select tests.expect_value('pairs: 10 players = 2,4,4',
  $q$select draw_startlist('33333333-0000-0000-0000-000000000603')::text || ' ' || tests.sizes('33333333-0000-0000-0000-000000000603')$q$, '10 2,4,4');
update signups set attending = false
 where round_id = '33333333-0000-0000-0000-000000000603'
   and member_id = (select member_id from startlist where round_id = '33333333-0000-0000-0000-000000000603' and group_no = 3 limit 1);
select tests.expect_ok('pairs: rebalance', $q$select rebalance_startlist('33333333-0000-0000-0000-000000000603')$q$);
select tests.expect_value('pairs: 9 players = 2,3,4 (only one player without a partner)', $q$select tests.sizes('33333333-0000-0000-0000-000000000603')$q$, '2,3,4');
select tests.expect_value('pairs: exactly one team of one player, everyone has a team',
  $q$select count(*) filter (where n = 1)::text || ' ' || (select count(*) from startlist where round_id = '33333333-0000-0000-0000-000000000603' and team is null)
       from (select group_no, team, count(*) n from startlist where round_id = '33333333-0000-0000-0000-000000000603' group by 1, 2) x$q$, '1 0');
commit;

-- ---------------------------------------------------------------------
-- Round P: the guest wins the day, but is in no season table
-- ---------------------------------------------------------------------
insert into signups (round_id, member_id, attending) values
  ('33333333-0000-0000-0000-000000000602', '00000000-0000-0000-0000-000000000699', true),
  ('33333333-0000-0000-0000-000000000602', '00000000-0000-0000-0000-000000000602', true),
  ('33333333-0000-0000-0000-000000000602', '00000000-0000-0000-0000-000000000603', true);
insert into scores (round_id, member_id, part, points, status) values
  ('33333333-0000-0000-0000-000000000602', '00000000-0000-0000-0000-000000000699', 'front9', 25, 'confirmed'),
  ('33333333-0000-0000-0000-000000000602', '00000000-0000-0000-0000-000000000602', 'front9', 20, 'confirmed'),
  ('33333333-0000-0000-0000-000000000602', '00000000-0000-0000-0000-000000000603', 'front9', 18, 'confirmed');
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000601';
select tests.expect_value('guest: wins the day (and the pot)',
  $q$select winner_names from round_results('22222222-0000-0000-0000-000000000098') where round_id = '33333333-0000-0000-0000-000000000602'$q$, 'Henric (guest)');
select tests.expect_count('guest: not in the Green Jacket table',
  $q$select * from season_leaderboard where member_id = '00000000-0000-0000-0000-000000000699'$q$, 0);
select tests.expect_value('guest: the score does not count for the season',
  $q$select counting::text from score_details where member_id = '00000000-0000-0000-0000-000000000699'$q$, 'false');
select tests.expect_value('members: still count',
  $q$select total_points::text from season_leaderboard where member_id = '00000000-0000-0000-0000-000000000602'$q$, '20');
select tests.expect_count('guest: not in the special prize facts',
  $q$select * from prize_stats('22222222-0000-0000-0000-000000000098') where member_id = '00000000-0000-0000-0000-000000000699'$q$, 0);
select tests.expect_count('guest: never on the late-Swish list',
  $q$select * from late_payers('33333333-0000-0000-0000-000000000602') where member_id = '00000000-0000-0000-0000-000000000699'$q$, 0);
select tests.expect_ok('admin: publish round P', $q$select publish_results('33333333-0000-0000-0000-000000000602', false)$q$);
commit;
update rounds set results_published_at = now() - interval '10 minutes' where id = '33333333-0000-0000-0000-000000000602';
select tests.expect_count('jobs: the guest gets no messages',
  $q$select * from jobs_due((select key from k)) where member_id = '00000000-0000-0000-0000-000000000699'$q$, 0);
select tests.expect_value('jobs: members hear that the guest won',
  $q$select extra from jobs_due((select key from k)) where kind = 'results' and full_name = 'Guest 03'$q$, 'Henric (guest)');
