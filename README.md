# NOSH: Nelson Off-Shift Hangouts

A small social board for doctors at Nelson Hospital: post a plan, see who's in, meet people from other departments.

- `index.html`: the whole app (one page, hosted on GitHub Pages)
- `supabase/01_setup.sql`: database tables, safety rules and the invite-code check
- `supabase/test_rules.sql`: a self-cleaning test of the safety rules

The Supabase key in `index.html` is the public "publishable" key, which is designed to be in a website. The invite code is stored only in the database. Never put the database password or secret key in this repository.

NOSH is run by Nelson doctors, for fun. It is not an official Health NZ service. Never post patient information.
