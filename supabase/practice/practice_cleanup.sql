-- =============================================================================
-- Removes everything from the practice: both PRACTICE rounds with their
-- sign-ups, start lists, scores, payments and notifications, guests that no
-- longer play in any round, and the "Practice Player" members.
-- =============================================================================
delete from public.rounds where title_en like 'PRACTICE%';
delete from public.members m
 where m.is_guest and not exists (select 1 from public.signups s where s.member_id = m.id);
delete from public.members where full_name like 'Practice Player %' and user_id is null;

select (select count(*) from rounds where title_en like 'PRACTICE%') as practice_rounds_left,
       (select count(*) from members where is_guest) as guests_left;
