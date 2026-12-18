-- =============================================================================
-- Practice rounds for Peter (run once in Supabase → SQL Editor)
--
-- Creates two rounds in the current season, both titled "PRACTICE – …":
--   1. PRACTICE – sign-ups & start list   in 9 days, sign-up open for 7 days.
--      9 members are already signed up. Peter signs up himself in the phone app,
--      adds a guest, draws and publishes the start list in the admin app.
--   2. PRACTICE – scores & results         played yesterday. Peter is first in
--      ball 1 with 3 others; ball 2 has already logged its scores. Peter logs
--      his ball in the phone app, then publishes the results in the admin app.
--
-- Members are picked at random among active members (not admins, not guests).
-- If there are too few, "Practice Player" members are added (removed again by
-- practice_cleanup.sql). Run practice_cleanup.sql to remove everything.
-- =============================================================================
do $$
declare
  v_season uuid := (select id from public.seasons where is_current limit 1);
  v_peter  uuid := (select id from public.members where full_name = 'Peter Bambury' and is_admin and not is_guest limit 1);
  v_tz     text := (select timezone from public.app_settings where id);
  v_today  date;
  v_stable uuid := (select id from public.game_formats where name_en = 'Stableford' limit 1);
  v_r1     uuid;
  v_r2     uuid;
  v_others uuid[];
  v_n      int;
  i        int;
begin
  if v_season is null then raise exception 'No current season'; end if;
  if v_peter is null then raise exception 'Run the "Peter as admin" SQL first'; end if;
  if exists (select 1 from public.rounds where title_en like 'PRACTICE%') then
    raise exception 'The practice rounds already exist. Run practice_cleanup.sql first.';
  end if;
  v_today := (now() at time zone v_tz)::date;

  -- Enough members to play with (top up with Practice Players if needed)
  select count(*) into v_n from public.members where active and not is_admin and not is_guest;
  for i in 1 .. greatest(0, 12 - v_n) loop
    insert into public.members (full_name, language, active, hcp) values ('Practice Player ' || i, 'en', true, 10 + i);
  end loop;
  select array_agg(id) into v_others
    from (select id from public.members where active and not is_admin and not is_guest order by random() limit 12) x;

  -- 1. Sign-ups & start list
  insert into public.rounds (season_id, play_date, kind, holes, title_en, title_sv, format_id, start_time, signup_closes_at,
                             notes_en, notes_sv)
  values (v_season, v_today + 9, 'competition', 9, 'PRACTICE – sign-ups & start list', 'ÖVNING – anmälan & startlista',
          v_stable, '10:00', ((v_today + 7) + time '20:00') at time zone v_tz,
          'A practice round for Peter – not a real round.', 'En övningsrunda för Peter – ingen riktig runda.')
  returning id into v_r1;
  insert into public.signups (round_id, member_id, attending)
    select v_r1, m, true from unnest(v_others[1:9]) m;

  -- 2. Scores & results (played yesterday)
  insert into public.rounds (season_id, play_date, kind, holes, title_en, title_sv, format_id, start_time, signup_closes_at,
                             notes_en, notes_sv, startlist_published_at)
  values (v_season, v_today - 1, 'competition', 9, 'PRACTICE – scores & results', 'ÖVNING – poäng & resultat',
          v_stable, '10:00', ((v_today - 4) + time '20:00') at time zone v_tz,
          'A practice round for Peter – not a real round.', 'En övningsrunda för Peter – ingen riktig runda.', now())
  returning id into v_r2;
  insert into public.signups (round_id, member_id, attending)
    select v_r2, m, true from unnest(array[v_peter] || v_others[1:7]) m;
  -- Ball 1: Peter first + 3 others. Ball 2: 4 others.
  insert into public.startlist (round_id, member_id, group_no, position)
    select v_r2, m, case when o <= 4 then 1 else 2 end, case when o <= 4 then o else o - 4 end
      from unnest(array[v_peter] || v_others[1:7]) with ordinality as x(m, o);
  -- Ball 2 has logged its scores (by the first in that ball)
  insert into public.scores (round_id, member_id, part, points, hcp, status, submitted_by)
    select v_r2, m, 'front9', 14 + (o * 3) % 8, coalesce(round((select hcp from public.members where id = m)), 18), 'submitted', v_others[4]
      from unnest(v_others[4:7]) with ordinality as x(m, o);
  -- Most have Swished before tee off; two have not (they show up as late payers)
  insert into public.payments (member_id, season_id, round_id, kind, amount, marked_paid_at)
    select m, v_season, v_r2, 'round', coalesce((select round_fee from public.seasons where id = v_season), 150),
           ((v_today - 1) + time '08:30') at time zone v_tz
      from unnest(array[v_peter] || v_others[1:5]) m;
end $$;

select title_en as round, play_date,
       (select count(*) from signups s where s.round_id = r.id and s.attending) as signed_up
  from rounds r where title_en like 'PRACTICE%' order by play_date;
