-- =============================================================================
-- Step 3: draw of groups ("bollar") and start lists
--
--  * startlist: one row per player and round: which group (ball) and, in team
--    formats, which team (A/B) inside the group. Tee times are not stored:
--    group 1 tees off at the round's start time, the next group one interval
--    later, and so on (counted by the order of group numbers, gaps ignored).
--  * draw_startlist(round): the draw. Fourballs, the rest threeballs, and the
--    threeballs tee off first. Players who asked for an early start go in the
--    first groups, "late" in the last. Within that, the draw mixes the field:
--    it puts people together who have played together as little as possible
--    earlier in the season, so nobody gets the same partners week after week.
--    In team formats (pairs) each group is split into team A and team B.
--  * auto_draw_due_rounds(): draws every round whose sign-up has closed and
--    that has no start list yet. Called by the daily scheduled job, so the
--    draw is ready on Friday morning without anyone pressing a button.
--  * late_signup(round): a member signs up after the deadline. Allowed while
--    there is room: before the draw always, after the draw only if a group
--    has fewer than 4 players. The member is put straight into that group.
--
--  Members only see a start list once the admin has published it.
-- =============================================================================

create table public.startlist (
  round_id   uuid not null references public.rounds (id) on delete cascade,
  member_id  uuid not null references public.members (id) on delete cascade,
  group_no   int  not null check (group_no >= 1),
  position   int  not null default 1,
  team       text check (team in ('A', 'B')),
  primary key (round_id, member_id)
);
create index startlist_round_group on public.startlist (round_id, group_no, position);

alter table public.startlist enable row level security;
create policy "members read published" on public.startlist for select to authenticated
  using (public.is_member() and exists (
    select 1 from public.rounds r where r.id = round_id and r.startlist_published_at is not null));
create policy "admin all" on public.startlist for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.startlist from anon;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Is the round played in pairs (e.g. Greensome, Better Ball)?
create function public.round_in_pairs(p_round uuid)
returns boolean
language sql
stable
set search_path = public
as $$
  select coalesce(f.scoring = 'team' and f.team_size = 2, false)
    from public.rounds r
    left join public.game_formats f on f.id = r.format_id
   where r.id = p_round;
$$;

-- Group sizes for n players, in tee order: as many fourballs as possible, the
-- rest threeballs, and the threeballs go first. 5 players: 2 + 3. In pair
-- formats an even number that does not split into fourballs gets one twoball
-- (one team) first instead of two threeballs.
create function public.startlist_group_sizes(n int, pairs boolean default false)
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
  g := ceil(n / 4.0);
  fours := n - 3 * g;
  return array_fill(3, array[g - fours]) || array_fill(4, array[fours]);
end;
$$;

-- ---------------------------------------------------------------------------
-- The draw
-- ---------------------------------------------------------------------------
-- How many times two players have been in the same ball earlier in the season
-- (rounds before this one). Used by the draw to mix the field.
create function public.startlist_history(p_round uuid)
returns table (a uuid, b uuid, times int)
language sql
stable
set search_path = public
as $$
  select x.member_id, y.member_id, count(*)::int
    from public.rounds this
    join public.rounds earlier
      on earlier.season_id = this.season_id
     and earlier.play_date < this.play_date
     and not earlier.cancelled
    join public.startlist x on x.round_id = earlier.id
    join public.startlist y on y.round_id = earlier.id
                           and y.group_no = x.group_no
                           and y.member_id <> x.member_id
   where this.id = p_round
   group by x.member_id, y.member_id;
$$;

-- The draw itself. Not callable from the apps: use draw_startlist() (admins)
-- or auto_draw_due_rounds() (the daily job).
--
-- How it works:
--  1. Group sizes come from startlist_group_sizes (threeballs first).
--  2. Seats are counted from the first tee time. Early starters must sit in
--     the first seats, late starters in the last seats, everyone else fills
--     the rest. That decides which balls each player may go in.
--  3. Players are placed one by one, each in the allowed ball where they have
--     played least with the players already there (ties: random).
--  4. That is tried many times with a new random order, and the attempt with
--     the fewest repeat pairings wins.
create function public.draw_startlist_internal(p_round uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  ATTEMPTS constant int := 60;
  v_pairs boolean;
  v_sizes int[];
  v_g int;
  v_n int;
  v_ne int;                 -- early starters
  v_nl int;                 -- late starters
  v_ids uuid[];             -- players, early first, then late, then the rest
  v_kind int[];             -- 0 early, 2 late, 1 no wish
  v_hist int[];             -- v_hist[(i-1)*n + j]: times i and j played together
  v_first int[];            -- first seat number of each ball
  v_lo int[];               -- first ball each player may go in
  v_hi int[];               -- last ball each player may go in
  v_best int[];             -- best assignment found: ball of each player
  v_best_cost int := null;
  v_grp int[];
  v_free int[];
  v_order int[];
  v_cost int;
  v_add numeric;
  v_pick int;
  v_pick_score numeric;
  i int; j int; k int; a int;
  v_pos int[];
begin
  if not exists (select 1 from public.rounds
                  where id = p_round and kind = 'competition' and not cancelled) then
    raise exception 'Not a competition round';
  end if;

  v_pairs := public.round_in_pairs(p_round);
  delete from public.startlist where round_id = p_round;
  -- A new draw has to be checked and published again
  update public.rounds set startlist_published_at = null where id = p_round;

  -- Players: early first, then late, then those without a wish (the most
  -- restricted are placed first)
  select array_agg(member_id order by o, r), array_agg(k2 order by o, r), count(*)
    into v_ids, v_kind, v_n
    from (select member_id,
                 case tee_preference when 'early' then 0 when 'late' then 2 else 1 end as k2,
                 case tee_preference when 'early' then 0 when 'late' then 1 else 2 end as o,
                 random() as r
            from public.signups
           where round_id = p_round and attending) s;
  if coalesce(v_n, 0) = 0 then return 0; end if;

  v_ne := (select count(*) from unnest(v_kind) x where x = 0);
  v_nl := (select count(*) from unnest(v_kind) x where x = 2);
  v_sizes := public.startlist_group_sizes(v_n, v_pairs);
  v_g := array_length(v_sizes, 1);

  -- Seat numbers: ball k has seats v_first[k] .. v_first[k] + size - 1
  v_first := array_fill(1, array[v_g]);
  for k in 2..v_g loop
    v_first[k] := v_first[k - 1] + v_sizes[k - 1];
  end loop;

  -- Which balls each player may go in
  v_lo := array_fill(1, array[v_n]);
  v_hi := array_fill(v_g, array[v_n]);
  for i in 1..v_n loop
    if v_kind[i] = 0 then
      -- early: a ball that has a seat among the first v_ne seats
      v_hi[i] := (select max(gk) from generate_series(1, v_g) gk where v_first[gk] <= v_ne);
    elsif v_kind[i] = 2 then
      -- late: a ball that has a seat among the last v_nl seats
      v_lo[i] := (select min(gk) from generate_series(1, v_g) gk
                   where v_first[gk] + v_sizes[gk] - 1 >= v_n - v_nl + 1);
    end if;
  end loop;

  -- History matrix
  v_hist := array_fill(0, array[v_n * v_n]);
  for i, j, a in
    select ii, jj, h.times
      from public.startlist_history(p_round) h
      join unnest(v_ids) with ordinality as p1(id, ii) on p1.id = h.a
      join unnest(v_ids) with ordinality as p2(id, jj) on p2.id = h.b
  loop
    v_hist[(i - 1) * v_n + j] := a;
  end loop;

  for a in 1..ATTEMPTS loop
    v_grp := array_fill(0, array[v_n]);
    v_free := v_sizes;
    v_cost := 0;
    -- Random order inside each kind, but early and late before the rest
    select array_agg(ii order by case v_kind[ii] when 0 then 0 when 2 then 1 else 2 end, random())
      into v_order from generate_series(1, v_n) ii;

    foreach i in array v_order loop
      v_pick := null;
      for k in 1..v_g loop
        if v_free[k] > 0 and k between v_lo[i] and v_hi[i] then
          v_add := random() * 0.5;
          for j in 1..v_n loop
            if v_grp[j] = k then v_add := v_add + v_hist[(i - 1) * v_n + j]; end if;
          end loop;
          if v_pick is null or v_add < v_pick_score then
            v_pick := k; v_pick_score := v_add;
          end if;
        end if;
      end loop;
      if v_pick is null then
        -- No seat left in the allowed balls (many wishes): take any free seat
        v_pick := (select min(gk) from generate_series(1, v_g) gk where v_free[gk] > 0);
      end if;
      for j in 1..v_n loop
        if v_grp[j] = v_pick then v_cost := v_cost + v_hist[(i - 1) * v_n + j]; end if;
      end loop;
      v_grp[i] := v_pick;
      v_free[v_pick] := v_free[v_pick] - 1;
    end loop;

    if v_best_cost is null or v_cost < v_best_cost then
      v_best_cost := v_cost;
      v_best := v_grp;
      exit when v_cost = 0;
    end if;
  end loop;

  -- Save: positions in each ball in the order players were placed; in pair
  -- formats positions 1-2 are team A and 3-4 team B
  v_pos := array_fill(0, array[v_g]);
  for i in 1..v_n loop
    k := v_best[i];
    v_pos[k] := v_pos[k] + 1;
    insert into public.startlist (round_id, member_id, group_no, position, team)
    values (p_round, v_ids[i], k, v_pos[k],
            case when v_pairs then case when v_pos[k] <= 2 then 'A' else 'B' end end);
  end loop;
  return v_n;
end;
$$;

-- The admin presses "Draw" (or "Draw again")
create function public.draw_startlist(p_round uuid)
returns int
language plpgsql
security definer
set search_path = public
as $$
begin
  -- is_admin() reads the logged-in user from the login token, so it works here too
  if not public.is_admin() then
    raise exception 'Only admins can draw the start list' using errcode = '42501';
  end if;
  return public.draw_startlist_internal(p_round);
end;
$$;

-- Draws all rounds whose sign-up has closed and that have no start list yet.
create function public.auto_draw_due_rounds()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count int := 0;
  r record;
begin
  for r in
    select ro.id
      from public.rounds ro
     where ro.kind = 'competition'
       and not ro.cancelled
       and ro.signup_closes_at <= now()
       and ro.play_date >= (now() at time zone 'Europe/Stockholm')::date
       and not exists (select 1 from public.startlist s where s.round_id = ro.id)
       and exists (select 1 from public.signups s where s.round_id = ro.id and s.attending)
  loop
    perform public.draw_startlist_internal(r.id);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- Late sign-up by a member (after the deadline, if there is room)
-- Returns the group number, or 0 if the start list is not drawn yet.
-- ---------------------------------------------------------------------------
create function public.late_signup(p_round uuid, p_pref text default 'none')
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
    -- otherwise the fullest group (turn a threeball into a fourball first)
    select s.group_no into v_group
      from public.startlist s
     where s.round_id = p_round
     group by s.group_no
    having count(*) < 4
     order by case p_pref when 'early' then s.group_no when 'late' then -s.group_no else 0 end,
              count(*) desc, s.group_no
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

-- Someone who says no (or whose sign-up is removed) leaves the start list.
create function public.startlist_follow_signup()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.startlist where round_id = old.round_id and member_id = old.member_id;
    return old;
  end if;
  if not new.attending then
    delete from public.startlist where round_id = new.round_id and member_id = new.member_id;
  end if;
  return new;
end;
$$;

create trigger startlist_follow_signup after update or delete on public.signups
  for each row execute function public.startlist_follow_signup();

-- Who may call what
revoke all on function public.draw_startlist_internal(uuid) from public, anon, authenticated;
revoke all on function public.draw_startlist(uuid) from public;
revoke all on function public.auto_draw_due_rounds() from public;
revoke all on function public.late_signup(uuid, text) from public;
grant execute on function public.draw_startlist(uuid) to authenticated;          -- checks admin inside
grant execute on function public.auto_draw_due_rounds() to anon, authenticated; -- harmless: only draws due rounds once
grant execute on function public.late_signup(uuid, text) to authenticated;       -- members, for themselves
grant execute on function public.round_in_pairs(uuid) to authenticated;
