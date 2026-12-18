-- Tests for the Green Jacket roll of honour.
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


insert into auth.users (id, email) values
  ('11111111-0000-0000-0000-000000000501', 'g1@example.com'), ('11111111-0000-0000-0000-000000000502', 'g2@example.com');
insert into members (id, user_id, full_name, is_admin) values
  ('00000000-0000-0000-0000-000000000501', '11111111-0000-0000-0000-000000000501', 'Gina Admin', true),
  ('00000000-0000-0000-0000-000000000502', '11111111-0000-0000-0000-000000000502', 'Olov Holst', false);
-- The migration has already run: link the matching name like it would have
update green_jackets set member_id = '00000000-0000-0000-0000-000000000502' where winner_name = 'Olov Holst';

select tests.expect_count('seven winners from the start', 'select * from green_jackets', 7);

begin;
set local role anon;
select tests.expect_fail ('not logged in: cannot read winners', 'select * from green_jackets');
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000502';
select tests.expect_count('member: reads the roll of honour', 'select * from green_jackets', 7);
select tests.expect_value('member: own jacket is linked', $q$select year::text from green_jackets where member_id = '00000000-0000-0000-0000-000000000502'$q$, '2022');
select tests.expect_fail ('member: cannot give himself a jacket',
  $q$insert into green_jackets (year, winner_name, member_id) values (2019, 'Olov Holst', '00000000-0000-0000-0000-000000000502')$q$);
select tests.expect_ok   ('member: tries to change a winner', $q$update green_jackets set winner_name = 'X' where year = 2020$q$);
select tests.expect_value('...but nothing changed', $q$select winner_name from green_jackets where year = 2020$q$, 'Fredrik Pettersson');
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000501';
select tests.expect_ok   ('admin: adds 2019', $q$insert into green_jackets (year, winner_name) values (2019, 'Someone')$q$);
select tests.expect_ok   ('admin: links a winner to a member', $q$update green_jackets set member_id = '00000000-0000-0000-0000-000000000501' where year = 2019$q$);
commit;
