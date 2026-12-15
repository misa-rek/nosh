-- NOSH safety-rule test. Uses 3 pretend users, touches only their own rows, then deletes them.
-- Safe to run on the live database. Read the results table at the end: every row should say "yes".
drop table if exists pg_temp.t, pg_temp.code_tmp;
create temp table t(n serial, check_name text, result text);
grant all on t to authenticated;
grant usage on sequence t_n_seq to authenticated;
insert into auth.users (id, aud, role) values
  ('aaaaaaaa-0000-0000-0000-000000000001','authenticated','authenticated'),
  ('aaaaaaaa-0000-0000-0000-000000000002','authenticated','authenticated'),
  ('aaaaaaaa-0000-0000-0000-000000000003','authenticated','authenticated');
set role authenticated;

-- B tries a wrong code, and is not yet a member
select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}',false);
do $$ begin perform public.join_nosh('definitely-wrong','B','ICU','SMO',''); insert into t(check_name,result) values('Wrong code is rejected','NO - joined'); exception when others then insert into t(check_name,result) values('Wrong code is rejected','yes'); end $$;
do $$ declare c int; begin select count(*) into c from public.profiles; insert into t(check_name,result) values('Non-members see no members', case when c=0 then 'yes' else 'NO: '||c end); end $$;
do $$ declare c int; begin select count(*) into c from public.events; insert into t(check_name,result) values('Non-members see no plans', case when c=0 then 'yes' else 'NO: '||c end); end $$;

-- A joins with the real code (read from settings by the test itself) and posts a test plan
reset role;
create temp table code_tmp as select invite_code from public.app_settings limit 1;
grant select on code_tmp to authenticated;
set role authenticated;
select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}',false);
do $$ begin perform public.join_nosh((select upper(invite_code) from code_tmp),'TestA','ED','RMO',''); insert into t(check_name,result) values('Right code works (any capitals)','yes'); exception when others then insert into t(check_name,result) values('Right code works (any capitals)','NO: '||sqlerrm); end $$;
do $$ begin insert into public.events (id,host_id,title,starts_at,place,activity,effort,spot_limit,min_people) values ('bbbbbbbb-0000-0000-0000-000000000001',auth.uid(),'TEST plan',now()+interval '1 day','Test','Outdoors','Chill',2,2); insert into t(check_name,result) select 'Host is automatically in', case when count(*)=1 then 'yes' else 'NO' end from public.rsvps where event_id='bbbbbbbb-0000-0000-0000-000000000001'; exception when others then insert into t(check_name,result) values('Posting a plan works','NO: '||sqlerrm); end $$;
do $$ begin update public.profiles set is_admin=true where id=auth.uid(); insert into t(check_name,result) values('Members cannot make themselves admin','NO - allowed'); exception when others then insert into t(check_name,result) values('Members cannot make themselves admin','yes'); end $$;
do $$ begin perform 1 from public.app_settings; insert into t(check_name,result) values('Invite code hidden from the app','NO - readable'); exception when others then insert into t(check_name,result) values('Invite code hidden from the app','yes'); end $$;

-- B joins, taps I'm in, tries to delete and edit A's plan
select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}',false);
do $$ begin perform public.join_nosh((select invite_code from code_tmp),'TestB','ICU','SMO',''); insert into public.rsvps(event_id,user_id) values ('bbbbbbbb-0000-0000-0000-000000000001', auth.uid()); insert into t(check_name,result) values('Members can tap I''m in','yes'); exception when others then insert into t(check_name,result) values('Members can tap I''m in','NO: '||sqlerrm); end $$;
do $$ declare c int; begin delete from public.events where id='bbbbbbbb-0000-0000-0000-000000000001'; update public.events set title='HACKED' where id='bbbbbbbb-0000-0000-0000-000000000001'; select count(*) into c from public.events where id='bbbbbbbb-0000-0000-0000-000000000001' and title='TEST plan'; insert into t(check_name,result) values('Others cannot delete or edit your plan', case when c=1 then 'yes' else 'NO' end); end $$;
do $$ begin insert into public.rsvps(event_id,user_id) values ('bbbbbbbb-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000003'); insert into t(check_name,result) values('Cannot sign someone else up','NO - allowed'); exception when others then insert into t(check_name,result) values('Cannot sign someone else up','yes'); end $$;

-- C joins and tries a full plan (limit 2)
select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000003","role":"authenticated"}',false);
select public.join_nosh((select invite_code from code_tmp),'TestC','Paeds','RMO','');
do $$ begin insert into public.rsvps(event_id,user_id) values ('bbbbbbbb-0000-0000-0000-000000000001', auth.uid()); insert into t(check_name,result) values('Full plan blocks extra people','NO - allowed'); exception when others then insert into t(check_name,result) values('Full plan blocks extra people','yes'); end $$;
do $$ begin insert into public.replies(event_id,user_id,body) values ('bbbbbbbb-0000-0000-0000-000000000001', auth.uid(), 'running late'); insert into t(check_name,result) values('Quick replies work','yes'); exception when others then insert into t(check_name,result) values('Quick replies work','NO: '||sqlerrm); end $$;

-- New faces: move only the test plan into the past
reset role;
update public.events set starts_at = now() - interval '1 hour' where id='bbbbbbbb-0000-0000-0000-000000000001';
set role authenticated;
select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}',false);
do $$ declare f int; begin f := public.new_faces(auth.uid()); insert into t(check_name,result) values('New faces count works', case when f=1 then 'yes' else 'NO: '||f end); end $$;

-- Clean up only the pretend users (their profiles, plans, RSVPs and replies go with them)
reset role;
select set_config('request.jwt.claims','',false);
delete from auth.users where id in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000003');
insert into t(check_name,result) select 'Test data cleaned up', case when not exists (select 1 from public.events where id='bbbbbbbb-0000-0000-0000-000000000001') and not exists (select 1 from public.profiles where id::text like 'aaaaaaaa-0000%') then 'yes' else 'NO' end;
select check_name, result from t order by n;
