-- Run ONCE in Supabase → SQL Editor after the migrations.
-- Adds the first members. Change the names and e-mail addresses!
-- (Later, Peter adds members in Shaggers Admin.)

with peter as (
  insert into public.members (full_name, is_admin, language)
  values ('Peter Bambury', true, 'en')
  returning id
)
insert into public.member_contacts (member_id, email)
select id, 'peter@example.com' from peter;   -- <-- Peter's real e-mail

with me as (
  insert into public.members (full_name, is_admin, language)
  values ('Fredrik Åkerlind', true, 'sv')
  returning id
)
insert into public.member_contacts (member_id, email)
select id, 'you@example.com' from me;        -- <-- your real e-mail

-- Peter's Swish number and name shown on the Swish button
update public.app_settings
   set swish_number = '0700000000',          -- <-- Peter's Swish number
       swish_payee_name = 'Peter Bambury';
