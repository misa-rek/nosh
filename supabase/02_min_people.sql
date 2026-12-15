-- NOSH update: "goes ahead with at least N people" for plans.
-- Paste into Supabase > SQL Editor > New query, then Run. Safe to run once.
alter table public.events
  add column if not exists min_people int check (min_people between 2 and 50);
