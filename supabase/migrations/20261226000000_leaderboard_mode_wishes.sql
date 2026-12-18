-- =============================================================================
-- Before the review with Peter
--   * app_settings.leaderboard_mode: what members see in the leaderboard
--       'full' = the whole Green Jacket table (as before)
--       'own'  = only their own season total (admins still see everything)
--     The view itself filters, so the choice holds in the database too.
--   * wishes: ideas and wishes from the admins ("Ideas & wishes" in the admin
--     app). Only admins can read and write them.
-- =============================================================================

alter table public.app_settings
  add column leaderboard_mode text not null default 'full' check (leaderboard_mode in ('full', 'own'));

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
  and (public.is_admin()
       or d.member_id = public.current_member_id()
       or (select s.leaderboard_mode from public.app_settings s where s.id) = 'full')
group by d.season_id, d.member_id, m.full_name, m.hcp;

create table public.wishes (
  id         uuid primary key default gen_random_uuid(),
  member_id  uuid references public.members (id) on delete set null default public.current_member_id(),
  page       text,
  message    text not null check (length(trim(message)) > 0),
  created_at timestamptz not null default now(),
  done_at    timestamptz
);
alter table public.wishes enable row level security;
create policy "admins only" on public.wishes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.wishes from anon, authenticated;
grant select, insert, update, delete on public.wishes to authenticated;
