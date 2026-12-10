-- =====================================================================
-- Admin helpers
-- =====================================================================

-- Create a new season by copying the settings and schedule of an earlier
-- season. Every date is moved to the same weekday in the new year
-- (e.g. Sunday 19 April 2026 -> Sunday 18 April 2027).
-- Runs with the caller's rights, so RLS applies, and checks admin itself.
create function public.create_season_from(p_source uuid, p_year int)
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

  return v_new;
end;
$$;

revoke all on function public.create_season_from(uuid, int) from public, anon;
grant execute on function public.create_season_from(uuid, int) to authenticated;

-- Make one season the current one (the one the member app shows)
create function public.set_current_season(p_season uuid)
returns void
language plpgsql
set search_path = public
as $$
begin
  if public.is_app_user() and not public.is_admin() then
    raise exception 'Only an admin can do this' using errcode = '42501';
  end if;
  update public.seasons set is_current = false where is_current and id <> p_season;
  update public.seasons set is_current = true where id = p_season;
end;
$$;

revoke all on function public.set_current_season(uuid) from public, anon;
grant execute on function public.set_current_season(uuid) to authenticated;

-- Address of the member app, used for login e-mails sent from the admin app
alter table public.app_settings add column member_app_url text;
