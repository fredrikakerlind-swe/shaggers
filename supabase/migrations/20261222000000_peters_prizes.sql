-- =============================================================================
-- Peter's special prizes (from his season 7 e-mail), and the facts that help
-- pick their winners. Still secret: admins only, as before.
--
--  * The five prizes are added to every season from 2026 on that does not
--    have them yet. A new season made with "copy from" gets the same prizes.
--  * prize_stats() also returns the season total (best N scores), whether the
--    player is qualified (has N counting scores) and the handicap change
--    over the season (first and last handicap logged with a score).
-- =============================================================================

drop function public.prize_stats(uuid);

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
  wins            int,
  season_total    int,     -- sum of the best N scores (the Green Jacket count)
  qualified       boolean, -- has at least N counting scores
  hcp_start       numeric, -- first handicap logged with a score this season
  hcp_end         numeric, -- last one
  hcp_change      numeric  -- end - start: negative = improved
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
         coalesce(w.n, 0),
         bd.total,
         coalesce(bd.qualified, false),
         h.first_hcp,
         h.last_hcp,
         h.last_hcp - h.first_hcp
    from public.members m
    left join board bd on bd.member_id = m.id
    left join hcps h on h.member_id = m.id
    left join eighteen e on e.member_id = m.id
    left join wins w on w.member_id = m.id
   where m.active
   order by m.full_name;
end;
$$;

revoke all on function public.prize_stats(uuid) from public, anon, authenticated;
grant execute on function public.prize_stats(uuid) to authenticated;

create or replace function public.create_season_from(p_source uuid, p_year int)
returns uuid
language plpgsql
set search_path = public
as $$
declare
  v_src   public.seasons;
  v_new   uuid;
  v_years int;
begin
  if public.is_app_user() and not public.is_admin() then
    raise exception 'Only an admin can do this' using errcode = '42501';
  end if;

  select * into v_src from public.seasons where id = p_source;
  if not found then
    raise exception 'Season not found';
  end if;
  v_years := p_year - v_src.year;

  insert into public.seasons
    (year, annual_fee, annual_fee_due, round_fee, cash_deduction, late_payment_penalty,
     first_tee_time, tee_interval_minutes, signup_close_dow, signup_close_time, best_scores_count)
  values
    (p_year, v_src.annual_fee,
     (v_src.annual_fee_due + make_interval(years => v_years))::date,
     v_src.round_fee, v_src.cash_deduction, v_src.late_payment_penalty,
     v_src.first_tee_time, v_src.tee_interval_minutes, v_src.signup_close_dow,
     v_src.signup_close_time, v_src.best_scores_count)
  returning id into v_new;

  insert into public.rounds
    (season_id, play_date, kind, holes, title_en, title_sv, format_id, start_time, fee, notes_en, notes_sv)
  select v_new,
         d.shifted + (((extract(dow from r.play_date)::int - extract(dow from d.shifted)::int + 10) % 7) - 3),
         r.kind, r.holes, r.title_en, r.title_sv, r.format_id, r.start_time, r.fee, r.notes_en, r.notes_sv
  from public.rounds r
  cross join lateral (select (r.play_date + make_interval(years => v_years))::date as shifted) d
  where r.season_id = p_source
    and not r.cancelled;

  -- The special prizes come along too (names only, no winners yet)
  insert into public.special_prizes (season_id, name, description, sort_order)
  select v_new, p.name, p.description, p.sort_order
    from public.special_prizes p
   where p.season_id = p_source;

  return v_new;
end;
$$;

insert into public.special_prizes (season_id, name, description, sort_order)
select s.id, p.name, p.description, p.sort_order
  from public.seasons s
 cross join (values
   (1, 'Lowest Qualified Cumulative Score', 'Lowest season total among qualified players (at least 10 scores). See “Season total” – only qualified players count.'),
   (2, 'Highest Unassisted Score',          'Ask Peter how he scores this one (e.g. best score without handicap strokes). The app logs net Stableford only.'),
   (3, 'Most Improved',                     'Biggest handicap drop over the season. See “Hcp change” (most negative = most improved).'),
   (4, 'Most Dedicated Shagger',            'Most rounds played. See “Played” and “Signed up”.'),
   (5, 'Highest individual Score of the Season', 'Best single 9-hole score. See “Best 9” (and “Best 18” for the Saturday comps).')
 ) as p(sort_order, name, description)
 where s.year >= 2026
   and not exists (select 1 from public.special_prizes x where x.season_id = s.id and x.name = p.name);
