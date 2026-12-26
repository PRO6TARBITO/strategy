create table cfg(id int primary key default 1, team_code text, admin_pin text, size int,
  cur int default 0, show boolean default false, picks jsonb default '{}', plan text default '');
create table votes(tok uuid, q int, need int check(need between 0 and 2), can int check(can between 0 and 2),
  note text, primary key(tok,q));
alter table cfg enable row level security;
alter table votes enable row level security;
revoke all on cfg, votes from anon, authenticated;

-- این سه مقدار را عوض کن: کد ورود تیم، رمز مدیر، تعداد اعضا (خودت هم جزوشان)
insert into cfg(team_code,admin_pin,size) values ('TEAM-CODE-1405','MODIR-RAMZ-9876',10);

create function api(code text, tok uuid, act text, data jsonb default '{}', pin text default '')
returns jsonb language plpgsql security definer set search_path=public as $$
declare c cfg; adm boolean; res jsonb;
begin
  select * into c from cfg where id=1 for update;
  if code is distinct from c.team_code then raise exception 'BADCODE'; end if;
  adm := pin = c.admin_pin;
  if pin <> '' and not adm then raise exception 'BADPIN'; end if;
  if act='vote' then
    if (data->>'q')::int <> c.cur or c.show or c.cur not between 1 and 40 then raise exception 'CLOSED'; end if;
    if not exists(select 1 from votes v where v.tok=api.tok)
       and (select count(distinct v.tok) from votes v) >= c.size then raise exception 'FULL'; end if;
    insert into votes values(tok,c.cur,(data->>'need')::int,(data->>'can')::int,left(data->>'note',300))
    on conflict on constraint votes_pkey do update set need=excluded.need, can=excluded.can, note=excluded.note;
  elsif act in ('set','reset') then
    if not adm then raise exception 'BADPIN'; end if;
    if act='reset' then
      delete from votes where true;
      update cfg set cur=0, show=false, picks='{}', plan='' where id=1;
    else
      update cfg set cur=coalesce((data->>'cur')::int,cfg.cur), show=coalesce((data->>'show')::boolean,cfg.show),
        picks=coalesce(data->'picks',cfg.picks), plan=coalesce(data->>'plan',cfg.plan) where id=1;
    end if;
    select * into c from cfg where id=1;
  end if;
  select coalesce(jsonb_object_agg(q,r),'{}') into res from (
    select v.q, jsonb_build_object('n',count(*),
      'u',count(*) filter(where v.need is null or v.can is null),
      'need',avg(v.need),'can',avg(v.can),
      'yes',count(*) filter(where v.need+v.can>=3),
      'no',count(*) filter(where v.need+v.can<3),
      'notes',coalesce(jsonb_agg(v.note order by md5(v.note)) filter(where v.note<>''),'[]')) r
    from votes v
    -- نتیجه فقط با حداقل ۳ رأی؛ عضو عادی فقط پس از نمایش
    where adm or c.cur=41 or v.q<c.cur or (v.q=c.cur and c.show)
    group by v.q having count(*)>=3) t;
  return jsonb_build_object('cur',c.cur,'show',c.show,'size',c.size,'picks',c.picks,'plan',c.plan,'admin',adm,'res',res,
    'voted',(select count(*) from votes v where v.q=c.cur),
    'mine',(select to_jsonb(v)-'tok' from votes v where v.tok=api.tok and v.q=c.cur));
end $$;
grant execute on function api to anon;
