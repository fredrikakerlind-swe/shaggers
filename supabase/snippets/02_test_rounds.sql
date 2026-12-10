-- TEST DATA – for trying the app outside the golf season.
-- Adds two test rounds to the current season:
--   * one played last Sunday (so you can log a score)
--   * one in about two weeks (so you can sign up – deadline is the Thursday before, 20:00)
-- Remove them again with 03_remove_test_rounds.sql.

insert into public.rounds (season_id, play_date, holes, format_id, title_en, title_sv, notes_en, notes_sv)
select s.id,
       d.play_date,
       9,
       (select id from public.game_formats where name_en = d.format),
       'TEST ' || d.format, 'TEST ' || d.format,
       'Test round – will be removed', 'Testomgång – tas bort'
from public.seasons s
cross join (values
  ((current_date - extract(dow from current_date)::int)::date,     'Better Ball'),
  ((current_date - extract(dow from current_date)::int + 14)::date, 'Stableford')
) as d(play_date, format)
where s.is_current;

-- Sign-up for the played round is already closed, so sign yourself up
-- for it directly (replace the e-mail):
insert into public.signups (round_id, member_id, attending)
select r.id, c.member_id, true
from public.rounds r, public.member_contacts c
where r.title_en like 'TEST %' and r.play_date < current_date
  and lower(c.email) = lower('you@example.com')
on conflict do nothing;
