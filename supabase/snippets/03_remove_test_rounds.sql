-- Removes the test rounds (and their sign-ups, payments and scores).
delete from public.rounds where title_en like 'TEST %';
