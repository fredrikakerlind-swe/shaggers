-- =============================================================================
-- Odd number of players in a pairs round (Greensome, Better Ball ...)
--
-- Pairs need an even number. Today Peter posts "guys, we need another player"
-- and otherwise someone has to sit out: a volunteer, or else the one who
-- signed up last.
--   * signups.can_sit_out   - "I can sit out if we end up odd" (the member)
--   * signups.attending_since - when the player last said yes (who was last)
--   * signups.sat_out       - asked to sit out by the admin: no fee
--   * rounds.player_request_at - the admin asked for one more player
--   * sit_out_candidate()   - a volunteer first, else the last to sign up
--   * sit_out()             - takes the player out and rebalances the balls
--   * request_player()      - notification "we need one more player"
--   * the draw with an odd number in pairs: only ONE player without a partner
--     (9 = 2,3,4 instead of 3,3,3 with three lone players)
-- Late cancellations and sitting out cost nothing (fee only for attending).
-- =============================================================================

alter table public.signups add column can_sit_out boolean not null default false;
alter table public.signups add column sat_out boolean not null default false;
alter table public.signups add column attending_since timestamptz;
update public.signups set attending_since = created_at where attending;
alter table public.rounds add column player_request_at timestamptz;

-- Members cannot set "cancelled late" or "sat out" themselves
create or replace function public.guard_signups()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  if public.is_app_user() and not public.is_admin() then
    new.member_id := public.current_member_id();
    if tg_op = 'INSERT' then
      new.is_late := false;
      new.cancelled_late := false;
      new.sat_out := false;
    else
      new.is_late := old.is_late;
      new.cancelled_late := old.cancelled_late;
      new.sat_out := old.sat_out;
    end if;
  end if;
  if new.attending then
    new.cancelled_late := false;
    new.sat_out := false;
    if tg_op = 'INSERT' or not old.attending or old.attending_since is null then
      new.attending_since := now();
    end if;
  else
    new.can_sit_out := false;
  end if;
  return new;
end;
$$;

-- Group sizes: pairs with an odd number get exactly one threeball (2 + 1)
create or replace function public.startlist_group_sizes(n int, pairs boolean default false)
returns int[]
language plpgsql
immutable
as $$
declare
  g int;
  fours int;
begin
  if n <= 0 then return '{}'; end if;
  if n <= 4 then return array[n]; end if;
  if n = 5 then return array[2, 3]; end if;
  if pairs and n % 4 = 2 then
    return array[2] || array_fill(4, array[n / 4]);
  end if;
  if pairs and n % 4 = 3 then                  -- 7 = 3,4   11 = 3,4,4
    return array[3] || array_fill(4, array[n / 4]);
  end if;
  if pairs and n % 4 = 1 then                  -- 9 = 2,3,4   13 = 2,3,4,4
    return array[2, 3] || array_fill(4, array[(n - 5) / 4]);
  end if;
  g := ceil(n / 4.0);
  fours := n - 3 * g;
  return array_fill(3, array[g - fours]) || array_fill(4, array[fours]);
end;
$$;

-- Who should sit out: a volunteer first, otherwise the one who signed up last
-- (latest "yes"). Admin only.
create function public.sit_out_candidate(p_round uuid)
returns table (member_id uuid, full_name text, volunteer boolean, since timestamptz)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  return query
  select sg.member_id, m.full_name, sg.can_sit_out, coalesce(sg.attending_since, sg.created_at)
    from public.signups sg
    join public.members m on m.id = sg.member_id
   where sg.round_id = p_round and sg.attending
   order by sg.can_sit_out desc, coalesce(sg.attending_since, sg.created_at) desc
   limit 1;
end;
$$;

-- Take a player out of the round (no fee) and rebalance the balls. Admin only.
create function public.sit_out(p_round uuid, p_member uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  update public.signups
     set attending = false, sat_out = true
   where round_id = p_round and member_id = p_member and attending;
  if not found then
    raise exception 'Not signed up';
  end if;
  if exists (select 1 from public.startlist where round_id = p_round) then
    perform public.rebalance_startlist(p_round);
  end if;
end;
$$;

-- "We need one more player": notification to members who are not playing
create function public.request_player(p_round uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  update public.rounds set player_request_at = now() where id = p_round;
end;
$$;

-- The member: "I can sit out if we end up with an odd number"
create function public.set_can_sit_out(p_round uuid, p_value boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member uuid := public.current_member_id();
begin
  if v_member is null then
    raise exception 'Not a member' using errcode = '42501';
  end if;
  update public.signups set can_sit_out = coalesce(p_value, false)
   where round_id = p_round and member_id = v_member and attending;
  if not found then
    raise exception 'You are not signed up' using errcode = 'P0001';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Scheduled messages: need_player and sat_out
-- ---------------------------------------------------------------------------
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
  amount        int,
  extra         text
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
    select r.id, r.season_id, r.play_date, r.title_en, r.title_sv, r.kind, r.signup_closes_at,
           r.startlist_published_at, r.results_published_at, r.player_request_at,
           coalesce(r.start_time, se.first_tee_time) as first_tee,
           ((r.play_date + coalesce(r.start_time, se.first_tee_time)) at time zone s.timezone) as starts_at,
           coalesce(r.fee, se.round_fee) as fee,
           se.tee_interval_minutes
      from public.rounds r
      join public.seasons se on se.id = r.season_id
     where not r.cancelled
       and r.play_date between (now() at time zone s.timezone)::date - 7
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
    select 'signup1'::text as kind, rr.id::text as ref, rr.id as round_id, m.id as member_id,
           null::int as amount, null::text as extra
      from rr cross join public.members m
     where rr.kind = 'competition'
       and now() >= rr.signup_closes_at - make_interval(hours => s.reminder_signup1_hours)
       and now() <  rr.signup_closes_at - make_interval(hours => least(s.reminder_signup2_hours, s.reminder_signup1_hours - 1))
       and not exists (select 1 from public.signups sg where sg.round_id = rr.id and sg.member_id = m.id)
    union all
    select 'signup2', rr.id::text, rr.id, m.id, null, null
      from rr cross join public.members m
     where rr.kind = 'competition'
       and now() >= rr.signup_closes_at - make_interval(hours => s.reminder_signup2_hours)
       and now() <  rr.signup_closes_at
       and not exists (select 1 from public.signups sg where sg.round_id = rr.id and sg.member_id = m.id)
    union all
    -- Swish on the round day: signed up, payment not marked
    select 'swish', rr.id::text, rr.id, sg.member_id, rr.fee, null
      from rr join public.signups sg on sg.round_id = rr.id and sg.attending
     where rr.kind = 'competition' and rr.fee > 0
       and now() >= ((rr.play_date + s.reminder_swish_time) at time zone s.timezone)
       and now() <  rr.starts_at
       and not exists (select 1 from public.payments p
                        where p.round_id = rr.id and p.member_id = sg.member_id
                          and (p.marked_paid_at is not null or p.verified_at is not null))
    union all
    -- Annual fee: from N days before it is due (or 15 March) until it is due (or 30 April)
    select 'annual', se.id::text, null::uuid, m.id, se.annual_fee, null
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
           rr.id, sl.member_id, null, null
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
           rr.id, sl.member_id, null, null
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
    union all
    -- Someone else logged your score (5 minutes after the last change): please check it
    select * from (
      select distinct on (sc.round_id, sc.member_id)
             'score_check'::text,
             sc.round_id::text || ':' || sc.member_id::text || '@' || extract(epoch from sc.submitted_at)::bigint,
             sc.round_id, sc.member_id, sc.points, b.full_name
        from public.scores sc
        join rr on rr.id = sc.round_id
        join public.members b on b.id = sc.submitted_by
       where sc.status = 'submitted'
         and sc.submitted_by <> sc.member_id
         and sc.submitted_at < now() - interval '5 minutes'
         and sc.submitted_at > now() - interval '2 days'
       order by sc.round_id, sc.member_id,
                case sc.part when 'front9' then 1 when 'team' then 2 else 3 end
    ) chk
    union all
    -- Results published: everybody gets the winner (once per round)
    select 'results', rr.id::text, rr.id, m.id, res.winner_points,
           res.winner_names
      from rr
      cross join public.members m
      left join lateral (select x.winner_names, x.winner_points
                           from public.round_results_core(rr.season_id) x
                          where x.round_id = rr.id) res on true
     where rr.results_published_at is not null
       and rr.results_published_at < now() - interval '5 minutes'
       and rr.results_published_at > now() - interval '3 days'
    union all
    -- A member cancelled after the deadline: tell the admins (so the balls can be rebalanced)
    select 'late_cancel', rr.id::text || ':' || sg.member_id::text || '@' || extract(epoch from sg.updated_at)::bigint,
           rr.id, adm.id, null, cm.full_name
      from rr
      join public.signups sg on sg.round_id = rr.id and not sg.attending and sg.cancelled_late
      join public.members cm on cm.id = sg.member_id
      cross join public.members adm
     where adm.is_admin
       and sg.updated_at > now() - interval '2 days'
       and now() < rr.starts_at
    union all
    -- Pairs round with an odd number: the admin asks for one more player.
    -- To active members who are not playing, only while still odd.
    select 'need_player', rr.id::text || '@' || extract(epoch from rr.player_request_at)::bigint,
           rr.id, m.id, null, null
      from rr cross join public.members m
     where rr.kind = 'competition'
       and rr.player_request_at > now() - interval '2 days'
       and now() < rr.starts_at
       and public.round_in_pairs(rr.id)
       and (select count(*) from public.signups x where x.round_id = rr.id and x.attending) % 2 = 1
       and not exists (select 1 from public.signups x where x.round_id = rr.id and x.member_id = m.id and x.attending)
    union all
    -- You have been asked to sit out (odd number in a pairs round)
    select 'sat_out', rr.id::text || ':' || sg.member_id::text || '@' || extract(epoch from sg.updated_at)::bigint,
           rr.id, sg.member_id, null, null
      from rr
      join public.signups sg on sg.round_id = rr.id and not sg.attending and sg.sat_out
     where sg.updated_at > now() - interval '2 days'
       and now() < rr.starts_at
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
         c.amount,
         c.extra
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

-- ---------------------------------------------------------------------------
-- Who may call what
-- ---------------------------------------------------------------------------
revoke all on function public.sit_out_candidate(uuid)        from public, anon, authenticated;
revoke all on function public.sit_out(uuid, uuid)            from public, anon, authenticated;
revoke all on function public.request_player(uuid)           from public, anon, authenticated;
revoke all on function public.set_can_sit_out(uuid, boolean) from public, anon, authenticated;
revoke all on function public.jobs_due(text)                 from public, anon, authenticated;
grant execute on function public.jobs_due(text) to anon, authenticated;
grant execute on function public.sit_out_candidate(uuid), public.sit_out(uuid, uuid),
                          public.request_player(uuid), public.set_can_sit_out(uuid, boolean)
  to authenticated;
