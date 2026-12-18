-- =====================================================================
-- Tests for reminders, cash and secret special prizes (step 4).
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
-- Test data: 6 members (m01 admin, m06 inactive). Round A: sign-up closes
-- in 20 h (reminder 1 is due), round B: closes in 2 h (reminder 2 is due),
-- round C: today, started 1 hour from now (Swish reminder), 18 holes.
-- ---------------------------------------------------------------------
insert into auth.users (id, email)
  select ('11111111-0000-0000-0000-0000000004' || lpad(i::text, 2, '0'))::uuid, 'r' || i || '@example.com'
  from generate_series(1, 6) i;
insert into members (id, user_id, full_name, is_admin, active, hcp)
  select ('00000000-0000-0000-0000-0000000004' || lpad(i::text, 2, '0'))::uuid,
         ('11111111-0000-0000-0000-0000000004' || lpad(i::text, 2, '0'))::uuid,
         'Rem ' || i, i = 1, i <> 6, 10 + i
  from generate_series(1, 6) i;
insert into member_contacts (member_id, email)
  select ('00000000-0000-0000-0000-0000000004' || lpad(i::text, 2, '0'))::uuid, 'r' || i || '@example.com'
  from generate_series(1, 6) i;

update app_settings set timezone = 'UTC', reminder_swish_time = '00:00';
insert into seasons (id, year, is_current, annual_fee_due) values
  ('22222222-0000-0000-0000-000000000096', 2096, false, null);
update seasons set is_current = false;
update seasons set is_current = true, annual_fee_due = (now() at time zone 'UTC')::date + 5
 where id = '22222222-0000-0000-0000-000000000096';

insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at)
  select '33333333-0000-0000-0000-000000000401', '22222222-0000-0000-0000-000000000096',
         (now() at time zone 'UTC')::date + 3, 9, id, now() + interval '20 hours'
  from game_formats where name_en = 'Stableford';
insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at)
  select '33333333-0000-0000-0000-000000000402', '22222222-0000-0000-0000-000000000096',
         (now() at time zone 'UTC')::date + 4, 9, id, now() + interval '2 hours'
  from game_formats where name_en = 'Stableford';
insert into rounds (id, season_id, play_date, holes, format_id, signup_closes_at, start_time)
  select '33333333-0000-0000-0000-000000000403', '22222222-0000-0000-0000-000000000096',
         (now() at time zone 'UTC')::date, 18, id, now() - interval '2 days',
         case when (now() at time zone 'UTC')::time < '22:30' then ((now() at time zone 'UTC') + interval '1 hour')::time else '23:59' end
  from game_formats where name_en = 'Stableford';

-- Round A: Rem 2 answered. Round C: Rem 1-4 play, Rem 2 has paid
insert into signups (round_id, member_id, attending) values
  ('33333333-0000-0000-0000-000000000401', '00000000-0000-0000-0000-000000000402', false);
insert into signups (round_id, member_id, attending)
  select '33333333-0000-0000-0000-000000000403', ('00000000-0000-0000-0000-0000000004' || lpad(i::text, 2, '0'))::uuid, true
  from generate_series(1, 4) i;
insert into payments (member_id, season_id, round_id, kind, amount, marked_paid_at) values
  ('00000000-0000-0000-0000-000000000402', '22222222-0000-0000-0000-000000000096', '33333333-0000-0000-0000-000000000403', 'round', 150, now()),
  ('00000000-0000-0000-0000-000000000403', '22222222-0000-0000-0000-000000000096', null, 'annual', 1300, now());

create temp table k as select job_key as key from app_private;
grant select on k to anon, authenticated;

-- ---------------------------------------------------------------------
-- Secrets stay secret
-- ---------------------------------------------------------------------
begin;
set local role anon;
select tests.expect_fail ('anon: cannot read the secrets table', 'select * from app_private');
select tests.expect_fail ('anon: job with a wrong key is refused', $q$select * from jobs_due('wrong')$q$);
select tests.expect_fail ('anon: config with a wrong key is refused', $q$select job_config('wrong')$q$);
select tests.expect_fail ('anon: cannot ask for the job key', 'select job_secret()');
select tests.expect_fail ('anon: cannot read the message log', 'select * from notification_log');
select tests.expect_fail ('anon: cannot read special prizes', 'select * from special_prizes');
select tests.expect_fail ('anon: cannot run the schedule by hand', 'select run_scheduled_jobs()');
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000402';
select tests.expect_fail ('member: cannot read the secrets table', 'select * from app_private');
select tests.expect_fail ('member: cannot ask for the job key', 'select job_secret()');
select tests.expect_fail ('member: cannot see e-mail settings', 'select jobs_status()');
select tests.expect_fail ('member: cannot change e-mail settings', $q$select set_email_settings('x', 1, 'a', 'b', 'c')$q$);
select tests.expect_count('member: reads no message log', 'select * from notification_log', 0);
select tests.expect_count('member: reads no expenses', 'select * from expenses', 0);
select tests.expect_fail ('member: cannot add an expense',
  $q$insert into expenses (season_id, description, amount) values ('22222222-0000-0000-0000-000000000096', 'x', 1)$q$);
select tests.expect_fail ('member: cannot see round money/results', $q$select * from round_results('22222222-0000-0000-0000-000000000096')$q$);
select tests.expect_fail ('member: cannot see prize stats', $q$select * from prize_stats('22222222-0000-0000-0000-000000000096')$q$);
select tests.expect_ok   ('member: can turn on push for a device', $q$select save_push_subscription('https://push.example/r2', 'p', 'a', 'test')$q$);
select tests.expect_count('member: sees own device', 'select * from push_subscriptions', 1);
select tests.expect_value('member: can read the public push key (none yet)', 'select vapid_public_key()', null);
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000403';
select tests.expect_count('another member: does not see that device', 'select * from push_subscriptions', 0);
select tests.expect_ok   ('another member: delete of a stranger''s device does nothing', $q$delete from push_subscriptions where endpoint = 'https://push.example/r2'$q$);
commit;
select tests.expect_count('...the device is still there', $q$select * from push_subscriptions where endpoint = 'https://push.example/r2'$q$, 1);

-- ---------------------------------------------------------------------
-- Reminders: nothing while mode is off
-- ---------------------------------------------------------------------
begin;
set local role anon;
select tests.expect_count('mode off: nothing to send', $q$select * from jobs_due((select key from k))$q$, 0);
select tests.expect_ok   ('job can store its push keys', $q$select store_vapid_keys((select key from k), 'PUB1', 'PRIV1')$q$);
select tests.expect_value('...and the first pair is kept', $q$select store_vapid_keys((select key from k), 'PUB2', 'PRIV2')->>'vapid_public'$q$, 'PUB1');
select tests.expect_value('job config holds the push key', $q$select job_config((select key from k))->>'vapid_private'$q$, 'PRIV1');
commit;
select tests.expect_value('last run time was recorded', 'select (last_run_at is not null)::text from app_private', 'true');

update app_settings set reminders_mode = 'admins';
select tests.expect_value('mode admins: only the admin gets messages',
  $q$select string_agg(distinct full_name, ',') from jobs_due((select key from k))$q$, 'Rem 1');

update app_settings set reminders_mode = 'all';
select tests.expect_value('reminder 1 for round A: everyone active who has not answered',
  $q$select string_agg(full_name, ',' order by full_name) from jobs_due((select key from k)) where kind = 'signup1'$q$, 'Rem 1,Rem 3,Rem 4,Rem 5');
select tests.expect_value('reminder 2 for round B: everyone active',
  $q$select string_agg(full_name, ',' order by full_name) from jobs_due((select key from k)) where kind = 'signup2'$q$, 'Rem 1,Rem 2,Rem 3,Rem 4,Rem 5');
select tests.expect_value('reminder 1 is not sent for round B (already reminder-2 time)',
  $q$select count(*)::text from jobs_due((select key from k)) where kind = 'signup1' and round_id = '33333333-0000-0000-0000-000000000402'$q$, '0');
select tests.expect_value('Swish today: signed up and not paid (not Rem 2)',
  $q$select string_agg(full_name || ':' || amount, ',' order by full_name) from jobs_due((select key from k)) where kind = 'swish'$q$, 'Rem 1:150,Rem 3:150,Rem 4:150');
select tests.expect_value('annual fee: everyone active except Rem 3 (paid)',
  $q$select string_agg(full_name, ',' order by full_name) from jobs_due((select key from k)) where kind = 'annual'$q$, 'Rem 1,Rem 2,Rem 4,Rem 5');
select tests.expect_value('the push device comes with the message',
  $q$select jsonb_array_length(subscriptions)::text from jobs_due((select key from k)) where kind = 'annual' and full_name = 'Rem 2'$q$, '1');

-- Log what was sent: nothing is sent twice
select log_sent((select key from k),
  (select jsonb_agg(jsonb_build_object('kind', kind, 'ref', ref, 'round_id', round_id, 'member_id', member_id, 'channel', 'email'))
     from jobs_due((select key from k))));
select tests.expect_count('after sending: nothing left to send', $q$select * from jobs_due((select key from k))$q$, 0);

-- Reminders stop when you answer / pay
-- ---------------------------------------------------------------------
-- Start list: published -> message, changed -> message to that ball only
-- ---------------------------------------------------------------------
insert into startlist (round_id, member_id, group_no, position) values
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000401', 1, 1),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000402', 1, 2),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000403', 2, 1),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000404', 2, 2);
update startlist set changed_at = now() - interval '1 hour' where round_id = '33333333-0000-0000-0000-000000000403';
update rounds set startlist_published_at = now() - interval '1 minute' where id = '33333333-0000-0000-0000-000000000403';
select tests.expect_count('just published: wait 5 minutes', $q$select * from jobs_due((select key from k)) where kind like 'startlist%'$q$, 0);
update rounds set startlist_published_at = now() - interval '30 minutes' where id = '33333333-0000-0000-0000-000000000403';
select tests.expect_count('published: all 4 players get it', $q$select * from jobs_due((select key from k)) where kind = 'startlist'$q$, 4);
select tests.expect_value('...with ball 2 and its tee time',
  $q$select ball || '@' || (tee_time = (select start_time + interval '10 minutes' from rounds where id = '33333333-0000-0000-0000-000000000403')) from jobs_due((select key from k)) where kind = 'startlist' and full_name = 'Rem 3'$q$, '2@true');
select log_sent((select key from k),
  (select jsonb_agg(jsonb_build_object('kind', kind, 'ref', ref, 'round_id', round_id, 'member_id', member_id, 'channel', 'push'))
     from jobs_due((select key from k))));
update notification_log set sent_at = now() - interval '20 minutes' where kind = 'startlist';
select tests.expect_count('no change: nothing more', $q$select * from jobs_due((select key from k))$q$, 0);

-- The admin moves Rem 2 to ball 2
update startlist set group_no = 2 where member_id = '00000000-0000-0000-0000-000000000402' and round_id = '33333333-0000-0000-0000-000000000403';
select tests.expect_count('changed just now: wait 5 minutes', $q$select * from jobs_due((select key from k))$q$, 0);
update startlist set changed_at = now() - interval '10 minutes' where member_id = '00000000-0000-0000-0000-000000000402';
select tests.expect_value('changed: the new ball 2 hears about it, ball 1 does not',
  $q$select string_agg(full_name, ',' order by full_name) from jobs_due((select key from k)) where kind = 'startlist_change'$q$, 'Rem 2,Rem 3,Rem 4');
select log_sent((select key from k),
  (select jsonb_agg(jsonb_build_object('kind', kind, 'ref', ref, 'round_id', round_id, 'member_id', member_id, 'channel', 'push'))
     from jobs_due((select key from k))));
select tests.expect_count('...and only once', $q$select * from jobs_due((select key from k))$q$, 0);

-- Test recipient + forgetting a dead device
select tests.expect_value('test recipient has e-mail and device',
  $q$select (r->>'email') || ':' || jsonb_array_length(r->'subscriptions') from job_recipient((select key from k), '00000000-0000-0000-0000-000000000402') r$q$, 'r2@example.com:1');
select remove_push_subscription((select key from k), 'https://push.example/r2');
select tests.expect_count('dead device is forgotten', 'select * from push_subscriptions', 0);

-- ---------------------------------------------------------------------
-- Admin: settings, cash and prizes
-- ---------------------------------------------------------------------
-- Scores for the 18-hole round C: front + back. Rem 1 and Rem 3 both 36, Rem 1 has lower hcp
insert into scores (round_id, member_id, part, points, hcp, status) values
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000401', 'front9', 20, 11, 'confirmed'),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000401', 'back9',  16, 11, 'confirmed'),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000403', 'front9', 18, 13, 'confirmed'),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000403', 'back9',  18, 13, 'confirmed'),
  ('33333333-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000404', 'front9', 25, 14, 'confirmed');
insert into special_prizes (season_id, name) values ('22222222-0000-0000-0000-000000000096', 'Secret prize');

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000402';
select tests.expect_count('member: reads NO special prizes', 'select * from special_prizes', 0);
select tests.expect_fail ('member: cannot add a special prize',
  $q$insert into special_prizes (season_id, name) values ('22222222-0000-0000-0000-000000000096', 'x')$q$);
commit;

begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000401';
select tests.expect_count('admin: reads the special prizes', $q$select * from special_prizes where season_id = '22222222-0000-0000-0000-000000000096'$q$, 1);
select tests.expect_ok   ('admin: saves e-mail settings', $q$select set_email_settings('smtp.gmail.com', 465, 'me@example.com', 'abcd efgh ijkl mnop', 'Shaggers <me@example.com>')$q$);
select tests.expect_ok   ('admin: empty password keeps the old one', $q$select set_email_settings('smtp.gmail.com', 465, 'me@example.com', '', 'Shaggers <me@example.com>')$q$);
select tests.expect_value('admin: status says a password is saved (never shows it)', $q$select (jobs_status()->>'has_password') || ':' || (jobs_status() ? 'smtp_pass')::text$q$, 'true:false');
select tests.expect_value('admin: gets the job key', 'select (job_secret() = (select key from k))::text', 'true');
select tests.expect_ok   ('admin: adds an expense',
  $q$insert into expenses (season_id, description, amount) values ('22222222-0000-0000-0000-000000000096', 'BBQ', 400)$q$);
select tests.expect_value('round C: 4 players x 150, pot after 500 to the fund',
  $q$select players || ',' || expected || ',' || marked || ',' || fund || ',' || pot from round_results('22222222-0000-0000-0000-000000000096') where round_id = '33333333-0000-0000-0000-000000000403'$q$, '4,600,150,500,100');
select tests.expect_value('18-hole day: front + back counts, tie goes to lowest hcp (Rem 4 has only 9 holes)',
  $q$select winner_names || ':' || winner_points from round_results('22222222-0000-0000-0000-000000000096') where round_id = '33333333-0000-0000-0000-000000000403'$q$, 'Rem 1:36');
select tests.expect_value('prize stats: best 18 and best 9',
  $q$select best_eighteen || ',' || best_nine || ',' || wins || ',' || rounds_played from prize_stats('22222222-0000-0000-0000-000000000096') where full_name = 'Rem 3'$q$, '36,18,0,1');
select tests.expect_value('prize stats: the winner has 1 win',
  $q$select wins::text from prize_stats('22222222-0000-0000-0000-000000000096') where full_name = 'Rem 1'$q$, '1');
commit;
select tests.expect_value('password stored without spaces', 'select smtp_pass from app_private', 'abcdefghijklmnop');

update app_settings set reminders_mode = 'off', timezone = 'Europe/Stockholm', reminder_swish_time = '09:00';

-- Peter's prizes (migration 20261222000000) and the extra facts
select tests.expect_value('Peter''s five prizes exist for a season from 2026 on',
  $q$select count(*)::text from special_prizes p join seasons s on s.id = p.season_id where s.year = 2026$q$, '5');
begin;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000401';
select tests.expect_value('prize stats: season total, not qualified, hcp start/end',
  $q$select season_total || ',' || qualified || ',' || hcp_start || ',' || hcp_end || ',' || hcp_change from prize_stats('22222222-0000-0000-0000-000000000096') where full_name = 'Rem 1'$q$, '36,false,11.0,11.0,0.0');
select tests.expect_ok   ('new season copied from 2026 brings the prizes', $q$select create_season_from((select id from seasons where year = 2026), 2095)$q$);
select tests.expect_value('...without winners',
  $q$select count(*) || ',' || count(winner_id) from special_prizes p join seasons s on s.id = p.season_id where s.year = 2095$q$, '5,0');
commit;
