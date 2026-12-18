-- =============================================================================
-- Green Jacket winners, one per year. Shown with a small green jacket next to
-- the winner's name in both apps, and as a roll of honour on the leaderboard.
-- member_id links the winner to a member (null if the winner is not in the
-- member list; winner_name is then shown as it is).
-- =============================================================================
create table public.green_jackets (
  year        int  primary key check (year between 2000 and 2100),
  member_id   uuid references public.members (id) on delete set null,
  winner_name text not null check (length(trim(winner_name)) > 0),
  created_at  timestamptz not null default now()
);
alter table public.green_jackets enable row level security;
create policy "members read" on public.green_jackets for select to authenticated using (public.is_member());
create policy "admin write"  on public.green_jackets for all    to authenticated
  using (public.is_admin()) with check (public.is_admin());
revoke all on public.green_jackets from anon;

-- The winners so far (2024 is missing: add it in the admin app).
-- Linked to a member when the name matches exactly (upper/lower case ignored).
insert into public.green_jackets (year, winner_name, member_id)
select v.year, v.name,
       (select m.id from public.members m where lower(trim(m.full_name)) = lower(v.name) order by m.active desc limit 1)
  from (values (2020, 'Fredrik Pettersson'),
               (2021, 'Fredrik Pettersson'),
               (2022, 'Olov Holst'),
               (2023, 'David Bergstedt'),
               (2025, 'Peter Bambury'),
               (2026, 'Toby Hodgson')) as v(year, name)
on conflict (year) do nothing;
