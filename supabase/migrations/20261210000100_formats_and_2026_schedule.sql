-- =====================================================================
-- Starting data: game formats and the 2026 season schedule (template).
-- The admin can change all of it later in Shaggers Admin.
-- =====================================================================

insert into public.game_formats
  (name_en, name_sv, rules_en, rules_sv, scoring, team_size, individual_scores, team_score_counts, double_points_net_birdie, sort_order)
values
  ('Stableford', 'Stableford',
   'Individual Stableford with full handicap. Best score on the front 9 wins the day.',
   'Individuell Stableford med fullt handicap. Bäst poäng på främre 9 vinner dagen.',
   'individual', 1, true, false, false, 10),

  ('Greensome', 'Greensome',
   'Teams of two. Both players tee off, the team picks the best drive and then alternates shots. The team score counts for both players.',
   'Lag om två. Båda slår ut, laget väljer bästa utslaget och slår sedan varannan gång. Lagets poäng räknas för båda spelarna.',
   'team', 2, false, true, false, 20),

  ('3 Club', '3 Club',
   'You may only use three clubs (putter included). Double points for a net birdie or better.',
   'Du får bara använda tre klubbor (putter inräknad). Dubbla poäng för netto birdie eller bättre.',
   'individual', 1, true, false, true, 30),

  ('Better Ball', 'Better Ball',
   'Teams of two, everyone plays their own ball. The better Stableford score of the two counts on each hole. You get one score for your own ball and one for the team.',
   'Lag om två, alla spelar sin egen boll. Bästa Stablefordpoängen av de två räknas på varje hål. Du får en score för din egen boll och en för laget.',
   'team', 2, true, true, false, 40),

  ('String', 'Snöret',
   'Every player gets a 2 metre string and may move the ball with it, for example into the hole after a missed putt. Cut off the length you used.',
   'Varje spelare får ett 2 meter långt snöre och får flytta bollen med det, till exempel in i hål efter en missad putt. Klipp av den längd du använt.',
   'individual', 1, true, false, false, 50),

  ('Red Tees', 'Röd tee',
   'Everyone plays from the red tees.',
   'Alla spelar från röd tee.',
   'individual', 1, true, false, false, 60),

  ('White Tees', 'Vit tee',
   'Everyone plays from the white tees.',
   'Alla spelar från vit tee.',
   'individual', 1, true, false, false, 70);

-- ---------------------------------------------------------------------
-- Season 2026
-- ---------------------------------------------------------------------
insert into public.seasons
  (year, is_current, annual_fee, annual_fee_due, round_fee, cash_deduction,
   late_payment_penalty, first_tee_time, tee_interval_minutes,
   signup_close_dow, signup_close_time, best_scores_count)
values
  (2026, true, 1300, '2026-03-31', 150, 500, 1, '14:00', 10, 4, '20:00', 10);

with s as (select id from public.seasons where year = 2026),
f as (select id, name_en from public.game_formats),
schedule (play_date, kind, holes, format_name, start_time, title_en, title_sv) as (
  values
    ('2026-04-19'::date, 'competition', 9,  'Stableford',  null::time, 'Season opener', 'Säsongsstart'),
    ('2026-04-26', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-05-03', 'competition', 9,  'Greensome',   null, null, null),
    ('2026-05-10', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-05-17', 'competition', 9,  '3 Club',      null, null, null),
    ('2026-05-24', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-05-31', 'competition', 9,  'Better Ball', null, null, null),
    ('2026-06-07', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-06-14', 'competition', 9,  'String',      null, null, null),
    ('2026-06-21', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-06-28', 'competition', 9,  'Red Tees',    null, null, null),
    ('2026-07-05', 'competition', 9,  'White Tees',  null, null, null),
    ('2026-07-12', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-07-18', 'competition', 18, 'Stableford',  '10:00', 'Mid Season Competition (BBQ)', 'Mid Season Competition (BBQ)'),
    ('2026-07-26', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-08-02', 'competition', 9,  'String',      null, null, null),
    ('2026-08-09', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-08-16', 'competition', 9,  'White Tees',  null, null, null),
    ('2026-08-23', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-08-30', 'competition', 9,  'Better Ball', null, null, null),
    ('2026-09-06', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-09-13', 'competition', 9,  '3 Club',      null, null, null),
    ('2026-09-20', 'competition', 9,  'Greensome',   null, null, null),
    ('2026-09-27', 'competition', 9,  'Stableford',  null, null, null),
    ('2026-10-04', 'competition', 9,  'Red Tees',    null, null, null),
    ('2026-10-10', 'competition', 18, 'Stableford',  '10:00', 'WWWP End of Season Competition', 'WWWP End of Season Competition'),
    ('2026-10-17', 'social',      null, null,        null, 'End of season dinner (no golf)', 'Avslutningsmiddag (ingen golf)')
)
insert into public.rounds (season_id, play_date, kind, holes, format_id, start_time, title_en, title_sv)
select s.id, sc.play_date, sc.kind, sc.holes, f.id, sc.start_time, sc.title_en, sc.title_sv
from schedule sc
cross join s
left join f on f.name_en = sc.format_name;
