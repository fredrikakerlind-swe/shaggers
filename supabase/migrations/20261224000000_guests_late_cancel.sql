-- =============================================================================
-- Guests, late cancellations and keeping the balls right
--
--  * Guests: members.is_guest. Peter adds a guest by name (before or after the
--    draw). A guest plays, is drawn into a ball and can win the day (the pot),
--    but never counts in the Green Jacket table, the leaderboard or the special
--    prizes, gets no messages and cannot log in. Guests are stored as inactive
--    members, so every list of active members leaves them out automatically.
--  * Late cancellation: after the sign-up deadline (and before tee off) a
--    member can cancel in the app. They leave the start list, and the admins
--    get a notification so the balls can be put right.
--  * place_in_startlist(): someone added after the draw goes straight into a
--    ball with room (a threeball becomes a fourball first).
--  * rebalance_startlist(): puts the balls back to the rule (as many fourballs
--    as possible, threeballs first) moving as few players as possible.
--    startlist_balanced() tells the admin app whether that is needed.
-- =============================================================================

alter table public.members add column is_guest boolean not null default false;
alter table public.members add constraint guests_are_not_active check (not (is_guest and active));

alter table public.signups add column cancelled_late boolean not null default false;

-- Members cannot set "cancelled late" themselves (only through late_cancel())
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
    else
      new.is_late := old.is_late;
      new.cancelled_late := old.cancelled_late;
    end if;
  end if;
  if new.attending then
    new.cancelled_late := false;
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- Green Jacket and leaderboard: never guests
-- ---------------------------------------------------------------------------
create or replace view public.score_details with (security_invoker = true) as
with base as (
  select sc.*,
         r.season_id,
         r.play_date,
         r.holes,
         r.format_id,
         s.best_scores_count,
         coalesce(f.team_score_counts, false) as team_score_counts,
         m.is_guest
  from public.scores sc
  join public.rounds r       on r.id = sc.round_id
  join public.seasons s      on s.id = r.season_id
  join public.members m      on m.id = sc.member_id
  left join public.game_formats f on f.id = r.format_id
),
eligible as (
  select b.id,
         row_number() over (partition by b.season_id, b.member_id
                            order by b.net_points desc, b.play_date, b.part) as season_rank
  from base b
  where b.status = 'confirmed'
    and not b.is_guest
    and (b.part <> 'team' or b.team_score_counts)
)
select b.id, b.round_id, b.member_id, b.part, b.points, b.penalty, b.net_points,
       b.hcp, b.status, b.submitted_at, b.confirmed_at,
       b.season_id, b.play_date, b.holes, b.format_id,
       e.season_rank,
       coalesce(e.season_rank <= b.best_scores_count, false) as counting
from base b
left join eligible e on e.id = b.id;

create or replace view public.season_leaderboard with (security_invoker = true) as
select d.season_id,
       d.member_id,
       m.full_name,
       m.hcp,
       sum(d.net_points) filter (where d.counting)::int  as total_points,
       count(*) filter (where d.counting)::int           as counting_scores,
       count(*) filter (where d.status = 'confirmed')::int as confirmed_scores,
       count(distinct d.round_id) filter (where d.status = 'confirmed')::int as rounds_played,
       max(d.net_points) filter (where d.status = 'confirmed') as best_score
from public.score_details d
join public.members m on m.id = d.member_id
where d.status = 'confirmed' and not m.is_guest
group by d.season_id, d.member_id, m.full_name, m.hcp;

create or replace function public.late_payers(p_round uuid)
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
     and not m.is_guest                       -- guests pay Peter directly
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
-- Late cancellation by a member (after the deadline, before tee off)
-- ---------------------------------------------------------------------------
create function public.late_cancel(p_round uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member uuid := public.current_member_id();
  v_round  public.rounds;
  v_start  time;
begin
  if v_member is null then
    raise exception 'Not a member' using errcode = '42501';
  end if;
  select * into v_round from public.rounds where id = p_round;
  if not found or v_round.kind <> 'competition' or v_round.cancelled then
    raise exception 'Not a competition round';
  end if;
  select coalesce(v_round.start_time, s.first_tee_time) into v_start
    from public.seasons s where s.id = v_round.season_id;
  if now() >= ((v_round.play_date + v_start) at time zone (select timezone from public.app_settings where id)) then
    raise exception 'too_late' using errcode = 'P0001';
  end if;
  update public.signups
     set attending = false,
         cancelled_late = now() >= v_round.signup_closes_at
   where round_id = p_round and member_id = v_member and attending;
  if not found then
    raise exception 'You are not signed up' using errcode = 'P0001';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Put one player (signed up after the draw) into a ball with room.
-- Returns the ball (group_no), or 0 when there is no start list or no room.
-- ---------------------------------------------------------------------------
create function public.place_in_startlist(p_round uuid, p_member uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_pref  text;
  v_group int;
  v_pos   int;
  v_team  text;
begin
  perform public.require_admin();
  select tee_preference into v_pref from public.signups
   where round_id = p_round and member_id = p_member and attending;
  if not found then
    raise exception 'Not signed up';
  end if;
  select group_no into v_group from public.startlist where round_id = p_round and member_id = p_member;
  if found then return v_group; end if;
  if not exists (select 1 from public.startlist where round_id = p_round) then
    return 0;
  end if;

  -- Same choice as a late sign-up: early wish = earliest ball with room, late =
  -- latest, otherwise the fullest ball, the latest of those (3,3,3 -> 3,3,4:
  -- the threeballs still tee off first)
  select s.group_no into v_group
    from public.startlist s
   where s.round_id = p_round
   group by s.group_no
  having count(*) < 4
   order by case v_pref when 'early' then s.group_no when 'late' then -s.group_no else 0 end,
            count(*) desc, s.group_no desc
   limit 1;
  if v_group is null then
    return 0;
  end if;
  select coalesce(max(position), 0) + 1 into v_pos
    from public.startlist where round_id = p_round and group_no = v_group;
  if public.round_in_pairs(p_round) then
    select t into v_team
      from (values ('A'), ('B')) as v(t)
     order by (select count(*) from public.startlist
                where round_id = p_round and group_no = v_group and team = v.t), t
     limit 1;
  end if;
  insert into public.startlist (round_id, member_id, group_no, position, team)
  values (p_round, p_member, v_group, v_pos, v_team);
  return v_group;
end;
$$;

-- ---------------------------------------------------------------------------
-- Do the balls follow the rule? (sizes in tee order = startlist_group_sizes,
-- and everybody signed up has a ball). True when there is no start list yet.
-- ---------------------------------------------------------------------------
create function public.startlist_balanced(p_round uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  with att as (select count(*)::int as n from public.signups where round_id = p_round and attending),
  cur as (select group_no, count(*)::int as c from public.startlist where round_id = p_round group by group_no)
  select not exists (select 1 from cur)
      or ((select array_agg(c order by group_no) from cur)
            = public.startlist_group_sizes((select n from att), public.round_in_pairs(p_round))
          and (select sum(c) from cur) = (select n from att));
$$;

-- ---------------------------------------------------------------------------
-- Put the balls back to the rule, moving as few players as possible.
--  1. Keep the fullest balls (as many as the rule wants); players in the
--     others, and anybody without a ball, are "free".
--  2. The smallest balls get the smallest target sizes (threeballs).
--  3. Balls that are too big give away players (no tee wish first, then the
--     last placed); balls that are too small take free players they have
--     played least with this season.
--  4. Tee order: smaller balls first, otherwise as before.
--  5. Pair formats: teams are kept where possible and evened out.
-- Returns how many players got a new ball.
-- ---------------------------------------------------------------------------
create function public.rebalance_startlist(p_round uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_pairs  boolean;
  v_n      int;
  v_sizes  int[];
  v_g      int;
  v_keep   int[];
  v_slots  int[];     -- ball numbers (kept + new), smallest first
  v_target int[];
  v_next   int;
  v_moved  int := 0;
  v_need   int;
  v_pick   uuid;
  v_a int;
  v_b int;
  i int;
  r record;
begin
  perform public.require_admin();
  if not exists (select 1 from public.startlist where round_id = p_round) then
    return 0;
  end if;
  v_pairs := public.round_in_pairs(p_round);

  -- Only players who are signed up
  delete from public.startlist sl
   where sl.round_id = p_round
     and not exists (select 1 from public.signups s
                      where s.round_id = p_round and s.member_id = sl.member_id and s.attending);
  select count(*) into v_n from public.signups where round_id = p_round and attending;
  if v_n = 0 then return 0; end if;
  v_sizes := public.startlist_group_sizes(v_n, v_pairs);
  v_g := array_length(v_sizes, 1);

  -- 1. Which balls to keep
  select array_agg(group_no) into v_keep
    from (select group_no from public.startlist where round_id = p_round
           group by group_no order by count(*) desc, group_no limit v_g) k;
  delete from public.startlist
   where round_id = p_round and group_no <> all (v_keep);

  -- New empty balls if the rule wants more
  select coalesce(max(group_no), 0) + 1 into v_next from public.startlist where round_id = p_round;
  while coalesce(array_length(v_keep, 1), 0) < v_g loop
    v_keep := v_keep || v_next;
    v_next := v_next + 1;
  end loop;

  -- 2. Smallest balls get the smallest targets
  select array_agg(b order by c, b) into v_slots
    from (select b, (select count(*) from public.startlist s where s.round_id = p_round and s.group_no = b) as c
            from unnest(v_keep) b) x;
  v_target := v_sizes;   -- already smallest first

  -- 3a. Too big: give away players
  for i in 1..v_g loop
    delete from public.startlist sl
     where sl.round_id = p_round
       and sl.member_id in (
         select s.member_id
           from public.startlist s
           join public.signups sg on sg.round_id = s.round_id and sg.member_id = s.member_id
          where s.round_id = p_round and s.group_no = v_slots[i]
          order by (sg.tee_preference <> 'none'), s.position desc
          limit greatest((select count(*) from public.startlist x
                           where x.round_id = p_round and x.group_no = v_slots[i]) - v_target[i], 0));
  end loop;

  -- 3b. Too small: take free players, least played together first
  for i in 1..v_g loop
    v_need := v_target[i] - (select count(*) from public.startlist where round_id = p_round and group_no = v_slots[i]);
    while v_need > 0 loop
      select sg.member_id into v_pick
        from public.signups sg
       where sg.round_id = p_round and sg.attending
         and not exists (select 1 from public.startlist s where s.round_id = p_round and s.member_id = sg.member_id)
       order by coalesce((select sum(h.times) from public.startlist_history(p_round) h
                           join public.startlist o on o.round_id = p_round and o.group_no = v_slots[i] and o.member_id = h.b
                          where h.a = sg.member_id), 0),
                random()
       limit 1;
      exit when v_pick is null;
      insert into public.startlist (round_id, member_id, group_no, position)
      values (p_round, v_pick,  v_slots[i],
              (select coalesce(max(position), 0) + 1 from public.startlist where round_id = p_round and group_no = v_slots[i]));
      v_moved := v_moved + 1;
      v_need := v_need - 1;
    end loop;
  end loop;

  -- 4. Tee order: smaller balls first, otherwise keep the order
  update public.startlist sl
     set group_no = m.new_no
    from (select b as old_no,
                 row_number() over (order by (select count(*) from public.startlist s
                                               where s.round_id = p_round and s.group_no = b), b) as new_no
            from unnest(v_slots) b) m
   where sl.round_id = p_round and sl.group_no = m.old_no and m.old_no <> m.new_no;

  -- 5. Teams and positions
  for r in select distinct group_no from public.startlist where round_id = p_round loop
    if v_pairs then
      -- players without a team join the smaller team
      update public.startlist sl
         set team = case when (select count(*) from public.startlist x where x.round_id = p_round and x.group_no = r.group_no and x.team = 'A')
                           <= (select count(*) from public.startlist x where x.round_id = p_round and x.group_no = r.group_no and x.team = 'B')
                         then 'A' else 'B' end
       where sl.round_id = p_round and sl.group_no = r.group_no and sl.team is null;
      -- a twoball is one team; otherwise even out (2 + 2, or 2 + 1)
      if (select count(*) from public.startlist where round_id = p_round and group_no = r.group_no) <= 2 then
        update public.startlist set team = 'A' where round_id = p_round and group_no = r.group_no and team is distinct from 'A';
      else
        loop
          select count(*) filter (where team = 'A'), count(*) filter (where team = 'B') into v_a, v_b
            from public.startlist where round_id = p_round and group_no = r.group_no;
          exit when abs(v_a - v_b) <= 1;
          update public.startlist set team = case when v_a > v_b then 'B' else 'A' end
           where round_id = p_round
             and member_id = (select member_id from public.startlist
                               where round_id = p_round and group_no = r.group_no
                                 and team = case when v_a > v_b then 'A' else 'B' end
                               order by position desc limit 1);
        end loop;
      end if;
    end if;
    update public.startlist sl set position = x.rn
      from (select member_id, row_number() over (order by team nulls first, position) as rn
              from public.startlist where round_id = p_round and group_no = r.group_no) x
     where sl.round_id = p_round and sl.member_id = x.member_id and sl.position <> x.rn;
  end loop;

  return v_moved;
end;
$$;

-- ---------------------------------------------------------------------------
-- Scheduled messages: "late_cancel" to the admins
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
-- Late sign-up by a member: same ball choice as place_in_startlist (the
-- latest of the fullest balls, so the threeballs still tee off first)
-- ---------------------------------------------------------------------------
create or replace function public.late_signup(p_round uuid, p_pref text default 'none')
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member uuid := public.current_member_id();
  v_round public.rounds;
  v_start time;
  v_group int;
  v_pos int;
  v_team text;
begin
  if v_member is null then
    raise exception 'Not a member' using errcode = '42501';
  end if;
  if p_pref not in ('none', 'early', 'late') then p_pref := 'none'; end if;

  select * into v_round from public.rounds where id = p_round;
  if not found or v_round.kind <> 'competition' or v_round.cancelled then
    raise exception 'Not a competition round';
  end if;
  select coalesce(v_round.start_time, s.first_tee_time) into v_start
    from public.seasons s where s.id = v_round.season_id;
  if now() < v_round.signup_closes_at then
    raise exception 'Sign-up is still open' using errcode = 'P0001';
  end if;
  if now() >= ((v_round.play_date + v_start) at time zone 'Europe/Stockholm') then
    raise exception 'too_late' using errcode = 'P0001';
  end if;

  -- Already in?
  select group_no into v_group from public.startlist where round_id = p_round and member_id = v_member;
  if found then return v_group; end if;

  if exists (select 1 from public.startlist where round_id = p_round) then
    -- Find a group with room: early wish = earliest such group, late = latest,
    -- otherwise the fullest group, the latest of those: threeballs stay first
    select s.group_no into v_group
      from public.startlist s
     where s.round_id = p_round
     group by s.group_no
    having count(*) < 4
     order by case p_pref when 'early' then s.group_no when 'late' then -s.group_no else 0 end,
              count(*) desc, s.group_no desc
     limit 1;
    if v_group is null then
      raise exception 'full' using errcode = 'P0001';
    end if;
    select coalesce(max(position), 0) + 1 into v_pos
      from public.startlist where round_id = p_round and group_no = v_group;
    if public.round_in_pairs(p_round) then
      -- Join the team in the group that has fewest players
      select t into v_team
        from (values ('A'), ('B')) as v(t)
       order by (select count(*) from public.startlist
                  where round_id = p_round and group_no = v_group and team = v.t), t
       limit 1;
    end if;
  end if;

  insert into public.signups (round_id, member_id, attending, tee_preference, is_late)
  values (p_round, v_member, true, p_pref, true)
  on conflict (round_id, member_id)
  do update set attending = true, tee_preference = excluded.tee_preference, is_late = true;

  if v_group is not null then
    insert into public.startlist (round_id, member_id, group_no, position, team)
    values (p_round, v_member, v_group, v_pos, v_team);
    return v_group;
  end if;
  return 0;
end;
$$;

-- ---------------------------------------------------------------------------
-- Who may call what
-- ---------------------------------------------------------------------------
revoke all on function public.late_cancel(uuid)                 from public, anon, authenticated;
revoke all on function public.place_in_startlist(uuid, uuid)    from public, anon, authenticated;
revoke all on function public.startlist_balanced(uuid)          from public, anon, authenticated;
revoke all on function public.rebalance_startlist(uuid)         from public, anon, authenticated;
revoke all on function public.late_payers(uuid)                 from public, anon, authenticated;
revoke all on function public.jobs_due(text)                    from public, anon, authenticated;
grant execute on function public.jobs_due(text) to anon, authenticated;
grant execute on function public.late_cancel(uuid), public.place_in_startlist(uuid, uuid),
                          public.startlist_balanced(uuid), public.rebalance_startlist(uuid),
                          public.late_payers(uuid)
  to authenticated;
