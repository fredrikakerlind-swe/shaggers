-- =====================================================================
-- Tests for the leaderboard mode and the wishes.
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

insert into auth.users (id, email)
  select ('11111111-0000-0000-0000-0000000008' || lpad(i::text, 2, '0'))::uuid, 'l' || i || '@example.com' from generate_series(1, 3) i;
insert into members (id, user_id, full_name, is_admin, active)
  select ('00000000-0000-0000-0000-0000000008' || lpad(i::text, 2, '0'))::uuid,
         ('11111111-0000-0000-0000-0000000008' || lpad(i::text, 2, '0'))::uuid, 'Board ' || i, i = 1, true
  from generate_series(1, 3) i;
update seasons set is_current = false where is_current;
insert into seasons (id, year, is_current) values ('22222222-0000-0000-0000-000000000096', 2096, true);
insert into rounds (id, season_id, play_date, holes)
  values ('33333333-0000-0000-0000-000000000801', '22222222-0000-0000-0000-000000000096', '2096-05-01', 9);
insert into scores (round_id, member_id, part, points, status)
  select '33333333-0000-0000-0000-000000000801', ('00000000-0000-0000-0000-0000000008' || lpad(i::text, 2, '0'))::uuid, 'front9', 15 + i, 'confirmed'
  from generate_series(1, 3) i;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000802';
select tests.expect_count('full (default): a member sees the whole table',
  $q$select * from season_leaderboard where season_id = '22222222-0000-0000-0000-000000000096'$q$, 3);
update app_settings set leaderboard_mode = 'own' where id;
commit;
select tests.expect_value('member: cannot change the leaderboard mode',
  $q$select leaderboard_mode from app_settings$q$, 'full');

update app_settings set leaderboard_mode = 'own' where id;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000802';
select tests.expect_value('own: a member sees only their own row',
  $q$select string_agg(full_name || '=' || total_points, ',') from season_leaderboard where season_id = '22222222-0000-0000-0000-000000000096'$q$, 'Board 2=17');
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000801';
select tests.expect_count('own: the admin still sees everybody',
  $q$select * from season_leaderboard where season_id = '22222222-0000-0000-0000-000000000096'$q$, 3);
select tests.expect_ok('wishes: the admin writes a wish',
  $q$insert into wishes (page, message) values ('/rounds', 'Bigger buttons please')$q$);
select tests.expect_value('wishes: stored with the author',
  $q$select m.full_name from wishes w join members m on m.id = w.member_id$q$, 'Board 1');
commit;
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000803';
select tests.expect_count('wishes: a member cannot read them', $q$select * from wishes$q$, 0);
select tests.expect_fail('wishes: a member cannot write one', $q$insert into wishes (message) values ('hello')$q$);
commit;
begin;
set local role anon;
select tests.expect_fail('wishes: not without logging in', $q$select * from wishes$q$);
commit;
