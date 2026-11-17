-- Run once in the Supabase SQL editor on an existing database, before deploying the app that writes this kind.
-- A third type of note, lessons, beside pro and perso.
begin;

alter table public.notes drop constraint notes_kind_check;
alter table public.notes add constraint notes_kind_check check (kind in ('pro', 'perso', 'lessons'));

commit;
