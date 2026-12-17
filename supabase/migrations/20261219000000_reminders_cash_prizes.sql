-- =============================================================================
-- Step 4: reminders and notifications, cash overview, secret special prizes
--
-- REMINDERS
--  * Every 15 minutes the database itself (pg_cron + pg_net) calls the member
--    app at <member_app_url>/api/jobs. The app asks jobs_due() who should get
--    which message right now, sends a push notification (or an e-mail when
--    the member has no push on any device) and writes it to notification_log,
--    so nobody gets the same message twice.
--  * Messages: sign-up reminder 1 and 2 (to members who have not answered),
--    Swish reminder on the round day (signed up, payment not marked), annual
--    fee reminder (not paid), start list published, start list changed.
--  * app_settings.reminders_mode: 'off' (default: nothing is sent), 'admins'
--    (only admins get the messages, for testing) or 'all'.
--  * Secrets (job key, push keys, e-mail password) live in app_private, which
--    no app user can read. Only functions that check the job key reach them.
--
-- CASH: expenses table + round_results()/cash_overview() for the admin.
--
-- SPECIAL PRIZES: special_prizes table + prize_stats(), admin only. Members
-- can never read them (no policy for members, nothing in the member app).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Settings (all times configurable)
-- ---------------------------------------------------------------------------
alter table public.app_settings
  add column reminders_mode         text not null default 'off' check (reminders_mode in ('off', 'admins', 'all')),
  add column reminder_signup1_hours int  not null default 26 check (reminder_signup1_hours between 1 and 240),  -- Thu 20:00 - 26 h = Wed 18:00
  add column reminder_signup2_hours int  not null default 3  check (reminder_signup2_hours between 1 and 240),  -- Thu 17:00
  add column reminder_swish_time    time not null default '09:00',                                                -- on the round day
  add column reminder_annual_days   int  not null default 14 check (reminder_annual_days between 0 and 120),     -- days before the annual fee is due
  add column reminder_annual_time   time not null default '10:00';

-- Secrets: one row, no access at all for app users
create table public.app_private (
  id            boolean primary key default true check (id),
  job_key       text not null default replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
  vapid_public  text,
  vapid_private text,
  smtp_host     text not null default 'smtp.gmail.com',
  smtp_port     int  not null default 465,
  smtp_user     text,
  smtp_pass     text,
  smtp_from     text,
  last_run_at   timestamptz
);
insert into public.app_private (id) values (true);
alter table public.app_private enable row level security;
revoke all on public.app_private from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Push subscriptions (one per device) and the log of sent messages
-- ---------------------------------------------------------------------------
create table public.push_subscriptions (
  id          uuid primary key default gen_random_uuid(),
  member_id   uuid not null references public.members (id) on delete cascade,
  endpoint    text not null unique,
  p256dh      text not null,
  auth        text not null,
  user_agent  text,
  created_at  timestamptz not null default now()
);
create index push_subscriptions_member on public.push_subscriptions (member_id);
alter table public.push_subscriptions enable row level security;
create policy "read own"   on public.push_subscriptions for select to authenticated using (member_id = public.current_member_id());
create policy "delete own" on public.push_subscriptions for delete to authenticated using (member_id = public.current_member_id());
create policy "admin read" on public.push_subscriptions for select to authenticated using (public.is_admin());
revoke all on public.push_subscriptions from anon;

create table public.notification_log (
  id         bigint generated always as identity primary key,
  kind       text not null,                 -- signup1, signup2, swish, annual, startlist, startlist_change, test
  ref        text not null,                 -- what it was about (round, season, start list version)
  round_id   uuid references public.rounds (id) on delete cascade,
  member_id  uuid not null references public.members (id) on delete cascade,
  channel    text not null,                 -- push, email, failed
  detail     text,
  sent_at    timestamptz not null default now(),
  unique (kind, ref, member_id)
);
create index notification_log_round on public.notification_log (round_id, member_id);
alter table public.notification_log enable row level security;
create policy "admin read" on public.notification_log for select to authenticated using (public.is_admin());
revoke all on public.notification_log from anon;

-- When did a player's place in the start list last change?
alter table public.startlist add column changed_at timestamptz not null default now();

create function public.startlist_touch()
returns trigger
language plpgsql
as $$
begin
  if new.group_no is distinct from old.group_no or new.team is distinct from old.team then
    new.changed_at := now();
  end if;
  return new;
end;
$$;
create trigger startlist_touch before update on public.startlist
  for each row execute function public.startlist_touch();

-- ---------------------------------------------------------------------------
-- Functions for the member app's job (/api/jobs). They all need the job key.
-- ---------------------------------------------------------------------------
create function public.check_job_key(p_key text)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_key is null or not exists (select 1 from public.app_private where job_key = p_key) then
    raise exception 'wrong job key' using errcode = '42501';
  end if;
end;
$$;

-- Everything the job needs to send: push keys, e-mail server, links
create function public.job_config(p_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.check_job_key(p_key);
  return (
    select jsonb_build_object(
      'vapid_public', p.vapid_public, 'vapid_private', p.vapid_private,
      'smtp_host', p.smtp_host, 'smtp_port', p.smtp_port, 'smtp_user', p.smtp_user,
      'smtp_pass', p.smtp_pass, 'smtp_from', p.smtp_from,
      'member_app_url', s.member_app_url, 'swish_number', s.swish_number,
      'swish_payee_name', s.swish_payee_name, 'timezone', s.timezone,
      'reminders_mode', s.reminders_mode)
    from public.app_private p, public.app_settings s);
end;
$$;

-- The push keys are created once by the app; later calls keep the first pair
create function public.store_vapid_keys(p_key text, p_public text, p_private text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.check_job_key(p_key);
  update public.app_private set vapid_public = p_public, vapid_private = p_private where vapid_public is null;
  return (select jsonb_build_object('vapid_public', vapid_public, 'vapid_private', vapid_private) from public.app_private);
end;
$$;

-- The public half of the push key: the phone needs it to subscribe
create function public.vapid_public_key()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select vapid_public from public.app_private;
$$;

-- A member turns push on for this device
create function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_user_agent text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member uuid := public.current_member_id();
begin
  if v_member is null then
    raise exception 'not a member' using errcode = '42501';
  end if;
  insert into public.push_subscriptions (member_id, endpoint, p256dh, auth, user_agent)
  values (v_member, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 300))
  on conflict (endpoint) do update
     set member_id = excluded.member_id, p256dh = excluded.p256dh, auth = excluded.auth,
         user_agent = excluded.user_agent, created_at = now();
end;
$$;

-- The push service said the device is gone: forget it
create function public.remove_push_subscription(p_key text, p_endpoint text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.check_job_key(p_key);
  delete from public.push_subscriptions where endpoint = p_endpoint;
end;
$$;

-- One recipient's contact data (for a test message)
create function public.job_recipient(p_key text, p_member uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.check_job_key(p_key);
  return (
    select jsonb_build_object(
      'member_id', m.id, 'full_name', m.full_name, 'language', m.language, 'email', c.email,
      'subscriptions', coalesce((select jsonb_agg(jsonb_build_object('endpoint', ps.endpoint, 'p256dh', ps.p256dh, 'auth', ps.auth))
                                   from public.push_subscriptions ps where ps.member_id = m.id), '[]'::jsonb))
    from public.members m
    left join public.member_contacts c on c.member_id = m.id
    where m.id = p_member);
end;
$$;

-- Who should get which message right now?
create function public.jobs_due(p_key text)
returns table (
  kind          text,
  ref           text,
  round_id      uuid,
  member_id     uuid,
  full_name     text,
  language      text,
  email         text,
  subscriptions jsonb,
  play_date     date,
  title_en      text,
  title_sv      text,
  signup_closes_at timestamptz,
  tee_time      time,
  ball          int,
  amount        int
)
language plpgsql
security definer
set search_path = public
as $$
declare
  s  public.app_settings;
begin
  perform public.check_job_key(p_key);
  update public.app_private set last_run_at = now() where id;
  select * into s from public.app_settings where id;
  if s.reminders_mode = 'off' then
    return;
  end if;

  return query
  with rr as (                       -- rounds around now
    select r.id, r.play_date, r.title_en, r.title_sv, r.kind, r.signup_closes_at,
           r.startlist_published_at,
           coalesce(r.start_time, se.first_tee_time) as first_tee,
           ((r.play_date + coalesce(r.start_time, se.first_tee_time)) at time zone s.timezone) as starts_at,
           coalesce(r.fee, se.round_fee) as fee,
           se.tee_interval_minutes
      from public.rounds r
      join public.seasons se on se.id = r.season_id
     where not r.cancelled
       and r.play_date between (now() at time zone s.timezone)::date - 1
                           and (now() at time zone s.timezone)::date + 21
  ),
  last_sl as (                       -- last start list message per player and round
    select l.round_id, l.member_id, max(l.sent_at) as sent_at
      from public.notification_log l
     where l.kind in ('startlist', 'startlist_change')
     group by l.round_id, l.member_id
  ),
  cand as (
    -- Sign-up reminders: no answer yet
    select 'signup1'::text as kind, rr.id::text as ref, rr.id as round_id, m.id as member_id, null::int as amount
      from rr cross join public.members m
     where rr.kind = 'competition'
       and now() >= rr.signup_closes_at - make_interval(hours => s.reminder_signup1_hours)
       and now() <  rr.signup_closes_at - make_interval(hours => least(s.reminder_signup2_hours, s.reminder_signup1_hours - 1))
       and not exists (select 1 from public.signups sg where sg.round_id = rr.id and sg.member_id = m.id)
    union all
    select 'signup2', rr.id::text, rr.id, m.id, null
      from rr cross join public.members m
     where rr.kind = 'competition'
       and now() >= rr.signup_closes_at - make_interval(hours => s.reminder_signup2_hours)
       and now() <  rr.signup_closes_at
       and not exists (select 1 from public.signups sg where sg.round_id = rr.id and sg.member_id = m.id)
    union all
    -- Swish on the round day: signed up, payment not marked
    select 'swish', rr.id::text, rr.id, sg.member_id, rr.fee
      from rr join public.signups sg on sg.round_id = rr.id and sg.attending
     where rr.kind = 'competition' and rr.fee > 0
       and now() >= ((rr.play_date + s.reminder_swish_time) at time zone s.timezone)
       and now() <  rr.starts_at
       and not exists (select 1 from public.payments p
                        where p.round_id = rr.id and p.member_id = sg.member_id
                          and (p.marked_paid_at is not null or p.verified_at is not null))
    union all
    -- Annual fee: from N days before it is due (or 15 March) until it is due (or 30 April)
    select 'annual', se.id::text, null::uuid, m.id, se.annual_fee
      from public.seasons se cross join public.members m
     where se.is_current and se.annual_fee > 0
       and now() >= ((coalesce(se.annual_fee_due - s.reminder_annual_days, make_date(se.year, 3, 15))
                      + s.reminder_annual_time) at time zone s.timezone)
       and (now() at time zone s.timezone)::date <= coalesce(se.annual_fee_due, make_date(se.year, 4, 30))
       and not exists (select 1 from public.payments p
                        where p.season_id = se.id and p.member_id = m.id and p.kind = 'annual'
                          and (p.marked_paid_at is not null or p.verified_at is not null))
    union all
    -- Start list published (5 minutes after publishing, in case the admin changes their mind)
    select 'startlist', rr.id::text || '@' || extract(epoch from rr.startlist_published_at)::bigint,
           rr.id, sl.member_id, null
      from rr join public.startlist sl on sl.round_id = rr.id
      left join last_sl ls on ls.round_id = rr.id and ls.member_id = sl.member_id
     where rr.startlist_published_at is not null
       and rr.startlist_published_at < now() - interval '5 minutes'
       and now() < rr.starts_at
       and ls.sent_at is null
    union all
    -- Start list changed: your ball changed since your last message (and the
    -- admin has stopped editing for 5 minutes)
    select 'startlist_change', rr.id::text || '@' || extract(epoch from ch.last_change)::bigint,
           rr.id, sl.member_id, null
      from rr
      join (select x.round_id, max(x.changed_at) as last_change
              from public.startlist x group by x.round_id) ch on ch.round_id = rr.id
      join public.startlist sl on sl.round_id = rr.id
      join last_sl ls on ls.round_id = rr.id and ls.member_id = sl.member_id
     where rr.startlist_published_at is not null
       and ch.last_change < now() - interval '5 minutes'
       and now() < rr.starts_at
       and exists (select 1 from public.startlist g
                    where g.round_id = rr.id and g.group_no = sl.group_no
                      and g.changed_at > greatest(ls.sent_at, rr.startlist_published_at))
  ),
  balls as (                         -- ball number and tee time as the app shows them
    select x.round_id, x.member_id, dense_rank() over (partition by x.round_id order by x.group_no)::int as ball
      from public.startlist x
     where x.round_id in (select rr.id from rr)
  )
  select c.kind, c.ref, c.round_id, m.id, m.full_name, m.language, mc.email,
         coalesce((select jsonb_agg(jsonb_build_object('endpoint', ps.endpoint, 'p256dh', ps.p256dh, 'auth', ps.auth))
                     from public.push_subscriptions ps where ps.member_id = m.id), '[]'::jsonb),
         rr.play_date, rr.title_en, rr.title_sv, rr.signup_closes_at,
         case when b.ball is not null then (rr.first_tee + make_interval(mins => (b.ball - 1) * rr.tee_interval_minutes))::time end,
         b.ball,
         c.amount
    from cand c
    join public.members m on m.id = c.member_id and m.active and (s.reminders_mode = 'all' or m.is_admin)
    left join public.member_contacts mc on mc.member_id = m.id
    left join rr on rr.id = c.round_id
    left join balls b on b.round_id = c.round_id and b.member_id = c.member_id
   where not exists (select 1 from public.notification_log l
                      where l.kind = c.kind and l.ref = c.ref and l.member_id = c.member_id)
   order by c.kind, m.full_name;
end;
$$;

-- The job reports what it sent: [{kind, ref, round_id, member_id, channel, detail}]
create function public.log_sent(p_key text, p_entries jsonb)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  n int;
begin
  perform public.check_job_key(p_key);
  insert into public.notification_log (kind, ref, round_id, member_id, channel, detail)
  select e->>'kind', e->>'ref', nullif(e->>'round_id', '')::uuid, (e->>'member_id')::uuid,
         e->>'channel', left(e->>'detail', 500)
    from jsonb_array_elements(p_entries) e
  on conflict (kind, ref, member_id) do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

-- ---------------------------------------------------------------------------
-- Admin functions for the reminder settings page
-- ---------------------------------------------------------------------------
create function public.require_admin()
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'admins only' using errcode = '42501';
  end if;
end;
$$;

-- The job key, so the admin app can ask the member app to run now / send a test
create function public.job_secret()
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  return (select job_key from public.app_private);
end;
$$;

-- E-mail server for reminders. An empty password keeps the saved one.
create function public.set_email_settings(p_host text, p_port int, p_user text, p_pass text, p_from text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  update public.app_private
     set smtp_host = coalesce(nullif(trim(p_host), ''), 'smtp.gmail.com'),
         smtp_port = coalesce(p_port, 465),
         smtp_user = nullif(trim(p_user), ''),
         smtp_pass = coalesce(nullif(replace(p_pass, ' ', ''), ''), smtp_pass),
         smtp_from = nullif(trim(p_from), '')
   where id;
end;
$$;

-- Status for the settings page (never the password itself)
create function public.jobs_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_cron boolean := false;
begin
  perform public.require_admin();
  begin
    execute 'select exists (select 1 from cron.job where jobname = ''shaggers-jobs'' and active)' into v_cron;
  exception when others then
    v_cron := false;
  end;
  return (
    select jsonb_build_object(
      'smtp_host', smtp_host, 'smtp_port', smtp_port, 'smtp_user', smtp_user, 'smtp_from', smtp_from,
      'has_password', smtp_pass is not null, 'has_push_keys', vapid_public is not null,
      'last_run_at', last_run_at, 'cron_installed', v_cron,
      'push_devices', (select count(*) from public.push_subscriptions),
      'push_members', (select count(distinct member_id) from public.push_subscriptions))
    from public.app_private);
end;
$$;

-- ---------------------------------------------------------------------------
-- The schedule: every 15 minutes the database calls the member app.
-- Needs the Supabase extensions pg_cron and pg_net (both on the free plan).
-- ---------------------------------------------------------------------------
create function public.run_scheduled_jobs()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
  v_key text;
begin
  select s.member_app_url, p.job_key into v_url, v_key
    from public.app_settings s, public.app_private p
   where s.reminders_mode <> 'off';
  if v_url is null then
    return;
  end if;
  execute 'select net.http_post(url := $1, body := ''{}''::jsonb, headers := $2, timeout_milliseconds := 55000)'
    using rtrim(v_url, '/') || '/api/jobs',
          jsonb_build_object('Content-Type', 'application/json', 'x-job-key', v_key);
end;
$$;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_cron with schema pg_catalog;
    create extension if not exists pg_net;
    perform cron.schedule('shaggers-jobs', '*/15 * * * *', 'select public.run_scheduled_jobs()');
  else
    raise notice 'pg_cron/pg_net not available here: the 15-minute schedule was not created';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Cash: expenses + results per round
-- ---------------------------------------------------------------------------
create table public.expenses (
  id          uuid primary key default gen_random_uuid(),
  season_id   uuid not null references public.seasons (id) on delete cascade,
  spent_on    date not null default current_date,
  description text not null check (length(trim(description)) > 0),
  amount      int  not null check (amount >= 0),
  created_at  timestamptz not null default now()
);
create index expenses_season on public.expenses (season_id, spent_on);
alter table public.expenses enable row level security;
create policy "admin all" on public.expenses for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.expenses from anon;

-- Per round: players, money in, pot, BBQ fund share and the winner(s).
-- The day's winner: best front-9 Stableford (on 18-hole days front + back 9;
-- in formats without individual scores the team score), ties: lowest hcp.
create function public.round_results(p_season uuid)
returns table (
  round_id      uuid,
  play_date     date,
  title_en      text,
  title_sv      text,
  holes         int,
  players       int,
  fee           int,
  expected      int,
  marked        int,
  verified      int,
  fund          int,
  pot           int,
  winner_ids    uuid[],
  winner_names  text,
  winner_points int
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  return query
  with rd as (
    select r.id, r.play_date, r.title_en, r.title_sv, r.holes,
           coalesce(r.fee, se.round_fee) as fee, se.cash_deduction,
           coalesce(f.individual_scores, true) as individual
      from public.rounds r
      join public.seasons se on se.id = r.season_id
      left join public.game_formats f on f.id = r.format_id
     where r.season_id = p_season and r.kind = 'competition' and not r.cancelled
  ),
  day_scores as (                    -- the day's competition score per player
    select sc.round_id, sc.member_id,
           sum(sc.net_points)::int as pts,
           coalesce(min(sc.hcp), min(m.hcp)) as hcp
      from public.scores sc
      join rd on rd.id = sc.round_id
      join public.members m on m.id = sc.member_id
     where sc.status = 'confirmed'
       and case when not rd.individual then sc.part = 'team'
                when rd.holes = 18     then sc.part in ('front9', 'back9')
                else sc.part = 'front9' end
     group by sc.round_id, sc.member_id, rd.holes, rd.individual
    having not rd.individual or rd.holes is distinct from 18 or count(*) = 2   -- 18 holes: both halves
  ),
  ranked as (
    select d.*, rank() over (partition by d.round_id order by d.pts desc) as pr,
           rank() over (partition by d.round_id order by d.pts desc, d.hcp asc nulls last) as hr
      from day_scores d
  ),
  winners as (
    select k.round_id,
           array_agg(k.member_id order by m.full_name) as ids,
           string_agg(m.full_name, ' & ' order by m.full_name) as names,
           max(k.pts)::int as pts
      from ranked k
      join public.members m on m.id = k.member_id
      join rd on rd.id = k.round_id
     where (rd.individual and k.hr = 1) or (not rd.individual and k.pr = 1)
     group by k.round_id
  ),
  money as (
    select p.round_id,
           sum(p.amount) filter (where p.marked_paid_at is not null or p.verified_at is not null)::int as marked,
           sum(p.amount) filter (where p.verified_at is not null)::int as verified
      from public.payments p
     where p.kind = 'round' and p.round_id in (select rd.id from rd)
     group by p.round_id
  ),
  att as (
    select sg.round_id, count(*)::int as n
      from public.signups sg
     where sg.attending and sg.round_id in (select rd.id from rd)
     group by sg.round_id
  )
  select rd.id, rd.play_date, rd.title_en, rd.title_sv, rd.holes,
         coalesce(att.n, 0), rd.fee, coalesce(att.n, 0) * rd.fee,
         coalesce(money.marked, 0), coalesce(money.verified, 0),
         least(rd.cash_deduction, coalesce(att.n, 0) * rd.fee),
         greatest(coalesce(att.n, 0) * rd.fee - rd.cash_deduction, 0),
         w.ids, w.names, w.pts
    from rd
    left join att   on att.round_id = rd.id
    left join money on money.round_id = rd.id
    left join winners w on w.round_id = rd.id
   order by rd.play_date;
end;
$$;

-- ---------------------------------------------------------------------------
-- Secret special prizes (admin only, never shown to members)
-- ---------------------------------------------------------------------------
create table public.special_prizes (
  id          uuid primary key default gen_random_uuid(),
  season_id   uuid not null references public.seasons (id) on delete cascade,
  name        text not null check (length(trim(name)) > 0),
  description text,
  winner_id   uuid references public.members (id) on delete set null,
  sort_order  int  not null default 0,
  created_at  timestamptz not null default now()
);
alter table public.special_prizes enable row level security;
-- Only admins. Members have no policy, so they read nothing; anon has no rights at all.
create policy "admin all" on public.special_prizes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.special_prizes from anon;

-- Facts per member to help pick winners
create function public.prize_stats(p_season uuid)
returns table (
  member_id       uuid,
  full_name       text,
  signed_up       int,    -- rounds said yes to (played or upcoming)
  rounds_played   int,    -- rounds with a confirmed score
  nines           int,    -- confirmed 9-hole scores
  best_nine       int,
  avg_nine        numeric,
  worst_nine      int,
  best_eighteen   int,    -- best front + back 9 on an 18-hole day
  back_nines      int,    -- optional back 9s played
  late_signups    int,
  wins            int
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  return query
  with sc as (
    select s.*, r.holes, r.play_date
      from public.scores s
      join public.rounds r on r.id = s.round_id
     where r.season_id = p_season and s.status = 'confirmed' and not r.cancelled
  ),
  ind as (select * from sc where sc.part in ('front9', 'back9')),
  eighteen as (
    select x.member_id, max(x.pts)::int as best
      from (select ind.member_id, ind.round_id, sum(ind.net_points) as pts
              from ind where ind.holes = 18
             group by ind.member_id, ind.round_id having count(*) = 2) x
     group by x.member_id
  ),
  wins as (
    select unnest(rr.winner_ids) as member_id, count(*)::int as n
      from public.round_results(p_season) rr
     where rr.winner_ids is not null
     group by 1
  )
  select m.id, m.full_name,
         (select count(*)::int from public.signups sg join public.rounds r on r.id = sg.round_id
           where sg.member_id = m.id and sg.attending and r.season_id = p_season and not r.cancelled),
         (select count(distinct sc.round_id)::int from sc where sc.member_id = m.id),
         (select count(*)::int from ind where ind.member_id = m.id),
         (select max(ind.net_points)::int from ind where ind.member_id = m.id),
         (select round(avg(ind.net_points), 1) from ind where ind.member_id = m.id),
         (select min(ind.net_points)::int from ind where ind.member_id = m.id),
         e.best,
         (select count(*)::int from ind where ind.member_id = m.id and ind.part = 'back9' and ind.holes = 9),
         (select count(*)::int from public.signups sg join public.rounds r on r.id = sg.round_id
           where sg.member_id = m.id and sg.attending and sg.is_late and r.season_id = p_season),
         coalesce(w.n, 0)
    from public.members m
    left join eighteen e on e.member_id = m.id
    left join wins w on w.member_id = m.id
   where m.active
   order by m.full_name;
end;
$$;

-- ---------------------------------------------------------------------------
-- Who may call what. (New functions get EXECUTE for everyone by default, so
-- take it away first and give it back only where it is meant.)
-- ---------------------------------------------------------------------------
revoke all on function public.check_job_key(text)                          from public, anon, authenticated;
revoke all on function public.run_scheduled_jobs()                         from public, anon, authenticated;
revoke all on function public.job_config(text)                             from public, anon, authenticated;
revoke all on function public.store_vapid_keys(text, text, text)           from public, anon, authenticated;
revoke all on function public.remove_push_subscription(text, text)         from public, anon, authenticated;
revoke all on function public.job_recipient(text, uuid)                    from public, anon, authenticated;
revoke all on function public.jobs_due(text)                               from public, anon, authenticated;
revoke all on function public.log_sent(text, jsonb)                        from public, anon, authenticated;
revoke all on function public.vapid_public_key()                           from public, anon, authenticated;
revoke all on function public.save_push_subscription(text, text, text, text) from public, anon, authenticated;
revoke all on function public.require_admin()                              from public, anon, authenticated;
revoke all on function public.job_secret()                                 from public, anon, authenticated;
revoke all on function public.set_email_settings(text, int, text, text, text) from public, anon, authenticated;
revoke all on function public.jobs_status()                                from public, anon, authenticated;
revoke all on function public.round_results(uuid)                          from public, anon, authenticated;
revoke all on function public.prize_stats(uuid)                            from public, anon, authenticated;

-- The job runs without a login; these check the job key themselves
grant execute on function public.job_config(text), public.store_vapid_keys(text, text, text),
  public.remove_push_subscription(text, text), public.job_recipient(text, uuid),
  public.jobs_due(text), public.log_sent(text, jsonb) to anon, authenticated;
-- Members
grant execute on function public.vapid_public_key(), public.save_push_subscription(text, text, text, text) to authenticated;
-- Admins (checked inside)
grant execute on function public.require_admin(), public.job_secret(), public.set_email_settings(text, int, text, text, text),
  public.jobs_status(), public.round_results(uuid), public.prize_stats(uuid) to authenticated;
