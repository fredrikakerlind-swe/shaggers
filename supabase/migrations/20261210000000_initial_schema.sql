-- =====================================================================
-- Shaggers – initial database schema
--
-- Shared by both apps:
--   * Shaggers        (member app, this repo)
--   * Shaggers Admin  (admin app, repo shaggers-admin)
--
-- Security model
--   * Every table has Row Level Security (RLS) switched on.
--   * A logged-in user is a "member" when a row in public.members is
--     linked to their auth user (linked automatically by e-mail).
--   * Admin rights live in public.members.is_admin and are checked by the
--     database itself (public.is_admin()), never only in the UI.
--   * Guard triggers stop ordinary members from changing fields that only
--     an admin may change (e.g. verifying a payment, confirming a score).
-- =====================================================================

-- ---------------------------------------------------------------------
-- Global settings (exactly one row)
-- ---------------------------------------------------------------------
create table public.app_settings (
  id               boolean primary key default true check (id),
  swish_number     text,                -- Peter's Swish number, e.g. 0701234567
  swish_payee_name text,                -- shown next to the Swish button
  timezone         text not null default 'Europe/Stockholm',
  updated_at       timestamptz not null default now()
);
insert into public.app_settings (id) values (true);

-- ---------------------------------------------------------------------
-- Members
-- ---------------------------------------------------------------------
create table public.members (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid unique references auth.users (id) on delete set null,
  full_name   text not null check (length(trim(full_name)) > 0),
  language    text not null default 'en' check (language in ('en', 'sv')),
  hcp         numeric(4, 1) check (hcp between -10 and 54),
  is_admin    boolean not null default false,
  active      boolean not null default true,
  sponsor_id  uuid references public.members (id) on delete set null,
  created_at  timestamptz not null default now()
);

-- Contact details are kept apart so that members can see each other's
-- names (start lists, leaderboard) but not each other's e-mail/phone.
create table public.member_contacts (
  member_id  uuid primary key references public.members (id) on delete cascade,
  email      text not null check (position('@' in email) > 1),
  phone      text
);
create unique index member_contacts_email_key on public.member_contacts (lower(email));

-- ---------------------------------------------------------------------
-- Seasons – every amount and time is configurable per season
-- ---------------------------------------------------------------------
create table public.seasons (
  id                    uuid primary key default gen_random_uuid(),
  year                  int  not null unique check (year between 2000 and 2100),
  is_current            boolean not null default false,
  annual_fee            int  not null default 1300 check (annual_fee >= 0),
  annual_fee_due        date,
  round_fee             int  not null default 150 check (round_fee >= 0),
  cash_deduction        int  not null default 500 check (cash_deduction >= 0), -- to BBQ & dinner fund, per round
  late_payment_penalty  int  not null default 1 check (late_payment_penalty >= 0),
  first_tee_time        time not null default '14:00',
  tee_interval_minutes  int  not null default 10 check (tee_interval_minutes between 1 and 60),
  signup_close_dow      int  not null default 4 check (signup_close_dow between 0 and 6), -- 0 = Sunday, 4 = Thursday
  signup_close_time     time not null default '20:00',
  best_scores_count     int  not null default 10 check (best_scores_count between 1 and 100),
  created_at            timestamptz not null default now()
);
create unique index seasons_one_current on public.seasons (is_current) where is_current;

-- ---------------------------------------------------------------------
-- Game formats (list maintained by the admin)
-- ---------------------------------------------------------------------
create table public.game_formats (
  id                        uuid primary key default gen_random_uuid(),
  name_en                   text not null,
  name_sv                   text not null,
  rules_en                  text not null default '',
  rules_sv                  text not null default '',
  scoring                   text not null default 'individual' check (scoring in ('individual', 'team')),
  team_size                 int  not null default 1 check (team_size between 1 and 4),
  -- Can players log their own (individual) front-9 score in this format?
  -- false for e.g. Greensome where partners play one ball.
  individual_scores         boolean not null default true,
  -- Does the team's score also count as a score in the season table?
  team_score_counts         boolean not null default false,
  double_points_net_birdie  boolean not null default false,
  active                    boolean not null default true,
  sort_order                int  not null default 0,
  created_at                timestamptz not null default now(),
  check (scoring = 'team' or (team_size = 1 and not team_score_counts))
);

-- ---------------------------------------------------------------------
-- Rounds (one row per date in the season schedule)
-- ---------------------------------------------------------------------
create table public.rounds (
  id                      uuid primary key default gen_random_uuid(),
  season_id               uuid not null references public.seasons (id) on delete cascade,
  play_date               date not null,
  kind                    text not null default 'competition' check (kind in ('competition', 'social')),
  holes                   int  check (holes in (9, 18)),
  title_en                text,
  title_sv                text,
  format_id               uuid references public.game_formats (id) on delete set null,
  start_time              time,   -- null = season.first_tee_time
  fee                     int check (fee >= 0), -- null = season.round_fee
  signup_closes_at        timestamptz,          -- null on insert = computed from the season
  cancelled               boolean not null default false,
  notes_en                text,
  notes_sv                text,
  startlist_published_at  timestamptz,
  created_at              timestamptz not null default now(),
  check ((kind = 'social') = (holes is null))
);
create index rounds_season_date on public.rounds (season_id, play_date);

-- ---------------------------------------------------------------------
-- Sign-ups (replaces the WhatsApp poll)
-- ---------------------------------------------------------------------
create table public.signups (
  round_id        uuid not null references public.rounds (id) on delete cascade,
  member_id       uuid not null references public.members (id) on delete cascade,
  attending       boolean not null,
  tee_preference  text not null default 'none' check (tee_preference in ('none', 'early', 'late')),
  is_late         boolean not null default false,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  primary key (round_id, member_id)
);

-- ---------------------------------------------------------------------
-- Payments (Swish) – the member marks "I have paid", the admin verifies
-- ---------------------------------------------------------------------
create table public.payments (
  id              uuid primary key default gen_random_uuid(),
  member_id       uuid not null references public.members (id) on delete cascade,
  season_id       uuid not null references public.seasons (id) on delete cascade,
  round_id        uuid references public.rounds (id) on delete cascade,
  kind            text not null check (kind in ('annual', 'round')),
  amount          int  not null check (amount >= 0),
  marked_paid_at  timestamptz,
  verified_at     timestamptz,
  verified_by     uuid references public.members (id) on delete set null,
  note            text,
  created_at      timestamptz not null default now(),
  check ((kind = 'round') = (round_id is not null))
);
create unique index payments_one_per_round  on public.payments (member_id, round_id)  where kind = 'round';
create unique index payments_one_per_season on public.payments (member_id, season_id) where kind = 'annual';

-- ---------------------------------------------------------------------
-- Scores (Stableford points per 9 holes)
--   front9 – own score on the front 9 (the day's competition)
--   back9  – own score on the back 9 (season only; on 18-hole days it is
--            part of the day's competition too)
--   team   – the team's score in a team format (season, if the format says so)
-- ---------------------------------------------------------------------
create table public.scores (
  id            uuid primary key default gen_random_uuid(),
  round_id      uuid not null references public.rounds (id) on delete cascade,
  member_id     uuid not null references public.members (id) on delete cascade,
  part          text not null check (part in ('front9', 'back9', 'team')),
  points        int  not null check (points between 0 and 80),
  hcp           numeric(4, 1) check (hcp between -10 and 54),
  penalty       int  not null default 0 check (penalty >= 0),
  net_points    int  generated always as (points - penalty) stored,
  status        text not null default 'submitted' check (status in ('submitted', 'confirmed')),
  submitted_at  timestamptz not null default now(),
  confirmed_at  timestamptz,
  confirmed_by  uuid references public.members (id) on delete set null,
  unique (round_id, member_id, part)
);
create index scores_member on public.scores (member_id);

-- =====================================================================
-- Helper functions
-- =====================================================================

-- The member row of the logged-in user (null if not a member)
create function public.current_member_id()
returns uuid
language sql stable security definer set search_path = public
as $$
  select id from public.members where user_id = auth.uid() and active
$$;

create function public.is_member()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (select 1 from public.members where user_id = auth.uid() and active)
$$;

-- THE admin check. Used by RLS policies and by the admin app.
create function public.is_admin()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (select 1 from public.members where user_id = auth.uid() and active and is_admin)
$$;

-- True when the statement comes from an app user (not from a migration,
-- the SQL editor or a server job using the service role).
create function public.is_app_user()
returns boolean
language sql stable
as $$
  select current_user in ('authenticated', 'anon')
$$;

-- Fee for a round (round override or season default)
create function public.round_fee(p_round_id uuid)
returns int
language sql stable security definer set search_path = public
as $$
  select coalesce(r.fee, s.round_fee)
  from public.rounds r join public.seasons s on s.id = r.season_id
  where r.id = p_round_id
$$;

-- Is sign-up open for this round right now?
create function public.round_open_for_signup(p_round_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.rounds r
    where r.id = p_round_id
      and r.kind = 'competition'
      and not r.cancelled
      and now() < r.signup_closes_at
  )
$$;

-- Default sign-up deadline: the season's closing weekday/time strictly
-- before the play date (Thursday 20:00 before a Sunday or Saturday).
create function public.default_signup_close(p_season_id uuid, p_play_date date)
returns timestamptz
language sql stable security definer set search_path = public
as $$
  select ((p_play_date
            - (((extract(dow from p_play_date)::int - s.signup_close_dow + 6) % 7) + 1))
          + s.signup_close_time) at time zone (select timezone from public.app_settings)
  from public.seasons s
  where s.id = p_season_id
$$;

-- =====================================================================
-- Triggers
-- =====================================================================

-- Link a login (auth user) to a member by e-mail address ------------------
create function public.link_auth_user_to_member()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  update public.members m
     set user_id = new.id
    from public.member_contacts c
   where c.member_id = m.id
     and lower(c.email) = lower(new.email)
     and m.user_id is null;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert or update of email on auth.users
  for each row execute function public.link_auth_user_to_member();

-- ...and the other way round, when a member is added after the login exists
create function public.link_member_to_auth_user()
returns trigger
language plpgsql security definer set search_path = public, auth
as $$
begin
  update public.members m
     set user_id = u.id
    from auth.users u
   where m.id = new.member_id
     and m.user_id is null
     and lower(u.email) = lower(new.email)
     and not exists (select 1 from public.members x where x.user_id = u.id);
  return new;
end;
$$;

create trigger on_member_contact_saved
  after insert or update of email on public.member_contacts
  for each row execute function public.link_member_to_auth_user();

-- Members: only admins may change admin flag, active flag, login link ----
create function public.guard_members()
returns trigger
language plpgsql
as $$
begin
  if public.is_app_user() and not public.is_admin() then
    if new.is_admin    is distinct from old.is_admin
    or new.active      is distinct from old.active
    or new.user_id     is distinct from old.user_id
    or new.sponsor_id  is distinct from old.sponsor_id then
      raise exception 'Only an admin can change this' using errcode = '42501';
    end if;
  end if;
  -- Never leave the club without an admin
  if old.is_admin and old.active and not (new.is_admin and new.active)
     and not exists (select 1 from public.members
                     where id <> old.id and is_admin and active) then
    raise exception 'There must always be at least one admin';
  end if;
  return new;
end;
$$;

create trigger guard_members before update on public.members
  for each row execute function public.guard_members();

-- Rounds: default sign-up deadline ---------------------------------------
create function public.set_round_defaults()
returns trigger
language plpgsql
as $$
begin
  if new.kind = 'competition' and (
       new.signup_closes_at is null
       or (tg_op = 'UPDATE'
           and new.play_date is distinct from old.play_date
           and new.signup_closes_at is not distinct from old.signup_closes_at)) then
    new.signup_closes_at := public.default_signup_close(new.season_id, new.play_date);
  end if;
  return new;
end;
$$;

create trigger set_round_defaults before insert or update on public.rounds
  for each row execute function public.set_round_defaults();

-- Sign-ups: keep updated_at fresh, members cannot touch admin fields ------
create function public.guard_signups()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  if public.is_app_user() and not public.is_admin() then
    new.member_id := public.current_member_id();
    if tg_op = 'INSERT' then
      new.is_late := false;
    else
      new.is_late := old.is_late;
    end if;
  end if;
  return new;
end;
$$;

create trigger guard_signups before insert or update on public.signups
  for each row execute function public.guard_signups();

-- Payments: members can only say "I have paid"; the amount comes from the
-- season/round and only the admin can verify ------------------------------
create function public.guard_payments()
returns trigger
language plpgsql
as $$
begin
  if public.is_app_user() and not public.is_admin() then
    if tg_op = 'UPDATE' then
      if old.verified_at is not null then
        raise exception 'This payment is already verified' using errcode = '42501';
      end if;
      new.member_id := old.member_id;
      new.season_id := old.season_id;
      new.round_id  := old.round_id;
      new.kind      := old.kind;
    else
      new.member_id := public.current_member_id();
    end if;
    new.verified_at := null;
    new.verified_by := null;
  end if;

  -- Fill in the amount and season from the schedule
  if new.kind = 'round' then
    select r.season_id into new.season_id from public.rounds r where r.id = new.round_id;
    if public.is_app_user() and not public.is_admin() then
      new.amount := public.round_fee(new.round_id);
    end if;
  elsif public.is_app_user() and not public.is_admin() then
    select s.annual_fee into new.amount from public.seasons s where s.id = new.season_id;
  end if;
  return new;
end;
$$;

create trigger guard_payments before insert or update on public.payments
  for each row execute function public.guard_payments();

-- Scores: members submit, admin confirms ---------------------------------
create function public.guard_scores()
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
  elsif new.status = 'confirmed' and (tg_op = 'INSERT' or old.status <> 'confirmed') then
    new.confirmed_at := coalesce(new.confirmed_at, now());
    new.confirmed_by := coalesce(new.confirmed_by, public.current_member_id());
  elsif new.status = 'submitted' then
    new.confirmed_at := null;
    new.confirmed_by := null;
  end if;
  return new;
end;
$$;

create trigger guard_scores before insert or update on public.scores
  for each row execute function public.guard_scores();

-- =====================================================================
-- Row Level Security
-- =====================================================================
alter table public.app_settings     enable row level security;
alter table public.members          enable row level security;
alter table public.member_contacts  enable row level security;
alter table public.seasons          enable row level security;
alter table public.game_formats     enable row level security;
alter table public.rounds           enable row level security;
alter table public.signups          enable row level security;
alter table public.payments         enable row level security;
alter table public.scores           enable row level security;

-- Read access for all members, write access for admins only
create policy "members read"  on public.app_settings for select to authenticated using (public.is_member());
create policy "admin write"   on public.app_settings for all    to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "members read"  on public.seasons      for select to authenticated using (public.is_member());
create policy "admin write"   on public.seasons      for all    to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "members read"  on public.game_formats for select to authenticated using (public.is_member());
create policy "admin write"   on public.game_formats for all    to authenticated using (public.is_admin()) with check (public.is_admin());

create policy "members read"  on public.rounds       for select to authenticated using (public.is_member());
create policy "admin write"   on public.rounds       for all    to authenticated using (public.is_admin()) with check (public.is_admin());

-- Members: everybody sees names; you may edit your own profile
-- (the guard trigger stops you from making yourself admin)
create policy "members read"  on public.members for select to authenticated
  using (public.is_member() or user_id = auth.uid());
create policy "edit own"      on public.members for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "admin write"   on public.members for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Contact details: only yourself and admins
create policy "read own"      on public.member_contacts for select to authenticated
  using (member_id = public.current_member_id());
create policy "admin write"   on public.member_contacts for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Sign-ups: everybody sees who is coming; you answer for yourself
-- while sign-up is open
create policy "members read"  on public.signups for select to authenticated using (public.is_member());
create policy "insert own"    on public.signups for insert to authenticated
  with check (member_id = public.current_member_id() and public.round_open_for_signup(round_id));
create policy "update own"    on public.signups for update to authenticated
  using (member_id = public.current_member_id() and public.round_open_for_signup(round_id))
  with check (member_id = public.current_member_id() and public.round_open_for_signup(round_id));
create policy "admin write"   on public.signups for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Payments: you see and mark your own; the admin sees and verifies all
create policy "read own"      on public.payments for select to authenticated
  using (member_id = public.current_member_id());
create policy "insert own"    on public.payments for insert to authenticated
  with check (member_id = public.current_member_id());
create policy "update own"    on public.payments for update to authenticated
  using (member_id = public.current_member_id() and verified_at is null)
  with check (member_id = public.current_member_id());
create policy "delete own"    on public.payments for delete to authenticated
  using (member_id = public.current_member_id() and verified_at is null);
create policy "admin write"   on public.payments for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Scores: you see your own and everybody's confirmed scores
create policy "members read"  on public.scores for select to authenticated
  using (member_id = public.current_member_id() or (status = 'confirmed' and public.is_member()));
create policy "insert own"    on public.scores for insert to authenticated
  with check (member_id = public.current_member_id());
create policy "update own"    on public.scores for update to authenticated
  using (member_id = public.current_member_id() and status = 'submitted')
  with check (member_id = public.current_member_id());
create policy "delete own"    on public.scores for delete to authenticated
  using (member_id = public.current_member_id() and status = 'submitted');
create policy "admin write"   on public.scores for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Logged-out visitors get nothing
revoke all on all tables in schema public from anon;

-- =====================================================================
-- Views (run with the caller's rights, so RLS above applies)
-- =====================================================================

-- Every score with its round, and whether it is among the member's best N
-- confirmed scores of the season ("counting").
create view public.score_details with (security_invoker = true) as
with base as (
  select sc.*,
         r.season_id,
         r.play_date,
         r.holes,
         r.format_id,
         s.best_scores_count,
         coalesce(f.team_score_counts, false) as team_score_counts
  from public.scores sc
  join public.rounds r       on r.id = sc.round_id
  join public.seasons s      on s.id = r.season_id
  left join public.game_formats f on f.id = r.format_id
),
eligible as (
  select b.id,
         row_number() over (partition by b.season_id, b.member_id
                            order by b.net_points desc, b.play_date, b.part) as season_rank
  from base b
  where b.status = 'confirmed'
    and (b.part <> 'team' or b.team_score_counts)
)
select b.id, b.round_id, b.member_id, b.part, b.points, b.penalty, b.net_points,
       b.hcp, b.status, b.submitted_at, b.confirmed_at,
       b.season_id, b.play_date, b.holes, b.format_id,
       e.season_rank,
       coalesce(e.season_rank <= b.best_scores_count, false) as counting
from base b
left join eligible e on e.id = b.id;

-- Season leaderboard (Green Jacket): sum of each member's best N scores
create view public.season_leaderboard with (security_invoker = true) as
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
where d.status = 'confirmed'
group by d.season_id, d.member_id, m.full_name, m.hcp;

grant select on public.score_details, public.season_leaderboard to authenticated;
