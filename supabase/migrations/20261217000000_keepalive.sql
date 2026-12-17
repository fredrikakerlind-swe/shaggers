-- =============================================================================
-- Keep-alive: Supabase pauses free projects after about a week without use.
-- A scheduled job (Vercel Cron -> /api/keepalive in the member app) calls
-- public.keepalive() once a day, all year round, so the database never sleeps,
-- not even in the off-season.
--
-- The function writes a timestamp (a real database write, which counts as
-- activity) and returns it. It reveals nothing and changes nothing else, so it
-- is safe to let the not-logged-in role (anon) call it.
-- =============================================================================

create table public.keepalive (
  id boolean primary key default true check (id),
  pinged_at timestamptz not null default now(),
  ping_count bigint not null default 0
);
alter table public.keepalive enable row level security;
-- Only admins may read it (to see when the last ping happened). Nobody writes it except the function.
create policy keepalive_admin_read on public.keepalive for select to authenticated using (public.is_admin());
revoke all on public.keepalive from anon;

insert into public.keepalive (id) values (true);

create or replace function public.keepalive()
returns timestamptz
language sql
security definer
set search_path = public
as $$
  update public.keepalive
     set pinged_at = now(), ping_count = ping_count + 1
   where id
  returning pinged_at;
$$;

revoke all on function public.keepalive() from public;
grant execute on function public.keepalive() to anon, authenticated;
