-- NOSH safety-rule test: makes 3 pretend users, checks the rules, then deletes them.
create temp table t(n serial, check_name text, result text);
grant all on t to authenticated;
grant usage on sequence t_n_seq to authenticated;
insert into auth.users (id, aud, role) values
  ('aaaaaaaa-0000-0000-0000-000000000001','authenticated','authenticated'),
  ('aaaaaaaa-0000-0000-0000-000000000002','authenticated','authenticated'),
  ('aaaaaaaa-0000-0000-0000-000000000003','authenticated','authenticated');
set role authenticated;

select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}',false);
do $$ begin perform public.join_nosh('wrong','B','ICU','SMO',''); insert into t(check_name,result) values('Wrong code is rejected','NO - joined'); exception when others then insert into t(check_name,result) values('Wrong code is rejected','yes'); end $$;

select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}',false);
do $$ begin perform public.join_nosh('nelson','A','ED','RMO','walks'); insert into t(check_name,result) values('Right code is accepted','yes'); exception when others then insert into t(check_name,result) values('Right code is accepted','NO: '||sqlerrm); end $$;
do $$ begin insert into public.events (host_id,title,starts_at,place,activity,effort,spot_limit) values (auth.uid(),'Test walk',now()+interval '1 day','Beach','Outdoors','Chill',2); insert into t(check_name,result) select 'Host is auto "in"', case when count(*)=1 then 'yes' else 'NO' end from public.rsvps; exception when others then insert into t(check_name,result) values('Posting a plan works','NO: '||sqlerrm); end $$;
do $$ begin update public.profiles set is_admin=true where id=auth.uid(); insert into t(check_name,result) values('Members cannot make themselves admin','NO - allowed'); exception when others then insert into t(check_name,result) values('Members cannot make themselves admin','yes'); end $$;
do $$ begin insert into t(check_name,result) select 'Invite code is hidden from the app','NO - readable' from public.app_settings; exception when others then insert into t(check_name,result) values('Invite code is hidden from the app','yes'); end $$;

select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}',false);
do $$ declare c int; begin select count(*) into c from public.events; insert into t(check_name,result) values('Non-members see no plans', case when c=0 then 'yes' else 'NO' end); end $$;
do $$ begin perform public.join_nosh('NELSON','B','ICU','SMO',''); insert into t(check_name,result) values('Code works in capitals too','yes'); exception when others then insert into t(check_name,result) values('Code works in capitals too','NO: '||sqlerrm); end $$;
do $$ declare e uuid; begin select id into e from public.events limit 1; insert into public.rsvps(event_id,user_id) values (e, auth.uid()); insert into t(check_name,result) values('Members can tap "I''m in"','yes'); exception when others then insert into t(check_name,result) values('Members can tap "I''m in"','NO: '||sqlerrm); end $$;
do $$ declare c int; begin delete from public.events; select count(*) into c from public.events; insert into t(check_name,result) values('Others cannot delete your plan', case when c=1 then 'yes' else 'NO - deleted' end); end $$;

select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000003","role":"authenticated"}',false);
do $$ declare e uuid; begin perform public.join_nosh('nelson','C','Paeds','RMO',''); select id into e from public.events limit 1; insert into public.rsvps(event_id,user_id) values (e, auth.uid()); insert into t(check_name,result) values('Full plan blocks extra people','NO - allowed'); exception when others then insert into t(check_name,result) values('Full plan blocks extra people','yes'); end $$;
do $$ declare e uuid; begin select id into e from public.events limit 1; insert into public.replies(event_id,user_id,body) values (e, auth.uid(), 'running late'); insert into t(check_name,result) values('Quick replies work','yes'); exception when others then insert into t(check_name,result) values('Quick replies work','NO: '||sqlerrm); end $$;

reset role;
update public.events set starts_at = now() - interval '1 hour';
set role authenticated;
select set_config('request.jwt.claims','{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}',false);
do $$ declare f int; begin f := public.new_faces(auth.uid()); insert into t(check_name,result) values('New faces count (A met B = 1)', case when f=1 then 'yes' else 'NO: '||f end); end $$;

reset role;
delete from auth.users where id in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000003');
insert into t(check_name,result) select 'Test data cleaned up', case when (select count(*) from public.profiles)=0 and (select count(*) from public.events)=0 then 'yes' else 'NO' end;
select check_name, result from t order by n;
