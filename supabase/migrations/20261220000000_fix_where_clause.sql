-- =============================================================================
-- Fix for step 4: Supabase refuses UPDATE statements without a WHERE clause
-- (the safeupdate setting), also inside functions. Saving the e-mail settings
-- failed with "UPDATE requires a WHERE clause", and so would the reminder job.
-- Same two functions as before, now with "where id" (the single settings row).
-- =============================================================================

create or replace function public.set_email_settings(p_host text, p_port int, p_user text, p_pass text, p_from text)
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

create or replace function public.jobs_due(p_key text)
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
