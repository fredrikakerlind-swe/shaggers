-- =============================================================================
-- Scores by flight, published results and the WhatsApp summary
--
--  * Each flight (ball) logs its own scores after the round: any player in the
--    flight can enter the points for everybody in it (usually the one who kept
--    Golf Gamebook). submit_flight_scores() checks that the players really are
--    in the caller's flight. Confirmed scores can no longer be changed.
--  * A player whose score was logged by someone else gets a notification
--    ("Kurt logged 17 points for you - correct?"), so mistakes are caught early.
--  * publish_results(): the admin confirms every score of the round in one go,
--    optionally gives the late-Swish deduction automatically, and publishes.
--    Members then get a notification with the winner.
--  * game_formats.unassisted: formats where you get no help (no team, no
--    string, no extra points). Their points make up the "Highest Unassisted
--    Score" in prize_stats().
--  * season_hcp: exact handicaps at the start and end of the season (from
--    Min Golf), for "Most Improved". When empty, the first and last handicap
--    logged with a score is used. prize_stats() gives the change in percent.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- New columns and table
-- ---------------------------------------------------------------------------
alter table public.game_formats add column unassisted boolean not null default false;
update public.game_formats set unassisted = true
 where scoring = 'individual' and not double_points_net_birdie
   and name_en in ('Stableford', 'Red Tees', 'White Tees');

alter table public.scores add column submitted_by uuid references public.members (id) on delete set null;
alter table public.rounds add column results_published_at timestamptz;

create table public.season_hcp (
  season_id  uuid not null references public.seasons (id) on delete cascade,
  member_id  uuid not null references public.members (id) on delete cascade,
  hcp_start  numeric(4, 1) check (hcp_start between -10 and 54),
  hcp_end    numeric(4, 1) check (hcp_end between -10 and 54),
  primary key (season_id, member_id)
);
alter table public.season_hcp enable row level security;
create policy "admin all" on public.season_hcp for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.season_hcp from anon;

-- ---------------------------------------------------------------------------
-- Scores: remember who logged a score
-- ---------------------------------------------------------------------------
create or replace function public.guard_scores()
returns trigger
language plpgsql
as $$
declare
  v_round  public.rounds;
  v_format public.game_formats;
begin
  select * into v_round from public.rounds where id = new.round_id;
  select * into v_format from public.game_formats where id = v_round.format_id;

  if v_round.kind <> 'competition' then
    raise exception 'No scores for this event';
  end if;
  if new.part = 'team' and coalesce(v_format.scoring, 'individual') <> 'team' then
    raise exception 'This round is not a team format';
  end if;
  if new.part = 'front9' and v_format.id is not null and not v_format.individual_scores then
    raise exception 'This format has no individual front-9 score';
  end if;

  if public.is_app_user() and not public.is_admin() then
    if tg_op = 'UPDATE' then
      if old.status = 'confirmed' then
        raise exception 'This score is already confirmed' using errcode = '42501';
      end if;
      new.member_id := old.member_id;
      new.round_id  := old.round_id;
      new.part      := old.part;
      new.penalty   := old.penalty;
    else
      new.member_id := public.current_member_id();
      new.penalty   := 0;
    end if;
    if v_round.play_date > (now() at time zone 'Europe/Stockholm')::date then
      raise exception 'You cannot log a score before the round is played';
    end if;
    new.status       := 'submitted';
    new.confirmed_at := null;
    new.confirmed_by := null;
    new.submitted_at := now();
    new.submitted_by := public.current_member_id();
  else
    if tg_op = 'INSERT' then
      new.submitted_by := coalesce(new.submitted_by, public.current_member_id());
    end if;
    if new.status = 'confirmed' and (tg_op = 'INSERT' or old.status <> 'confirmed') then
      new.confirmed_at := coalesce(new.confirmed_at, now());
      new.confirmed_by := coalesce(new.confirmed_by, public.current_member_id());
    elsif new.status = 'submitted' then
      new.confirmed_at := null;
      new.confirmed_by := null;
    end if;
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- The caller's flight for a round, with everybody's scores so far.
-- Empty when the start list is not published or the caller is not in it.
-- ---------------------------------------------------------------------------
create function public.flight_scores(p_round uuid)
returns table (
  member_id  uuid,
  full_name  text,
  is_me      boolean,
  first      boolean,     -- first in the flight: usually the one who logs the scores
  team       text,
  last_hcp   numeric,     -- last handicap logged with a score this season (to fill in)
  scores     jsonb        -- [{part, points, hcp, status, penalty, by}]
)
language sql
stable
security definer
set search_path = public
as $$
  with me as (select public.current_member_id() as id),
  r as (select * from public.rounds where id = p_round and startlist_published_at is not null),
  mine as (
    select sl.group_no from public.startlist sl, me, r
     where sl.round_id = r.id and sl.member_id = me.id
  ),
  flight as (
    select sl.* from public.startlist sl, mine, r
     where sl.round_id = r.id and sl.group_no = mine.group_no
  )
  select f.member_id, m.full_name, f.member_id = (select id from me),
         f.position = (select min(x.position) from flight x),
         f.team,
         (select sc.hcp from public.scores sc join public.rounds rr on rr.id = sc.round_id
           where sc.member_id = f.member_id and sc.hcp is not null
             and rr.season_id = (select season_id from r)
           order by rr.play_date desc, sc.submitted_at desc limit 1),
         coalesce((select jsonb_agg(jsonb_build_object(
                     'part', sc.part, 'points', sc.points, 'hcp', sc.hcp, 'status', sc.status,
                     'penalty', sc.penalty, 'by', b.full_name))
                     from public.scores sc left join public.members b on b.id = sc.submitted_by
                    where sc.round_id = p_round and sc.member_id = f.member_id), '[]'::jsonb)
    from flight f
    join public.members m on m.id = f.member_id
   order by f.team nulls first, f.position, m.full_name;
$$;

-- ---------------------------------------------------------------------------
-- Log scores for your flight: [{member_id, part, points, hcp}]
-- points empty = remove that score. Confirmed scores are left alone.
-- Returns how many scores were saved or removed.
-- ---------------------------------------------------------------------------
create function public.submit_flight_scores(p_round uuid, p_entries jsonb)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me     uuid := public.current_member_id();
  v_round  public.rounds;
  v_group  int;
  e        jsonb;
  v_member uuid;
  v_part   text;
  v_points int;
  v_hcp    numeric;
  v_old    public.scores;
  v_has    boolean;
  n        int := 0;
begin
  if v_me is null then
    raise exception 'Only members can log scores' using errcode = '42501';
  end if;
  select * into v_round from public.rounds where id = p_round;
  if not found or v_round.kind <> 'competition' or v_round.cancelled then
    raise exception 'No scores for this event';
  end if;
  if v_round.play_date > (now() at time zone 'Europe/Stockholm')::date then
    raise exception 'You cannot log a score before the round is played';
  end if;
  if v_round.startlist_published_at is not null then
    select sl.group_no into v_group from public.startlist sl where sl.round_id = p_round and sl.member_id = v_me;
  end if;

  for e in select * from jsonb_array_elements(coalesce(p_entries, '[]'::jsonb)) loop
    v_member := (e->>'member_id')::uuid;
    v_part   := e->>'part';
    if v_part not in ('front9', 'back9', 'team') then
      raise exception 'Unknown score part';
    end if;
    if v_member is distinct from v_me and not exists (
         select 1 from public.startlist sl
          where sl.round_id = p_round and sl.member_id = v_member and sl.group_no = v_group) then
      raise exception 'You can only log scores for players in your own flight' using errcode = '42501';
    end if;

    select * into v_old from public.scores sc
     where sc.round_id = p_round and sc.member_id = v_member and sc.part = v_part;
    v_has := found;
    if v_has and v_old.status = 'confirmed' then
      continue;
    end if;

    v_points := nullif(trim(e->>'points'), '')::int;
    v_hcp    := nullif(replace(trim(e->>'hcp'), ',', '.'), '')::numeric;
    if v_points is null then
      if v_has then
        delete from public.scores where id = v_old.id;
        n := n + 1;
      end if;
      continue;
    end if;
    if v_has and v_old.points = v_points and v_old.hcp is not distinct from v_hcp then
      continue;   -- unchanged: keep who logged it and when
    end if;

    insert into public.scores (round_id, member_id, part, points, hcp, status, submitted_by, submitted_at)
    values (p_round, v_member, v_part, v_points, v_hcp, 'submitted', v_me, now())
    on conflict (round_id, member_id, part) do update
      set points = excluded.points, hcp = excluded.hcp, status = 'submitted',
          submitted_by = excluded.submitted_by, submitted_at = excluded.submitted_at;
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- ---------------------------------------------------------------------------
-- Who has not Swished before tee off (signed up, no payment marked or
-- verified before the first tee time). Used for the late-Swish deduction.
-- ---------------------------------------------------------------------------
create function public.late_payers(p_round uuid)
returns table (member_id uuid, full_name text)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform public.require_admin();
  return query
  select m.id, m.full_name
    from public.rounds r
    join public.seasons se on se.id = r.season_id
    join public.signups sg on sg.round_id = r.id and sg.attending
    join public.members m on m.id = sg.member_id
   where r.id = p_round
     and coalesce(r.fee, se.round_fee) > 0
     and not exists (
       select 1 from public.payments p
        where p.round_id = r.id and p.member_id = sg.member_id
          and least(p.marked_paid_at, p.verified_at)
              < ((r.play_date + coalesce(r.start_time, se.first_tee_time))
                 at time zone (select timezone from public.app_settings where id)))
   order by m.full_name;
end;
$$;

-- ---------------------------------------------------------------------------
-- Publish the results: confirm every logged score of the round, optionally
-- give the late-Swish deduction (on the day's score), and mark the round as
-- published. Can be run again (e.g. after a late score); the deduction is
-- never given twice.
-- ---------------------------------------------------------------------------
create function public.publish_results(p_round uuid, p_penalties boolean default true)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_part text;
  v_pen  int;
begin
  perform public.require_admin();
  select case when coalesce(f.individual_scores, true) then 'front9' else 'team' end,
         se.late_payment_penalty
    into v_part, v_pen
    from public.rounds r
    join public.seasons se on se.id = r.season_id
    left join public.game_formats f on f.id = r.format_id
   where r.id = p_round and r.kind = 'competition';
  if v_part is null then
    raise exception 'No results for this event';
  end if;

  if p_penalties and v_pen > 0 then
    update public.scores sc
       set penalty = v_pen
     where sc.round_id = p_round
       and sc.part = v_part
       and sc.penalty = 0
       and sc.status = 'submitted'
       and sc.member_id in (select lp.member_id from public.late_payers(p_round) lp);
  end if;

  update public.scores set status = 'confirmed'
   where round_id = p_round and status = 'submitted';
  update public.rounds set results_published_at = now() where id = p_round;
end;
$$;

-- ---------------------------------------------------------------------------
-- round_results() without the admin check, for the scheduled job (results
-- notification). Not callable by app users.
-- ---------------------------------------------------------------------------
create function public.round_results_core(p_season uuid)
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

create or replace function public.round_results(p_season uuid)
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
  return query select * from public.round_results_core(p_season);
end;
$$;

-- ---------------------------------------------------------------------------
-- Scheduled messages: two new kinds
--   score_check  - someone else logged your score: please check it
--   results      - the results of a round are published (with the winner)
-- New column "extra": who logged the score / the winner.
-- ---------------------------------------------------------------------------
drop function public.jobs_due(text);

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
           r.startlist_published_at, r.results_published_at,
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
-- Prize facts: unassisted total and handicap change in percent
-- ---------------------------------------------------------------------------
drop function public.prize_stats(uuid);

create function public.prize_stats(p_season uuid)
returns table (
  member_id        uuid,
  full_name        text,
  signed_up        int,
  rounds_played    int,
  nines            int,
  best_nine        int,
  avg_nine         numeric,
  worst_nine       int,
  best_eighteen    int,
  back_nines       int,
  late_signups     int,
  wins             int,
  season_total     int,
  qualified        boolean,
  unassisted_total int,     -- all points from formats without help (no team, string, extra points)
  hcp_start        numeric, -- season_hcp, else the first handicap logged with a score
  hcp_end          numeric, -- season_hcp, else the last one
  hcp_change       numeric, -- end - start: negative = improved
  hcp_change_pct   numeric  -- improvement in percent of the start handicap: higher = better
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
    select s.*, r.holes, r.play_date, coalesce(f.unassisted, false) as unassisted
      from public.scores s
      join public.rounds r on r.id = s.round_id
      left join public.game_formats f on f.id = r.format_id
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
  board as (
    select d.member_id,
           sum(d.net_points) filter (where d.counting)::int as total,
           count(*) filter (where d.counting) >= max(se.best_scores_count) as qualified
      from public.score_details d
      join public.seasons se on se.id = d.season_id
     where d.season_id = p_season and d.status = 'confirmed'
     group by d.member_id
  ),
  hcps as (
    select x.member_id,
           (array_agg(x.hcp order by x.play_date, x.submitted_at))[1] as first_hcp,
           (array_agg(x.hcp order by x.play_date desc, x.submitted_at desc))[1] as last_hcp
      from sc x
     where x.hcp is not null
     group by x.member_id
  ),
  hc as (
    select m.id as member_id,
           coalesce(o.hcp_start, h.first_hcp) as h0,
           coalesce(o.hcp_end, h.last_hcp) as h1
      from public.members m
      left join hcps h on h.member_id = m.id
      left join public.season_hcp o on o.member_id = m.id and o.season_id = p_season
  ),
  wins as (
    select unnest(rr.winner_ids) as member_id, count(*)::int as n
      from public.round_results_core(p_season) rr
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
         coalesce(w.n, 0),
         bd.total,
         coalesce(bd.qualified, false),
         (select sum(ind.net_points)::int from ind where ind.member_id = m.id and ind.unassisted),
         hc.h0,
         hc.h1,
         hc.h1 - hc.h0,
         case when hc.h0 > 0 then round((hc.h0 - hc.h1) / hc.h0 * 100, 1) end
    from public.members m
    left join board bd on bd.member_id = m.id
    left join hc on hc.member_id = m.id
    left join eighteen e on e.member_id = m.id
    left join wins w on w.member_id = m.id
   where m.active
   order by m.full_name;
end;
$$;

-- Notes on the two prizes, now that the app can count them
update public.special_prizes
   set description = 'Sum of all points from rounds without help: no team points, no string, no double points (3 Club), no Better Ball. Which formats count is set per format ("Unassisted") under Settings > Formats. See the "Unassisted" column below.'
 where name = 'Highest Unassisted Score';
update public.special_prizes
   set description = 'Biggest handicap drop in percent, from the start of the season to after the last Shaggers round in October. See the "Hcp %" column below. For exact handicaps from Min Golf, fill in "Exact handicap" below; otherwise the first and last handicap logged with a score are used.'
 where name = 'Most Improved';

-- ---------------------------------------------------------------------------
-- Who may call what
-- ---------------------------------------------------------------------------
revoke all on function public.round_results_core(uuid)              from public, anon, authenticated;
revoke all on function public.round_results(uuid)                   from public, anon, authenticated;
revoke all on function public.jobs_due(text)                        from public, anon, authenticated;
revoke all on function public.prize_stats(uuid)                     from public, anon, authenticated;
revoke all on function public.flight_scores(uuid)                   from public, anon, authenticated;
revoke all on function public.submit_flight_scores(uuid, jsonb)     from public, anon, authenticated;
revoke all on function public.late_payers(uuid)                     from public, anon, authenticated;
revoke all on function public.publish_results(uuid, boolean)        from public, anon, authenticated;

grant execute on function public.jobs_due(text) to anon, authenticated;
grant execute on function public.round_results(uuid), public.prize_stats(uuid),
                          public.flight_scores(uuid), public.submit_flight_scores(uuid, jsonb),
                          public.late_payers(uuid), public.publish_results(uuid, boolean)
  to authenticated;
