-- =====================================================================
-- AgroInversión · Esquema de Supabase
-- Ejecuta TODO este archivo una sola vez en: Supabase > SQL Editor.
-- Luego ejecuta 02_primer_admin.sql con tu correo.
--
-- Modelo de acceso:
--   * Administrador y ayudantes: inician sesión con correo (Supabase Auth).
--     Sus permisos salen de la tabla public.staff.
--   * Clientes: entran solo con su número de teléfono (sin autenticación).
--     Todo pasa por funciones RPC; las tablas no son accesibles directamente.
-- =====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- Las funciones de cliente cambian de firma (ahora usan sesión): se recrean siempre
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and (p.proname like 'client\_%' or p.proname = '_client') loop
    execute 'drop function if exists ' || f.sig;
  end loop;
end $$;

-- ---------------------------------------------------------------- tablas
create table if not exists public.staff (
  email      text primary key check (email = lower(email)),
  name       text not null default '',
  role       text not null check (role in ('admin','helper')),
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.settings (key text primary key, value text not null);

create table if not exists public.clients (
  id          bigserial primary key,
  phone       text not null unique,
  name        text not null,
  login_pass  text,                                -- contraseña de acceso (hash bcrypt)
  login_fails int  not null default 0,
  login_lock  timestamptz,
  wd_pass     text not null,                       -- clave de retiro, aparte (hash bcrypt)
  wd_fails    int  not null default 0,
  wd_lock     timestamptz,
  invest      bigint not null default 0 check (invest >= 0),
  earned      bigint not null default 0 check (earned >= 0),
  ref_code    text not null unique,
  referred_by bigint references public.clients(id),
  created_at  timestamptz not null default now()
);

alter table public.clients add column if not exists login_pass text;
alter table public.clients add column if not exists login_fails int not null default 0;
alter table public.clients add column if not exists login_lock timestamptz;

create table if not exists public.client_sessions (
  token_hash text primary key,
  client_id  bigint not null references public.clients(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index if not exists client_sessions_client on public.client_sessions(client_id);

create table if not exists public.projects (
  id            bigserial primary key,
  name          text not null,
  crop          text not null default '',
  description   text not null default '',
  price         bigint not null,
  total         int not null,
  sold          int not null default 0,
  status        text not null default 'Borrador',
  cover         text,
  daily_per_ha  bigint not null default 0,
  require_full  int not null default 1,
  last_accrual  date,
  completed_at  timestamptz,
  profit_pct    int not null default 0,
  cycle_days    int not null default 0,
  withdraw_days int not null default 0,
  cycle_start   date
);

create table if not exists public.holdings (
  id         bigserial primary key,
  client_id  bigint not null references public.clients(id),
  project_id bigint not null references public.projects(id),
  milli      int not null,
  source     text not null,
  cost       bigint not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists holdings_client on public.holdings(client_id);
create index if not exists holdings_project on public.holdings(project_id);

create table if not exists public.deposits (
  id          bigserial primary key,
  client_id   bigint not null references public.clients(id),
  amount      bigint not null,
  ref         text not null unique,
  status      text not null default 'Pendiente',
  receipt     text,
  reviewed_by text,
  created_at  timestamptz not null default now()
);
create index if not exists deposits_client on public.deposits(client_id);

create table if not exists public.withdrawals (
  id         bigserial primary key,
  client_id  bigint not null references public.clients(id),
  amount     bigint not null,
  fee        bigint not null default 0,
  lots       jsonb not null default '[]',
  bank       text not null,
  status     text not null default 'Pendiente',
  created_at timestamptz not null default now(),
  due_at     timestamptz not null,
  done_at    timestamptz,
  handled_by text
);
create index if not exists withdrawals_client on public.withdrawals(client_id);

create table if not exists public.ledger (
  id         bigserial primary key,
  client_id  bigint not null references public.clients(id),
  type       text not null,
  detail     text not null default '',
  amount     bigint not null default 0,
  project_id bigint references public.projects(id),
  created_at timestamptz not null default now()
);
create index if not exists ledger_client on public.ledger(client_id);

create table if not exists public.updates (
  id         bigserial primary key,
  project_id bigint not null references public.projects(id),
  stage      text not null,
  body       text not null,
  image      text,
  created_at timestamptz not null default now()
);

create table if not exists public.payouts (
  id         bigserial primary key,
  project_id bigint not null references public.projects(id),
  kind       text not null,
  per_ha     bigint not null,
  note       text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.levels (
  id         bigserial primary key,
  name       text not null,
  people     int not null,
  first_milli int not null
);

create table if not exists public.news (
  id          bigserial primary key,
  kind        text not null,
  title       text not null,
  body        text not null,
  image       text,
  active      boolean not null default true,
  every_login boolean not null default false,
  expires_at  timestamptz,
  created_at  timestamptz not null default now()
);
create table if not exists public.news_seen (
  client_id bigint not null references public.clients(id),
  news_id   bigint not null references public.news(id) on delete cascade,
  primary key (client_id, news_id)
);

create table if not exists public.fee_tiers (
  id         bigserial primary key,
  min_amount bigint not null unique,
  pct        int not null default 0,
  fixed      bigint not null default 0
);

create table if not exists public.rewards (
  id         bigserial primary key,
  client_id  bigint not null references public.clients(id),
  project_id bigint not null references public.projects(id),
  day        date not null,
  amount     bigint not null,
  status     text not null default 'Pendiente',
  expires_day date not null,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  unique (client_id, project_id, day)
);
create index if not exists rewards_client on public.rewards(client_id, status);

create table if not exists public.earn_lots (
  id         bigserial primary key,
  client_id  bigint not null references public.clients(id),
  project_id bigint not null references public.projects(id),
  amount     bigint not null,
  remaining  bigint not null
);
create index if not exists earn_lots_client on public.earn_lots(client_id);

create table if not exists public.task_runs (
  id        bigserial primary key,
  client_id bigint not null references public.clients(id),
  day       date not null,
  type      text not null,
  payload   jsonb not null,
  answer    text not null,
  status    text not null default 'Pendiente'
);
create index if not exists task_runs_client on public.task_runs(client_id, day);

create table if not exists public.task_days (
  client_id bigint not null references public.clients(id),
  day       date not null,
  fails     int not null default 0,
  claimed   bigint not null default 0,
  primary key (client_id, day)
);

create table if not exists public.resets (
  id         bigserial primary key,
  client_id  bigint not null references public.clients(id),
  kind       text not null default 'withdraw',
  status     text not null default 'Pendiente',
  code_hash  text,
  tries      int not null default 0,
  expires_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.audit (
  id        bigserial primary key,
  ts        timestamptz not null default now(),
  actor     text not null default '',
  action    text not null,
  detail    text not null default '{}',
  ip        text not null default '',
  prev_hash text,
  hash      text
);

-- Bloquea acceso directo: todo pasa por funciones RPC
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

-- ------------------------------------------------------ datos de configuración
insert into public.settings(key, value) values
  ('withdraw_hours','72'),
  ('min_withdraw','20000'),
  ('capital_to_earned','0'),
  ('task_start','06:00'),
  ('task_end','20:00'),
  ('tasks_required','2'),
  ('reward_valid_days','1'),
  ('tasks_enabled','riego,abono,cosecha,siembra,plagas,canasta,adivinanza,ciclo,clima'),
  ('invite_code', upper(substr(encode(extensions.gen_random_bytes(6),'hex'),1,8)))
on conflict (key) do nothing;

insert into public.levels(name, people, first_milli)
select * from (values ('Bronce',3,20),('Plata',10,40),('Oro',25,70),('Diamante',50,100)) v(n,p,f)
where not exists (select 1 from public.levels);

-- ----------------------------------------------------------- auditoría encadenada
create or replace function public._audit_digest(p_prev text, p_ts timestamptz, p_actor text, p_action text, p_detail text, p_ip text)
returns text language sql immutable set search_path = public, extensions, pg_temp as $$
  select encode(extensions.digest(coalesce(p_prev,'') || to_char(p_ts at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') || p_actor || p_action || p_detail || p_ip, 'sha256'), 'hex')
$$;

create or replace function public._audit_chain() returns trigger language plpgsql set search_path = public, extensions, pg_temp as $$
begin
  perform pg_advisory_xact_lock(7001);
  select hash into new.prev_hash from public.audit order by id desc limit 1;
  new.hash := public._audit_digest(new.prev_hash, new.ts, new.actor, new.action, new.detail, new.ip);
  return new;
end $$;
drop trigger if exists audit_chain on public.audit;
create trigger audit_chain before insert on public.audit for each row execute function public._audit_chain();

create or replace function public._aud(p_actor text, p_action text, p_detail jsonb default '{}')
returns void language sql set search_path = public, extensions, pg_temp as $$
  insert into public.audit(actor, action, detail) values (coalesce(p_actor,''), p_action, coalesce(p_detail,'{}'::jsonb)::text)
$$;

-- ---------------------------------------------------------------- utilidades
create or replace function public._today() returns date language sql stable as
$$ select (now() at time zone 'America/Guatemala')::date $$;

create or replace function public._gt_hm() returns text language sql stable as
$$ select to_char(now() at time zone 'America/Guatemala', 'HH24:MI') $$;

create or replace function public._set(p_key text) returns text language sql stable set search_path = public, pg_temp as
$$ select value from public.settings where key = p_key $$;

create or replace function public._q(c bigint) returns text language sql immutable as
$$ select 'Q' || to_char(c / 100.0, 'FM999999999990.00') $$;

create or replace function public._ha_txt(m int) returns text language sql immutable as
$$ select trim(trailing '.' from trim(trailing '0' from (m / 1000.0)::numeric(12,3)::text)) $$;

create or replace function public._rnd(n int, alphabet text) returns text language plpgsql set search_path = public, extensions, pg_temp as $$
declare r text := ''; b bytea := extensions.gen_random_bytes(n); i int;
begin
  for i in 0 .. n - 1 loop
    r := r || substr(alphabet, 1 + (get_byte(b, i) % length(alphabet)), 1);
  end loop;
  return r;
end $$;

create or replace function public._money(p numeric) returns bigint language plpgsql immutable as $$
declare n numeric;
begin
  if p is null then raise exception 'Monto inválido'; end if;
  n := round(p * 100);
  if n <= 0 or n > 10000000000 then raise exception 'Monto inválido'; end if;
  return n::bigint;
end $$;

create or replace function public._phone(p text) returns text language plpgsql immutable as $$
declare d text := regexp_replace(coalesce(p, ''), '\D', '', 'g');
begin
  if length(d) < 8 or length(d) > 15 then raise exception 'Teléfono inválido'; end if;
  return d;
end $$;

create or replace function public._img(p text) returns text language plpgsql immutable as $$
begin
  if p is null or p = '' then return null; end if;
  if length(p) > 900000 or p !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then
    raise exception 'Imagen inválida o demasiado grande';
  end if;
  return p;
end $$;

create or replace function public._url(p text) returns text language plpgsql immutable as $$
begin
  if p is null or p = '' then return null; end if;
  if length(p) > 600 or p !~ '^https://[^\s]+$' then raise exception 'Dirección de imagen inválida'; end if;
  return p;
end $$;

-- ------------------------------------------------------------ acceso (staff / cliente)
create or replace function public._staff() returns public.staff
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
declare v_uid uuid := auth.uid(); v_email text; r public.staff;
begin
  if v_uid is null then raise exception 'Inicia sesión con tu correo'; end if;
  select lower(email) into v_email from auth.users where id = v_uid and email_confirmed_at is not null;
  if v_email is null then raise exception 'Confirma tu correo para continuar'; end if;
  select * into r from public.staff where email = v_email and active;
  if not found then raise exception 'Este correo no tiene acceso. Pide al administrador que lo agregue.'; end if;
  return r;
end $$;

create or replace function public._admin() returns public.staff
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
declare r public.staff := public._staff();
begin
  if r.role <> 'admin' then raise exception 'Solo el administrador puede hacer esto'; end if;
  return r;
end $$;

create or replace function public._client(p_token text, p_lock boolean default true) returns public.clients
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients; h text;
begin
  if p_token is null or length(p_token) < 32 or length(p_token) > 200 then raise exception 'Sesión requerida'; end if;
  h := encode(extensions.digest(p_token, 'sha256'), 'hex');
  if p_lock then
    select c.* into u from public.clients c join public.client_sessions x on x.client_id = c.id
     where x.token_hash = h and x.expires_at > now() for update of c;
  else
    select c.* into u from public.clients c join public.client_sessions x on x.client_id = c.id
     where x.token_hash = h and x.expires_at > now();
  end if;
  if not found then raise exception 'Sesión requerida'; end if;
  return u;
end $$;

create or replace function public._new_session(p_client bigint) returns text
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare t text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  delete from public.client_sessions where expires_at < now();
  insert into public.client_sessions(token_hash, client_id, expires_at)
  values (encode(extensions.digest(t, 'sha256'), 'hex'), p_client, now() + interval '60 days');
  return t;
end $$;

create or replace function public._valid_refs(p_id bigint) returns int language sql stable set search_path = public, pg_temp as $$
  select count(*)::int from public.clients c where c.referred_by = p_id
    and exists (select 1 from public.holdings h where h.client_id = c.id and h.source in ('compra','reinversion'))
$$;

create or replace function public._led(p_client bigint, p_type text, p_detail text, p_amount bigint, p_project bigint default null)
returns void language sql set search_path = public, pg_temp as $$
  insert into public.ledger(client_id, type, detail, amount, project_id) values (p_client, p_type, p_detail, p_amount, p_project)
$$;

-- ----------------------------------------------------------- billetera y lotes
create or replace function public._is_locked(p_project bigint, p_t date) returns boolean language sql stable set search_path = public, pg_temp as $$
  select coalesce((select p.withdraw_days > 0 and p.status <> 'Finalizado'
                          and (p.cycle_start is null or p.cycle_start + p.withdraw_days > p_t)
                   from public.projects p where p.id = p_project), false)
$$;

create or replace function public._wallet(p_uid bigint) returns jsonb language plpgsql stable set search_path = public, pg_temp as $$
declare t date := public._today(); e bigint; lots_sum bigint; free bigint; locked bigint := 0; pend jsonb;
begin
  select earned into e from public.clients where id = p_uid;
  select coalesce(sum(remaining), 0) into lots_sum from public.earn_lots where client_id = p_uid and remaining > 0;
  free := greatest(0, e - lots_sum);
  select coalesce(sum(remaining), 0) into locked from public.earn_lots l where l.client_id = p_uid and l.remaining > 0 and public._is_locked(l.project_id, t);
  free := free + (lots_sum - locked);
  select coalesce(jsonb_agg(jsonb_build_object('project_id', x.pid, 'name', x.name, 'amount', x.amt,
           'unlock', case when x.cs is null then null else x.cs + x.wd end) order by x.pid), '[]') into pend
  from (select l.project_id pid, p.name, sum(l.remaining) amt, p.cycle_start cs, p.withdraw_days wd
        from public.earn_lots l join public.projects p on p.id = l.project_id
        where l.client_id = p_uid and l.remaining > 0 and public._is_locked(l.project_id, t)
        group by l.project_id, p.name, p.cycle_start, p.withdraw_days) x;
  return jsonb_build_object('earned', e, 'withdrawable', free, 'locked', locked, 'pending', pend);
end $$;

create or replace function public._consume(p_uid bigint, p_amount bigint, p_only_free boolean) returns jsonb
language plpgsql set search_path = public, pg_temp as $$
declare t date := public._today(); need bigint := p_amount; used jsonb := '[]'; legacy bigint; fl bigint; l record; tk bigint;
begin
  select greatest(0, c.earned - coalesce((select sum(remaining) from public.earn_lots where client_id = c.id and remaining > 0), 0))
    into legacy from public.clients c where c.id = p_uid;
  fl := least(need, legacy);
  if fl > 0 then used := used || jsonb_build_array(jsonb_build_object('id', 0, 'take', fl)); need := need - fl; end if;
  for l in select * from public.earn_lots where client_id = p_uid and remaining > 0 order by id for update loop
    exit when need <= 0;
    continue when p_only_free and public._is_locked(l.project_id, t);
    tk := least(need, l.remaining);
    update public.earn_lots set remaining = remaining - tk where id = l.id;
    used := used || jsonb_build_array(jsonb_build_object('id', l.id, 'take', tk));
    need := need - tk;
  end loop;
  if need > 0 then raise exception 'Saldo insuficiente'; end if;
  return used;
end $$;

create or replace function public._restore(p_lots jsonb) returns void language plpgsql set search_path = public, pg_temp as $$
declare x jsonb;
begin
  for x in select * from jsonb_array_elements(coalesce(p_lots, '[]')) loop
    if (x->>'id')::bigint > 0 then
      update public.earn_lots set remaining = remaining + (x->>'take')::bigint where id = (x->>'id')::bigint;
    end if;
  end loop;
end $$;

create or replace function public._credit(p_uid bigint, p_pid bigint, p_amt bigint) returns void language plpgsql set search_path = public, pg_temp as $$
begin
  update public.clients set earned = earned + p_amt where id = p_uid;
  insert into public.earn_lots(client_id, project_id, amount, remaining) values (p_uid, p_pid, p_amt, p_amt);
end $$;

create or replace function public._fee_for(a bigint) returns bigint language sql stable set search_path = public, pg_temp as $$
  select coalesce((select round(a * t.pct / 10000.0)::bigint + t.fixed from public.fee_tiers t
                   where t.min_amount <= a order by t.min_amount desc limit 1), 0)
$$;

create or replace function public._mark_complete(p_id bigint) returns void language sql set search_path = public, pg_temp as $$
  update public.projects set completed_at = now(), last_accrual = public._today(), cycle_start = coalesce(cycle_start, public._today())
  where id = p_id and sold >= total and completed_at is null
$$;

create or replace function public._give(p_uid bigint, p_pid bigint, p_m int, p_src text, p_cost bigint) returns void
language plpgsql set search_path = public, pg_temp as $$
begin
  insert into public.holdings(client_id, project_id, milli, source, cost) values (p_uid, p_pid, p_m, p_src, p_cost);
  update public.projects set sold = sold + p_m where id = p_pid;
  update public.projects set status = 'Agotado' where id = p_pid and status = 'Disponible' and sold >= total;
  perform public._mark_complete(p_pid);
end $$;

create or replace function public._public_settings() returns jsonb language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'withdraw_hours', public._set('withdraw_hours')::int,
    'min_withdraw', public._set('min_withdraw')::bigint,
    'capital_to_earned', public._set('capital_to_earned') = '1',
    'fee_tiers', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'min_amount', min_amount, 'pct', pct, 'fixed', fixed) order by min_amount) from public.fee_tiers), '[]'))
$$;

-- ----------------------------------------------------- ganancia diaria (acumulación)
create or replace function public._accrue() returns void language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare t date := public._today(); vd int := greatest(1, coalesce(public._set('reward_valid_days')::int, 1));
        p record; days int; i int; d date; ex date; st text; n int; tot bigint;
begin
  perform pg_advisory_xact_lock(7002);
  update public.rewards set status = 'Vencida' where status = 'Pendiente' and expires_day < t;
  for p in select * from public.projects where daily_per_ha > 0 and status in ('Disponible','Agotado','En producción') order by id loop
    continue when p.require_full = 1 and p.sold < p.total;
    if p.last_accrual is null then update public.projects set last_accrual = t where id = p.id; continue; end if;
    days := least(366, t - p.last_accrual);
    continue when days <= 0;
    n := 0; tot := 0;
    for i in 1 .. days loop
      d := p.last_accrual + i; ex := d + (vd - 1);
      st := case when ex < t then 'Vencida' else 'Pendiente' end;
      with ins as (
        insert into public.rewards(client_id, project_id, day, amount, status, expires_day)
        select h.client_id, p.id, d, floor(sum(h.milli) * p.daily_per_ha / 1000.0)::bigint, st, ex
        from public.holdings h where h.project_id = p.id group by h.client_id
        having floor(sum(h.milli) * p.daily_per_ha / 1000.0) > 0
        on conflict (client_id, project_id, day) do nothing
        returning amount)
      select n + count(*), tot + coalesce(sum(case when st = 'Pendiente' then amount else 0 end), 0) into n, tot from ins;
    end loop;
    update public.projects set last_accrual = t where id = p.id;
    perform public._aud('', 'recompensas_generadas', jsonb_build_object('project', p.id, 'days', days, 'rewards', n, 'pendiente', tot));
  end loop;
end $$;

-- ================================================================= CLIENTES
create or replace function public.client_invite_check(p_code text) returns jsonb
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
declare c text := upper(trim(coalesce(p_code, ''))); u public.clients;
begin
  select * into u from public.clients where ref_code = c;
  if found then return jsonb_build_object('valid', true, 'inviter', split_part(u.name, ' ', 1)); end if;
  if c <> '' and c = public._set('invite_code') then return jsonb_build_object('valid', true, 'inviter', null); end if;
  return jsonb_build_object('valid', false);
end $$;

create or replace function public.client_register(p_name text, p_phone text, p_ref text, p_password text, p_wd_pass text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare ph text := public._phone(p_phone); nm text := trim(coalesce(p_name, '')); c text := upper(trim(coalesce(p_ref, ''))); r public.clients; rid bigint; nid bigint;
begin
  if length(nm) < 3 or length(nm) > 80 then raise exception 'Nombre inválido'; end if;
  if length(coalesce(p_password, '')) < 8 or length(p_password) > 72 then raise exception 'La contraseña de acceso debe tener entre 8 y 72 caracteres'; end if;
  if length(coalesce(p_wd_pass, '')) < 6 or length(p_wd_pass) > 72 then raise exception 'La clave de retiro debe tener al menos 6 caracteres'; end if;
  if p_password = p_wd_pass then raise exception 'La clave de retiro debe ser distinta de tu contraseña de acceso'; end if;
  select * into r from public.clients where ref_code = c;
  if found then rid := r.id;
  elsif c <> '' and c = public._set('invite_code') then rid := null;
  else raise exception 'Necesitas un código de invitación válido'; end if;
  if exists (select 1 from public.clients where phone = ph) then raise exception 'Este teléfono ya está registrado'; end if;
  loop
    begin
      insert into public.clients(phone, name, login_pass, wd_pass, ref_code, referred_by)
      values (ph, nm, extensions.crypt(p_password, extensions.gen_salt('bf')), extensions.crypt(p_wd_pass, extensions.gen_salt('bf')),
              public._rnd(8, 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'), rid)
      returning id into nid;
      exit;
    exception when unique_violation then
      if exists (select 1 from public.clients where phone = ph) then raise exception 'Este teléfono ya está registrado'; end if;
    end;
  end loop;
  perform public._aud(ph, 'registro', jsonb_build_object('referred_by', rid));
  return jsonb_build_object('ok', true, 'token', public._new_session(nid));
end $$;

create or replace function public.client_login(p_phone text, p_password text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare ph text; u public.clients; bad constant text := 'Teléfono o contraseña incorrectos';
begin
  begin ph := public._phone(p_phone); exception when others then return jsonb_build_object('fail', bad); end;
  select * into u from public.clients where phone = ph for update;
  if not found then
    perform extensions.crypt(coalesce(p_password, ''), extensions.gen_salt('bf'));   -- mismo tiempo de respuesta
    return jsonb_build_object('fail', bad);
  end if;
  if u.login_lock is not null and u.login_lock > now() then
    return jsonb_build_object('fail', 'Demasiados intentos. Inténtalo de nuevo en ' || greatest(1, ceil(extract(epoch from (u.login_lock - now())) / 60)::int) || ' minutos.');
  end if;
  if u.login_pass is null or u.login_pass <> extensions.crypt(coalesce(p_password, ''), u.login_pass) then
    update public.clients set
           login_lock = case when login_fails + 1 >= 5 then now() + interval '15 minutes' else login_lock end,
           login_fails = case when login_fails + 1 >= 5 then 0 else login_fails + 1 end
     where id = u.id;
    perform public._aud(ph, 'login_fallido');
    return jsonb_build_object('fail', bad);
  end if;
  update public.clients set login_fails = 0, login_lock = null where id = u.id;
  perform public._aud(ph, 'login');
  return jsonb_build_object('ok', true, 'token', public._new_session(u.id));
end $$;

create or replace function public.client_logout(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
begin
  if p_token is not null and length(p_token) between 32 and 200 then
    delete from public.client_sessions where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.client_change_password(p_token text, p_current text, p_new text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token);
begin
  if u.login_pass is null or u.login_pass <> extensions.crypt(coalesce(p_current, ''), u.login_pass) then
    return jsonb_build_object('fail', 'La contraseña actual es incorrecta');
  end if;
  if length(coalesce(p_new, '')) < 8 or length(p_new) > 72 then raise exception 'La contraseña nueva debe tener entre 8 y 72 caracteres'; end if;
  if extensions.crypt(p_new, u.wd_pass) = u.wd_pass then raise exception 'La contraseña de acceso debe ser distinta de tu clave de retiro'; end if;
  update public.clients set login_pass = extensions.crypt(p_new, extensions.gen_salt('bf')), login_fails = 0, login_lock = null where id = u.id;
  delete from public.client_sessions where client_id = u.id and token_hash <> encode(extensions.digest(p_token, 'sha256'), 'hex');
  perform public._aud(u.phone, 'contrasena_cambiada');
  return jsonb_build_object('ok', true);
end $$;

-- Recuperar contraseña de acceso: el cliente la solicita con su teléfono, el personal verifica
-- su identidad y emite un código de un solo uso.
create or replace function public.client_pw_reset_request(p_phone text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare ph text; u public.clients;
begin
  begin ph := public._phone(p_phone); exception when others then return jsonb_build_object('ok', true); end;
  select * into u from public.clients where phone = ph;
  if found then
    update public.resets set status = 'Vencido' where status = 'Emitido' and expires_at < now();
    if not exists (select 1 from public.resets where client_id = u.id and kind = 'login' and status in ('Pendiente','Emitido')) then
      insert into public.resets(client_id, kind) values (u.id, 'login');
      perform public._aud(ph, 'recuperacion_solicitada', jsonb_build_object('kind', 'login'));
    end if;
  end if;
  return jsonb_build_object('ok', true);   -- misma respuesta exista o no el teléfono
end $$;

create or replace function public.client_pw_reset_complete(p_phone text, p_code text, p_password text, p_confirm text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare ph text; u public.clients; r public.resets; c text := upper(trim(coalesce(p_code, ''))); bad constant text := 'Código inválido o vencido';
begin
  if length(coalesce(p_password, '')) < 8 or length(p_password) > 72 then raise exception 'La contraseña debe tener entre 8 y 72 caracteres'; end if;
  if p_password <> coalesce(p_confirm, '') then raise exception 'Las contraseñas no coinciden'; end if;
  begin ph := public._phone(p_phone); exception when others then return jsonb_build_object('fail', bad); end;
  select * into u from public.clients where phone = ph for update;
  if not found then return jsonb_build_object('fail', bad); end if;
  update public.resets set status = 'Vencido' where status = 'Emitido' and expires_at < now();
  select * into r from public.resets where client_id = u.id and kind = 'login' and status = 'Emitido' order by id desc limit 1 for update;
  if not found then return jsonb_build_object('fail', bad); end if;
  if r.code_hash <> encode(extensions.digest(c, 'sha256'), 'hex') then
    update public.resets set tries = tries + 1, status = case when tries + 1 >= 5 then 'Vencido' else status end where id = r.id;
    return jsonb_build_object('fail', bad);
  end if;
  if extensions.crypt(p_password, u.wd_pass) = u.wd_pass then raise exception 'La contraseña de acceso debe ser distinta de tu clave de retiro'; end if;
  update public.resets set status = 'Usado' where id = r.id;
  update public.clients set login_pass = extensions.crypt(p_password, extensions.gen_salt('bf')), login_fails = 0, login_lock = null where id = u.id;
  delete from public.client_sessions where client_id = u.id;
  perform public._aud(ph, 'contrasena_restablecida');
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.client_me(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients; t timestamptz := now();
begin
  perform public._accrue();
  u := public._client(p_token, false);
  return jsonb_build_object(
    'user', jsonb_build_object('id', u.id, 'name', u.name, 'phone', u.phone, 'role', 'investor', 'invest', u.invest, 'earned', u.earned, 'ref_code', u.ref_code, 'has_wd_pass', true),
    'settings', public._public_settings(),
    'wallet', public._wallet(u.id),
    'projects', coalesce((select jsonb_agg(to_jsonb(p) - 'last_accrual' order by p.id) from public.projects p where p.status <> 'Borrador'), '[]'),
    'holdings', coalesce((select jsonb_agg(to_jsonb(h) || jsonb_build_object('project', pr.name) order by h.id desc)
                          from public.holdings h join public.projects pr on pr.id = h.project_id where h.client_id = u.id), '[]'),
    'deposits', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'amount', d.amount, 'ref', d.ref, 'status', d.status, 'created_at', d.created_at, 'has_receipt', d.receipt is not null) order by d.id desc)
                          from public.deposits d where d.client_id = u.id), '[]'),
    'withdrawals', coalesce((select jsonb_agg(to_jsonb(w) - 'lots' - 'client_id' - 'handled_by' order by w.id desc) from public.withdrawals w where w.client_id = u.id), '[]'),
    'ledger', coalesce((select jsonb_agg(to_jsonb(l) order by l.id desc) from (select * from public.ledger where client_id = u.id order by id desc limit 100) l), '[]'),
    'updates', coalesce((select jsonb_agg(to_jsonb(x) order by x.id desc) from
                (select up.*, pr.name as project from public.updates up join public.projects pr on pr.id = up.project_id where pr.status <> 'Borrador' order by up.id desc limit 40) x), '[]'),
    'payouts', coalesce((select jsonb_agg(to_jsonb(x) order by x.id desc) from
                (select py.*, pr.name as project from public.payouts py join public.projects pr on pr.id = py.project_id where pr.status <> 'Borrador' order by py.id desc limit 40) x), '[]'),
    'refs', public._valid_refs(u.id),
    'levels', coalesce((select jsonb_agg(to_jsonb(l) order by l.people) from public.levels l), '[]'),
    'invited', coalesce((select jsonb_agg(jsonb_build_object('name', split_part(c.name, ' ', 1), 'created_at', c.created_at,
                  'valid', exists (select 1 from public.holdings h where h.client_id = c.id and h.source in ('compra','reinversion'))) order by c.id desc)
                from public.clients c where c.referred_by = u.id), '[]'),
    'received', coalesce((select jsonb_agg(jsonb_build_object('project_id', x.project_id, 's', x.s)) from
                (select project_id, sum(amount)::bigint s from public.ledger
                 where client_id = u.id and amount > 0 and project_id is not null and type in ('Ganancia diaria','Distribución de resultados','Liquidación de ciclo')
                 group by project_id) x), '[]'),
    'news', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'image', n.image, 'every_login', n.every_login) order by n.id)
                from public.news n where n.active and (n.expires_at is null or n.expires_at > t)
                  and (n.every_login or not exists (select 1 from public.news_seen s where s.client_id = u.id and s.news_id = n.id))), '[]'));
end $$;

create or replace function public.client_news_seen(p_token text, p_id bigint) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token, false);
begin
  insert into public.news_seen(client_id, news_id) select u.id, n.id from public.news n where n.id = p_id on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.client_deposit(p_token text, p_amount numeric, p_ref text, p_receipt text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token); a bigint := public._money(p_amount); rf text := left(upper(trim(coalesce(p_ref, ''))), 40); rc text := public._img(p_receipt); nid bigint;
begin
  if length(rf) < 4 then raise exception 'Referencia inválida'; end if;
  if exists (select 1 from public.deposits where ref = rf) then raise exception 'Esa referencia ya fue registrada'; end if;
  if rc is not null and exists (select 1 from public.deposits where receipt = rc) then raise exception 'Este comprobante ya fue utilizado en otro depósito'; end if;
  insert into public.deposits(client_id, amount, ref, receipt) values (u.id, a, rf, rc) returning id into nid;
  perform public._aud(u.phone, 'deposito_solicitado', jsonb_build_object('amount', a, 'ref', rf));
  return jsonb_build_object('id', nid);
end $$;

create or replace function public.client_attach_receipt(p_token text, p_id bigint, p_receipt text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token); d public.deposits; rc text := public._img(p_receipt);
begin
  if rc is null then raise exception 'Adjunta la imagen del comprobante'; end if;
  select * into d from public.deposits where id = p_id and client_id = u.id and status = 'Pendiente' for update;
  if not found then raise exception 'Depósito no disponible'; end if;
  if exists (select 1 from public.deposits where receipt = rc and id <> d.id) then raise exception 'Este comprobante ya fue utilizado en otro depósito'; end if;
  update public.deposits set receipt = rc where id = d.id;
  perform public._aud(u.phone, 'comprobante_adjuntado', jsonb_build_object('deposit', d.id));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.client_receipt(p_token text, p_id bigint) returns text
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token, false); r text;
begin
  select receipt into r from public.deposits where id = p_id and client_id = u.id;
  return r;
end $$;

create or replace function public.client_buy(p_token text, p_project_id bigint, p_ha numeric, p_source text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token); p public.projects; m int; cost bigint; er boolean := (p_source = 'earnings');
        first_buy boolean; rr public.clients; n int; lv public.levels; tp public.projects;
begin
  select * into p from public.projects where id = p_project_id for update;
  if not found or p.status <> 'Disponible' then raise exception 'Proyecto no disponible'; end if;
  if p_ha is null then raise exception 'Mínimo 0.01 ha'; end if;
  m := round(p_ha * 1000)::int;
  if m < 10 then raise exception 'Mínimo 0.01 ha'; end if;
  if m > p.total - p.sold then raise exception 'Superficie insuficiente'; end if;
  cost := round(p.price::numeric * m / 1000)::bigint;
  if (er and u.earned < cost) or (not er and u.invest < cost) then raise exception 'Saldo insuficiente'; end if;
  first_buy := not exists (select 1 from public.holdings where client_id = u.id and source in ('compra','reinversion'));
  if er then
    perform public._consume(u.id, cost, false);
    update public.clients set earned = earned - cost where id = u.id;
  else
    update public.clients set invest = invest - cost where id = u.id;
  end if;
  perform public._give(u.id, p.id, m, case when er then 'reinversion' else 'compra' end, cost);
  perform public._led(u.id, case when er then 'Reinversión' else 'Compra de participación' end, p.name || ', ' || public._ha_txt(m) || ' ha', -cost, p.id);
  perform public._aud(u.phone, 'compra', jsonb_build_object('project', p.id, 'milli', m, 'cost', cost));
  if first_buy and u.referred_by is not null then
    select * into rr from public.clients where id = u.referred_by for update;
    if found then
      n := public._valid_refs(rr.id);
      select * into lv from public.levels where people <= n order by people desc limit 1;
      if found then
        select * into tp from public.projects where status = 'Disponible' and id <> p.id and total - sold >= lv.first_milli order by id limit 1 for update;
        if found then
          perform public._give(rr.id, tp.id, lv.first_milli, 'incentivo', 0);
          perform public._led(rr.id, 'Incentivo de referido', tp.name || ', ' || public._ha_txt(lv.first_milli) || ' ha (nivel ' || lv.name || ')', 0, tp.id);
          perform public._aud(rr.phone, 'incentivo_referido', jsonb_build_object('project', tp.id, 'level', lv.name));
        end if;
      end if;
    end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.client_withdraw(p_token text, p_amount numeric, p_bank text, p_wd_password text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token); a bigint := public._money(p_amount); bank text := left(trim(coalesce(p_bank, '')), 120);
        w jsonb; fee bigint; used jsonb; due timestamptz;
begin
  if length(bank) < 6 then raise exception 'Indica banco, tipo y número de cuenta'; end if;
  if a < public._set('min_withdraw')::bigint then raise exception 'El monto es menor al mínimo de retiro'; end if;
  if u.wd_lock is not null and u.wd_lock > now() then
    return jsonb_build_object('fail', 'Demasiados intentos con la clave de retiro. Inténtalo de nuevo en ' || greatest(1, ceil(extract(epoch from (u.wd_lock - now())) / 60)::int) || ' minutos.');
  end if;
  if u.wd_pass <> extensions.crypt(coalesce(p_wd_password, ''), u.wd_pass) then
    update public.clients set
           wd_lock = case when wd_fails + 1 >= 5 then now() + interval '30 minutes' else wd_lock end,
           wd_fails = case when wd_fails + 1 >= 5 then 0 else wd_fails + 1 end
     where id = u.id;
    perform public._aud(u.phone, 'retiro_clave_incorrecta');
    return jsonb_build_object('fail', 'Clave de retiro incorrecta');
  end if;
  w := public._wallet(u.id);
  if a > (w->>'withdrawable')::bigint then
    raise exception '%', case when (w->>'locked')::bigint > 0
      then 'Hoy puedes retirar hasta ' || public._q((w->>'withdrawable')::bigint) || '. El resto de tus ganancias (' || public._q((w->>'locked')::bigint) || ') se habilita según el plazo de cada proyecto.'
      else 'Ganancias disponibles insuficientes' end;
  end if;
  fee := public._fee_for(a);
  if fee >= a then raise exception 'El monto es menor o igual a la comisión de retiro'; end if;
  used := public._consume(u.id, a, true);
  update public.clients set earned = earned - a, wd_fails = 0, wd_lock = null where id = u.id;
  due := now() + make_interval(hours => public._set('withdraw_hours')::int);
  insert into public.withdrawals(client_id, amount, fee, lots, bank, due_at) values (u.id, a, fee, used, bank, due);
  perform public._led(u.id, 'Retiro solicitado', case when fee > 0 then bank || ' (comisión ' || public._q(fee) || ')' else bank end, -a);
  perform public._aud(u.phone, 'retiro_solicitado', jsonb_build_object('amount', a, 'fee', fee, 'due', due));
  return jsonb_build_object('ok', true, 'fee', fee, 'net', a - fee);
end $$;

create or replace function public.client_wd_reset_request(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token);
begin
  update public.resets set status = 'Vencido' where status = 'Emitido' and expires_at < now();
  if not exists (select 1 from public.resets where client_id = u.id and kind = 'withdraw' and status in ('Pendiente','Emitido')) then
    insert into public.resets(client_id, kind) values (u.id, 'withdraw');
    perform public._aud(u.phone, 'recuperacion_solicitada', jsonb_build_object('kind', 'withdraw'));
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.client_wd_reset_complete(p_token text, p_code text, p_wd_password text, p_wd_confirm text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token); r public.resets; c text := upper(trim(coalesce(p_code, '')));
begin
  if length(coalesce(p_wd_password, '')) < 6 then raise exception 'La clave de retiro debe tener al menos 6 caracteres'; end if;
  if p_wd_password <> coalesce(p_wd_confirm, '') then raise exception 'Las claves de retiro no coinciden'; end if;
  update public.resets set status = 'Vencido' where status = 'Emitido' and expires_at < now();
  select * into r from public.resets where client_id = u.id and kind = 'withdraw' and status = 'Emitido' order by id desc limit 1 for update;
  if not found then raise exception 'Código inválido o vencido'; end if;
  if r.code_hash <> encode(extensions.digest(c, 'sha256'), 'hex') then
    update public.resets set tries = tries + 1, status = case when tries + 1 >= 5 then 'Vencido' else status end where id = r.id;
    return jsonb_build_object('fail', 'Código inválido o vencido');
  end if;
  if u.login_pass is not null and extensions.crypt(p_wd_password, u.login_pass) = u.login_pass then raise exception 'La clave de retiro debe ser distinta de tu contraseña de acceso'; end if;
  update public.resets set status = 'Usado' where id = r.id;
  update public.clients set wd_pass = extensions.crypt(p_wd_password, extensions.gen_salt('bf')), wd_fails = 0, wd_lock = null where id = u.id;
  perform public._aud(u.phone, 'clave_retiro_restablecida');
  return jsonb_build_object('ok', true);
end $$;

-- --------------------------------------------------------- tareas diarias (juegos)
create or replace function public._tt(p text) returns text language sql immutable as $$
  select case p when 'riego' then 'Regar el cultivo' when 'abono' then 'Abonar las plantas' when 'cosecha' then 'Cosechar los frutos'
    when 'siembra' then 'Sembrar semillas' when 'plagas' then 'Quitar las plagas' when 'canasta' then 'Armar el pedido'
    when 'adivinanza' then 'Adivina el cultivo' when 'ciclo' then 'Sigue el camino de la planta' when 'clima' then 'Decidir según el clima' end
$$;

create or replace function public._nrm(p_type text, p_ans text) returns text language plpgsql immutable as $$
declare a text := upper(trim(coalesce(p_ans, ''))); r text;
begin
  if p_type in ('riego','abono','cosecha','siembra','plagas') then
    select coalesce(string_agg(x::int::text, ',' order by x::int), '') into r from unnest(string_to_array(a, ',')) x where trim(x) <> '';
    return r;
  elsif p_type = 'ciclo' then
    select coalesce(string_agg(x::int::text, ',' order by o), '') into r from unnest(string_to_array(a, ',')) with ordinality t(x, o) where trim(x) <> '';
    return r;
  elsif p_type = 'canasta' then
    select coalesce(string_agg(i || ':' || q, ',' order by i), '') into r from
      (select split_part(x, ':', 1)::int i, split_part(x, ':', 2)::int q from unnest(string_to_array(a, ',')) x where trim(x) <> '') s where q > 0;
    return r;
  end if;
  return regexp_replace(a, '\s+', ' ', 'g');
exception when others then
  return '#invalido';
end $$;

create or replace function public._shuffle(p jsonb) returns jsonb language sql volatile as $$
  select coalesce(jsonb_agg(v order by random()), '[]') from jsonb_array_elements(p) v
$$;

create or replace function public._gen_task(p_type text) returns jsonb language plpgsql volatile set search_path = public, pg_temp as $$
declare n int; cols int; kmin int; kmax int; yl text; yc text; nl text; nc text; sel text; prm text; k int; pick int[]; crop text; cells jsonb;
        its jsonb; want int[]; qs int[]; parts text[]; pairs text[]; i int; q int; ix int; s text; pl text; lst text;
        adiv jsonb := '[
          {"q":"Soy rojo y jugoso, y me usan en salsas y ensaladas. ¿Quién soy?","ok":"Tomate","bad":["Pepino","Elote","Frijol"]},
          {"q":"Soy grande, verde por fuera y rojo y dulce por dentro. ¿Quién soy?","ok":"Sandía","bad":["Tomate","Chile","Pepino"]},
          {"q":"Doy mazorcas con granos amarillos. ¿Quién soy?","ok":"Elote","bad":["Sandía","Chile","Pepino"]},
          {"q":"Soy verde, alargado y muy fresco, y me comen en ensalada. ¿Quién soy?","ok":"Pepino","bad":["Elote","Frijol","Sandía"]},
          {"q":"Algunos me quieren por lo que pico, y hay verdes, rojos y amarillos. ¿Quién soy?","ok":"Chile","bad":["Frijol","Elote","Sandía"]},
          {"q":"Soy una vaina con granitos que se cocinan en olla. ¿Quién soy?","ok":"Frijol","bad":["Tomate","Chile","Pepino"]}]';
        clima jsonb := '[
          {"t":"El cielo está nublado y va a llover pronto.","q":"¿Regamos hoy?","ok":"No, esperamos la lluvia","bad":["Sí, regamos el doble","Sí, regamos igual"]},
          {"t":"Hace mucho calor y el suelo está seco.","q":"¿Cuándo regamos?","ok":"Temprano en la mañana","bad":["Al mediodía, con el sol fuerte","Nunca"]},
          {"t":"Esta noche va a helar.","q":"¿Qué hacemos?","ok":"Cubrir las plantas","bad":["Dejarlas sin cubrir","Regarlas con agua fría"]},
          {"t":"Hay viento fuerte y las plantas altas se inclinan.","q":"¿Qué ayuda más?","ok":"Ponerles estacas","bad":["Cortarlas","Quitarles el agua"]}]';
        ciclos jsonb := '[["Semilla","Brote","Planta","Flor","Fruto"],["Sembrar","Regar","Cuidar","Cosechar","Vender"]]';
        itemsall jsonb := '[["tomate","tomates"],["chile","chiles"],["sandía","sandías"],["pepino","pepinos"],["elote","elotes"],["frijol","frijoles"]]';
        o jsonb; seq jsonb; ids int[];
begin
  if p_type in ('riego','abono','cosecha','siembra','plagas') then
    case p_type
      when 'riego' then n:=9; cols:=3; kmin:=3; kmax:=5; yl:='Seca'; yc:='dry'; nl:='Húmeda'; nc:='ok'; sel:='Regada';
        prm:='Hoy toca regar. Toca cada surco seco para regarlo y luego confirma. Los húmedos no necesitan agua.';
      when 'abono' then n:=9; cols:=3; kmin:=3; kmax:=5; yl:='Débil'; yc:='weak'; nl:='Fuerte'; nc:='ok'; sel:='Abonada';
        prm:='Algunas plantas se ven pálidas y débiles. Toca las débiles para darles su abono y luego confirma.';
      when 'cosecha' then n:=12; cols:=4; kmin:=4; kmax:=6; yl:='Madura'; yc:='ripe'; nl:='Verde'; nc:='green'; sel:='Cosechada';
        crop := (array['tomates','chiles','sandías','pepinos','elotes'])[1 + floor(random() * 5)::int];
        prm:='Es día de cosecha de ' || crop || '. Toca solo los frutos maduros para recogerlos y luego confirma. Deja los verdes para otro día.';
      when 'siembra' then n:=9; cols:=3; kmin:=3; kmax:=5; yl:='Vacío'; yc:='empty'; nl:='Sembrado'; nc:='ok'; sel:='Sembrado';
        prm:='Hay surcos vacíos en el campo. Toca cada surco vacío para sembrar una semilla y luego confirma.';
      else n:=12; cols:=4; kmin:=3; kmax:=5; yl:='Con plaga'; yc:='pest'; nl:='Limpia'; nc:='ok'; sel:='Limpiada';
        prm:='Hay hojas con bichos. Toca las hojas con plaga para limpiarlas y luego confirma.';
    end case;
    k := kmin + floor(random() * (kmax - kmin + 1))::int;
    select array_agg(x.i) into pick from (select g i from generate_series(0, n - 1) g order by random() limit k) x;
    select jsonb_agg(jsonb_build_object('id', g, 'label', case when g = any(pick) then yl else nl end, 'css', case when g = any(pick) then yc else nc end) order by g)
      into cells from generate_series(0, n - 1) g;
    return jsonb_build_object('type', p_type, 'answer', public._nrm(p_type, array_to_string(pick, ',')),
      'payload', jsonb_build_object('kind', 'tap', 'title', public._tt(p_type), 'prompt', prm, 'cells', cells, 'sel', sel, 'cols', cols));
  elsif p_type = 'canasta' then
    select jsonb_agg(x order by rn) into its from
      (select x, row_number() over (order by random()) rn from jsonb_array_elements(itemsall) x) s where rn <= 4;
    want := array(select g from generate_series(0, 3) g order by random() limit 3);
    parts := '{}'; pairs := '{}';
    for i in 1 .. 3 loop
      ix := want[i]; q := 1 + floor(random() * 4)::int;
      parts := parts || (q || ' ' || case when q = 1 then its->ix->>0 else its->ix->>1 end);
      pairs := pairs || (ix || ':' || q);
    end loop;
    lst := parts[1] || ', ' || parts[2] || ' y ' || parts[3];
    select jsonb_agg(jsonb_build_object('id', ordinality - 1, 'label', upper(left(v->>1, 1)) || substr(v->>1, 2)) order by ordinality)
      into cells from jsonb_array_elements(its) with ordinality t(v, ordinality);
    return jsonb_build_object('type', p_type, 'answer', public._nrm('canasta', array_to_string(pairs, ',')),
      'payload', jsonb_build_object('kind', 'basket', 'title', public._tt('canasta'),
        'prompt', 'Un cliente pidió ' || lst || '. Arma su pedido con los botones + y − y luego confirma.', 'items', cells));
  elsif p_type = 'adivinanza' then
    o := adiv -> floor(random() * jsonb_array_length(adiv))::int;
    return jsonb_build_object('type', p_type, 'answer', public._nrm('adivinanza', o->>'ok'),
      'payload', jsonb_build_object('kind', 'choice', 'title', public._tt(p_type), 'prompt', o->>'q',
        'options', public._shuffle(jsonb_build_array(o->>'ok') || (o->'bad'))));
  elsif p_type = 'ciclo' then
    seq := ciclos -> floor(random() * jsonb_array_length(ciclos))::int;
    ids := array(select g from generate_series(0, jsonb_array_length(seq) - 1) g order by random());
    select coalesce(jsonb_agg(jsonb_build_object('id', ids[ordinality::int], 'text', v) order by random()), '[]')
      into cells from jsonb_array_elements_text(seq) with ordinality t(v, ordinality);
    return jsonb_build_object('type', p_type, 'answer', array_to_string(ids, ','),
      'payload', jsonb_build_object('kind', 'order', 'title', public._tt(p_type),
        'prompt', 'Toca los pasos en el orden en que ocurren, del primero al último.', 'items', cells));
  else
    o := clima -> floor(random() * jsonb_array_length(clima))::int;
    return jsonb_build_object('type', 'clima', 'answer', public._nrm('clima', o->>'ok'),
      'payload', jsonb_build_object('kind', 'choice', 'title', public._tt('clima'), 'context', o->>'t', 'prompt', o->>'q',
        'options', public._shuffle(jsonb_build_array(o->>'ok') || (o->'bad'))));
  end if;
end $$;

create or replace function public._claim_all(p_uid bigint) returns bigint language plpgsql set search_path = public, pg_temp as $$
declare t date := public._today(); total bigint := 0; r record; cnt int := 0;
begin
  for r in
    with up as (
      update public.rewards set status = 'Reclamada', claimed_at = now()
      where client_id = p_uid and status = 'Pendiente' and expires_day >= t and day <= t
      returning project_id, amount)
    select project_id, sum(amount)::bigint s, count(*)::int n from up group by project_id
  loop
    total := total + r.s; cnt := cnt + r.n;
    insert into public.earn_lots(client_id, project_id, amount, remaining) values (p_uid, r.project_id, r.s, r.s);
    perform public._led(p_uid, 'Ganancia diaria', (select name from public.projects where id = r.project_id) || ', ' || r.n || case when r.n = 1 then ' día reclamado' else ' días reclamados' end, r.s, r.project_id);
  end loop;
  if total > 0 then
    update public.clients set earned = earned + total where id = p_uid;
    insert into public.task_days(client_id, day, claimed) values (p_uid, t, total)
      on conflict (client_id, day) do update set claimed = public.task_days.claimed + excluded.claimed;
    perform public._aud((select phone from public.clients where id = p_uid), 'recompensa_reclamada', jsonb_build_object('total', total, 'dias', cnt));
  end if;
  return total;
end $$;

create or replace function public.client_tasks_today(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients; t date := public._today(); hm text := public._gt_hm(); st text := public._set('task_start'); en_t text := public._set('task_end');
        is_open boolean; pa bigint; pc int; pe date; v_fails int := 0; v_claimed bigint := 0; ens text[]; nn int; base jsonb; hist jsonb; tasks jsonb; ty text; g jsonb; c bigint;
        total_runs int; done_runs int; maxf constant int := 5;
begin
  perform public._accrue();
  u := public._client(p_token);
  is_open := hm >= st and hm <= en_t;
  select coalesce(sum(amount), 0), count(*), min(expires_day) into pa, pc, pe from public.rewards
    where client_id = u.id and status = 'Pendiente' and expires_day >= t and day <= t;
  select d.fails, d.claimed into v_fails, v_claimed from public.task_days d where d.client_id = u.id and d.day = t;
  v_fails := coalesce(v_fails, 0); v_claimed := coalesce(v_claimed, 0);
  select array_agg(x) into ens from unnest(string_to_array(public._set('tasks_enabled'), ',')) x where public._tt(x) is not null;
  nn := least(public._set('tasks_required')::int, coalesce(array_length(ens, 1), 0));
  select coalesce(jsonb_agg(jsonb_build_object('day', r.day, 'amount', r.amount, 'status', r.status, 'project', p.name) order by r.day desc, r.id desc), '[]') into hist
    from (select * from public.rewards where client_id = u.id order by day desc, id desc limit 30) r join public.projects p on p.id = r.project_id;
  base := jsonb_build_object('window', jsonb_build_object('start', st, 'end', en_t, 'now', hm, 'open', is_open),
    'required', nn, 'valid_days', public._set('reward_valid_days')::int,
    'pending', jsonb_build_object('amount', pa, 'count', pc, 'expires', pe),
    'claimed_today', v_claimed, 'fails', v_fails, 'max_fails', maxf, 'history', hist, 'tasks', '[]'::jsonb);
  select count(*), count(*) filter (where status = 'Completada') into total_runs, done_runs from public.task_runs where client_id = u.id and day = t;
  if total_runs > 0 and total_runs = done_runs then
    if pc > 0 then
      c := public._claim_all(u.id);
      v_claimed := v_claimed + c;
      base := base || jsonb_build_object('pending', jsonb_build_object('amount', 0, 'count', 0, 'expires', null), 'claimed_today', v_claimed);
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'type', type, 'done', true) || payload order by id), '[]') into tasks from public.task_runs where client_id = u.id and day = t;
    return base || jsonb_build_object('status', 'done', 'tasks', tasks);
  end if;
  if pc = 0 then return base || jsonb_build_object('status', 'none'); end if;
  if not is_open then return base || jsonb_build_object('status', 'closed'); end if;
  if v_fails >= maxf then return base || jsonb_build_object('status', 'locked'); end if;
  if total_runs = 0 and nn > 0 then
    for ty in select x from unnest(ens) x order by random() limit nn loop
      g := public._gen_task(ty);
      insert into public.task_runs(client_id, day, type, payload, answer) values (u.id, t, g->>'type', g->'payload', g->>'answer');
    end loop;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'type', type, 'done', status = 'Completada') || payload order by id), '[]') into tasks
    from public.task_runs where client_id = u.id and day = t;
  return base || jsonb_build_object('status', 'open', 'tasks', tasks);
end $$;

create or replace function public.client_task_answer(p_token text, p_id bigint, p_answer text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u public.clients := public._client(p_token); t date := public._today(); r public.task_runs; f int; g jsonb; all_done boolean; claimed bigint := 0; hm text := public._gt_hm();
begin
  select * into r from public.task_runs where id = p_id and client_id = u.id and day = t for update;
  if not found then raise exception 'Tarea no disponible'; end if;
  if not (hm >= public._set('task_start') and hm <= public._set('task_end')) then
    raise exception 'Las tareas solo se pueden realizar de % a % (hora de Guatemala)', public._set('task_start'), public._set('task_end');
  end if;
  if r.status = 'Completada' then raise exception 'Esta tarea ya fue completada'; end if;
  insert into public.task_days(client_id, day) values (u.id, t) on conflict do nothing;
  select fails into f from public.task_days where client_id = u.id and day = t for update;
  if f >= 5 then raise exception 'Alcanzaste el máximo de intentos de hoy. Vuelve mañana.'; end if;
  if public._nrm(r.type, p_answer) <> r.answer then
    update public.task_days set fails = fails + 1 where client_id = u.id and day = t;
    g := public._gen_task(r.type);
    update public.task_runs set payload = g->'payload', answer = g->>'answer', type = g->>'type' where id = r.id;
    perform public._aud(u.phone, 'tarea_incorrecta', jsonb_build_object('tipo', r.type));
    return jsonb_build_object('ok', false, 'error', 'Respuesta incorrecta. Se generó una nueva pregunta.');
  end if;
  update public.task_runs set status = 'Completada' where id = r.id;
  select bool_and(status = 'Completada') into all_done from public.task_runs where client_id = u.id and day = t;
  if all_done then claimed := public._claim_all(u.id); end if;
  perform public._aud(u.phone, 'tarea_completada', jsonb_build_object('tipo', r.type, 'reclamado', claimed));
  return jsonb_build_object('ok', true, 'done', all_done, 'claimed', claimed);
end $$;

-- ===================================================== PERSONAL (admin y ayudantes)
create or replace function public.staff_me() returns jsonb
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff();
begin
  return jsonb_build_object('user', jsonb_build_object('email', s.email, 'name', s.name, 'role', s.role),
                            'settings', public._public_settings());
end $$;

create or replace function public.admin_overview() returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); adm boolean; res jsonb; chain boolean;
begin
  adm := (s.role = 'admin');
  perform public._accrue();
  update public.resets set status = 'Vencido' where status = 'Emitido' and expires_at < now();
  res := jsonb_build_object(
    'users', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'phone', c.phone, 'role', 'investor', 'invest', c.invest, 'earned', c.earned, 'created_at', c.created_at) order by c.id desc) from public.clients c), '[]'),
    'deposits', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'amount', d.amount, 'ref', d.ref, 'status', d.status, 'created_at', d.created_at, 'has_receipt', d.receipt is not null, 'name', c.name, 'phone', c.phone) order by d.id desc)
                          from public.deposits d join public.clients c on c.id = d.client_id), '[]'),
    'withdrawals', coalesce((select jsonb_agg((to_jsonb(w) - 'lots' - 'client_id') || jsonb_build_object('name', c.name, 'phone', c.phone) order by w.id desc)
                          from public.withdrawals w join public.clients c on c.id = w.client_id), '[]'),
    'projects', coalesce((select jsonb_agg(to_jsonb(p) order by p.id) from public.projects p), '[]'),
    'fee_tiers', coalesce((select jsonb_agg(to_jsonb(f) order by f.min_amount) from public.fee_tiers f), '[]'),
    'fees_total', coalesce((select sum(fee) from public.withdrawals where status in ('Pagado','Pendiente')), 0),
    'capital_to_earned', public._set('capital_to_earned') = '1',
    'tasks_cfg', jsonb_build_object('start', public._set('task_start'), 'end', public._set('task_end'), 'required', public._set('tasks_required')::int,
                 'valid_days', public._set('reward_valid_days')::int, 'enabled', to_jsonb(string_to_array(public._set('tasks_enabled'), ','))),
    'reward_stats', coalesce((select jsonb_agg(x order by x.day desc) from (
        select r.day, coalesce(sum(amount) filter (where status = 'Reclamada'), 0) claimed, coalesce(sum(amount) filter (where status = 'Pendiente'), 0) pending,
               coalesce(sum(amount) filter (where status = 'Vencida'), 0) expired
        from public.rewards r group by r.day order by r.day desc limit 14) x), '[]'),
    'news', coalesce((select jsonb_agg((to_jsonb(n) - 'image') || jsonb_build_object('seen', (select count(*) from public.news_seen z where z.news_id = n.id)) order by n.id desc) from public.news n), '[]'),
    'resets', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'status', r.status, 'expires_at', r.expires_at, 'created_at', r.created_at, 'name', c.name, 'phone', c.phone) order by r.id desc)
                        from public.resets r join public.clients c on c.id = r.client_id), '[]'),
    'role', s.role);
  if adm then
    select coalesce(bool_and(ok1 and (first_row or ok2)), true) into chain from (
      select hash = public._audit_digest(prev_hash, ts, actor, action, detail, ip) ok1,
             prev_hash is not distinct from lag(hash) over (order by id) ok2, lag(hash) over (order by id) is null first_row
      from (select * from public.audit order by id desc limit 200) a) z;
    res := res || jsonb_build_object(
      'audit', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'ts', a.ts, 'actor', a.actor, 'action', a.action, 'detail', a.detail, 'ip', a.ip) order by a.id desc)
                         from (select * from public.audit order by id desc limit 200) a), '[]'),
      'chain_ok', chain,
      'invite_code', public._set('invite_code'),
      'staff', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from public.staff x), '[]'));
  else
    res := res || jsonb_build_object('audit', '[]'::jsonb, 'chain_ok', true, 'staff', '[]'::jsonb);
  end if;
  return res;
end $$;

create or replace function public.admin_receipt(p_id bigint) returns text
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); r text;
begin
  select receipt into r from public.deposits where id = p_id;
  return r;
end $$;

create or replace function public.admin_deposit_action(p_id bigint, p_do text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); d public.deposits;
begin
  select * into d from public.deposits where id = p_id for update;
  if not found or d.status <> 'Pendiente' or p_do not in ('approve','reject') then raise exception 'Depósito no disponible'; end if;
  if p_do = 'approve' then
    if d.receipt is null then raise exception 'El depósito no tiene comprobante adjunto'; end if;
    update public.deposits set status = 'Aprobado', reviewed_by = s.email where id = d.id;
    update public.clients set invest = invest + d.amount where id = d.client_id;
    perform public._led(d.client_id, 'Depósito acreditado', d.ref, d.amount);
  else
    update public.deposits set status = 'Rechazado', reviewed_by = s.email where id = d.id;
    perform public._led(d.client_id, 'Depósito rechazado', d.ref, 0);
  end if;
  perform public._aud(s.email, 'deposito_' || p_do, jsonb_build_object('id', d.id, 'amount', d.amount));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_withdrawal_action(p_id bigint, p_do text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); w public.withdrawals;
begin
  select * into w from public.withdrawals where id = p_id for update;
  if not found or w.status <> 'Pendiente' or p_do not in ('pay','reject') then raise exception 'Solicitud no disponible'; end if;
  if p_do = 'pay' then
    if w.due_at > now() then
      raise exception 'Dentro del plazo de retiro. Disponible para pago desde %', to_char(w.due_at at time zone 'America/Guatemala', 'DD/MM/YYYY HH24:MI');
    end if;
    update public.withdrawals set status = 'Pagado', done_at = now(), handled_by = s.email where id = w.id;
    perform public._led(w.client_id, 'Retiro pagado', w.bank, 0);
  else
    update public.withdrawals set status = 'Rechazado', done_at = now(), handled_by = s.email where id = w.id;
    update public.clients set earned = earned + w.amount where id = w.client_id;
    perform public._restore(w.lots);
    perform public._led(w.client_id, 'Retiro rechazado, fondos liberados', w.bank, w.amount);
  end if;
  perform public._aud(s.email, 'retiro_' || p_do, jsonb_build_object('id', w.id, 'amount', w.amount));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_reset_action(p_id bigint, p_do text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); r public.resets; c text;
begin
  update public.resets set status = 'Vencido' where status = 'Emitido' and expires_at < now();
  select * into r from public.resets where id = p_id for update;
  if not found or r.status <> 'Pendiente' or p_do not in ('issue','reject') then raise exception 'Solicitud no disponible'; end if;
  if p_do = 'reject' then
    update public.resets set status = 'Rechazado' where id = r.id;
    perform public._aud(s.email, 'recuperacion_rechazada', jsonb_build_object('id', r.id));
    return jsonb_build_object('ok', true);
  end if;
  c := public._rnd(8, 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789');
  update public.resets set status = 'Emitido', code_hash = encode(extensions.digest(c, 'sha256'), 'hex'), tries = 0, expires_at = now() + interval '24 hours' where id = r.id;
  perform public._aud(s.email, 'recuperacion_emitida', jsonb_build_object('id', r.id, 'kind', r.kind));
  return jsonb_build_object('code', c);
end $$;

create or replace function public.admin_update_post(p_project_id bigint, p_stage text, p_body text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); nid bigint; st text := trim(coalesce(p_stage, '')); bd text := trim(coalesce(p_body, ''));
begin
  if not exists (select 1 from public.projects where id = p_project_id) or length(st) < 3 or length(bd) < 10 then raise exception 'Datos del avance incompletos'; end if;
  insert into public.updates(project_id, stage, body) values (p_project_id, left(st, 80), left(bd, 1500)) returning id into nid;
  perform public._aud(s.email, 'avance_publicado', jsonb_build_object('id', nid, 'project', p_project_id, 'stage', st));
  return jsonb_build_object('id', nid);
end $$;

create or replace function public.admin_news_save(p_kind text, p_title text, p_body text, p_every_login text, p_days numeric) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); nid bigint; ti text := trim(coalesce(p_title, '')); bd text := trim(coalesce(p_body, '')); dy int := round(coalesce(p_days, 0))::int;
begin
  if p_kind not in ('Informativa','Importante','Cosecha','Mantenimiento') or length(ti) < 3 or length(ti) > 120 or length(bd) < 10 or length(bd) > 1500 then raise exception 'Datos de la noticia incompletos'; end if;
  if dy < 0 or dy > 365 then raise exception 'La vigencia debe estar entre 1 y 365 días'; end if;
  insert into public.news(kind, title, body, every_login, expires_at)
  values (p_kind, ti, bd, p_every_login = '1', case when dy > 0 then now() + make_interval(days => dy) end) returning id into nid;
  perform public._aud(s.email, 'noticia_publicada', jsonb_build_object('id', nid, 'kind', p_kind));
  return jsonb_build_object('id', nid);
end $$;

create or replace function public.admin_news_toggle(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); n public.news;
begin
  update public.news set active = not active where id = p_id returning * into n;
  if not found then raise exception 'No encontrada'; end if;
  perform public._aud(s.email, case when n.active then 'noticia_activada' else 'noticia_desactivada' end, jsonb_build_object('id', n.id));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_set_image(p_kind text, p_id bigint, p_url text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._staff(); u text := public._url(p_url); n int;
begin
  if p_kind = 'projects' then
    if s.role <> 'admin' then raise exception 'Solo el administrador puede hacer esto'; end if;
    update public.projects set cover = u where id = p_id;
  elsif p_kind = 'updates' then update public.updates set image = u where id = p_id;
  elsif p_kind = 'news' then update public.news set image = u where id = p_id;
  else raise exception 'No encontrado'; end if;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'No encontrado'; end if;
  perform public._aud(s.email, 'imagen_' || p_kind, jsonb_build_object('id', p_id));
  return jsonb_build_object('ok', true);
end $$;


-- ------------------------------------------------------------- solo administrador
create or replace function public.admin_project_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin();
        v_id bigint := nullif(p->>'id', '')::bigint;
        v_name text := trim(coalesce(p->>'name', ''));
        v_price bigint := public._money((p->>'price')::numeric);
        v_total int := round((p->>'total')::numeric * 1000)::int;
        v_bp int := round(coalesce(nullif(p->>'profit_pct', '')::numeric, 0) * 100)::int;
        v_cd int := round(coalesce(nullif(p->>'cycle_days', '')::numeric, 0))::int;
        v_wd int := round(coalesce(nullif(p->>'withdraw_days', '')::numeric, 0))::int;
        v_rf int := case when p->>'require_full' = '0' then 0 else 1 end;
        v_cs date := case when coalesce(p->>'cycle_start', '') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'cycle_start')::date end;
        v_daily bigint; v_st text; o public.projects; v_reset boolean;
begin
  v_st := case when p->>'status' in ('Borrador','Disponible','En producción') then p->>'status' else 'Borrador' end;
  if length(v_name) < 3 or not (v_total > 0) then raise exception 'Datos del proyecto inválidos'; end if;
  if not (v_bp >= 0 and v_bp <= 100000) then raise exception 'La proyección de ganancia debe estar entre 0 y 1000 %%'; end if;
  if not (v_cd between 0 and 3650) or not (v_wd between 0 and 3650) then raise exception 'Los plazos en días deben estar entre 0 y 3650'; end if;
  v_daily := case when v_bp > 0 and v_cd > 0 then round(v_price::numeric * v_bp / 10000 / v_cd)::bigint else 0 end;
  if v_id is not null then
    select * into o from public.projects where id = v_id for update;
    if not found then raise exception 'Proyecto no encontrado'; end if;
    if o.status = 'Finalizado' then raise exception 'Proyecto liquidado: no se puede editar'; end if;
    if v_total < o.sold then raise exception 'La superficie total no puede ser menor a la vendida'; end if;
    if o.sold > 0 and v_price <> o.price then raise exception 'No se puede cambiar el precio con participaciones vendidas'; end if;
    if v_st = 'Disponible' and o.sold >= v_total then v_st := 'Agotado'; end if;
    v_reset := v_daily <> o.daily_per_ha or v_rf <> o.require_full;
    update public.projects set name = v_name, crop = trim(coalesce(p->>'crop', '')), description = trim(coalesce(p->>'description', '')),
      price = v_price, total = v_total, daily_per_ha = v_daily, require_full = v_rf, profit_pct = v_bp, cycle_days = v_cd, withdraw_days = v_wd,
      status = v_st, last_accrual = case when v_reset then null else last_accrual end, cycle_start = coalesce(v_cs, cycle_start)
    where id = v_id;
  else
    insert into public.projects(name, crop, description, price, total, status, daily_per_ha, require_full, profit_pct, cycle_days, withdraw_days, cycle_start)
    values (v_name, trim(coalesce(p->>'crop', '')), trim(coalesce(p->>'description', '')), v_price, v_total, v_st, v_daily, v_rf, v_bp, v_cd, v_wd, v_cs)
    returning id into v_id;
  end if;
  update public.projects set cycle_start = public._today() where id = v_id and status = 'En producción' and cycle_start is null;
  perform public._mark_complete(v_id);
  perform public._aud(s.email, case when p->>'id' is not null and p->>'id' <> '' then 'proyecto_editado' else 'proyecto_creado' end,
    jsonb_build_object('id', v_id, 'name', v_name, 'price', v_price, 'total', v_total, 'profit_pct', v_bp, 'cycle_days', v_cd, 'withdraw_days', v_wd));
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.admin_payout(p_id bigint, p_kind text, p_per_ha numeric, p_note text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin(); p public.projects;
        v_kind text := case when p_kind = 'liquidacion' then 'liquidacion' else 'distribucion' end;
        v_per bigint; v_note text := left(trim(coalesce(p_note, '')), 1000);
        v_total bigint := 0; v_cap bigint := 0; v_holders int := 0; c2e boolean := public._set('capital_to_earned') = '1'; r record;
begin
  if p_per_ha is null or p_per_ha < 0 then raise exception 'Valor por hectárea inválido'; end if;
  v_per := round(p_per_ha * 100)::bigint;
  if length(v_note) < 10 then raise exception 'Documenta el resultado de la cosecha (mínimo 10 caracteres)'; end if;
  select * into p from public.projects where id = p_id for update;
  if not found or p.status = 'Borrador' then raise exception 'Proyecto no disponible'; end if;
  if p.status = 'Finalizado' then raise exception 'El ciclo ya fue liquidado'; end if;
  if v_kind = 'distribucion' and p.require_full = 1 and p.sold < p.total then
    raise exception 'Las ganancias inician cuando se complete el total de hectáreas del proyecto. Faltan % ha', public._ha_txt(p.total - p.sold);
  end if;
  for r in
    select client_id, sum(milli)::int m, sum(cap)::bigint cap, sum(v - cap)::bigint gain
    from (select a.client_id, a.milli, a.v, case when v_kind = 'liquidacion' then least(a.v, a.cost) else 0 end cap
          from (select h.client_id, h.milli, h.cost, floor(h.milli * v_per / 1000.0)::bigint v from public.holdings h where h.project_id = p.id) a) b
    group by client_id order by client_id
  loop
    v_holders := v_holders + 1;
    if r.gain > 0 then
      perform public._credit(r.client_id, p.id, r.gain);
      perform public._led(r.client_id, case when v_kind = 'liquidacion' then 'Liquidación de ciclo' else 'Distribución de resultados' end, p.name || ', ' || public._ha_txt(r.m) || ' ha', r.gain, p.id);
      v_total := v_total + r.gain;
    end if;
    if r.cap > 0 then
      if c2e then perform public._credit(r.client_id, p.id, r.cap);
      else update public.clients set invest = invest + r.cap where id = r.client_id; end if;
      perform public._led(r.client_id, 'Capital devuelto', p.name || ', ' || case when c2e then 'a ganancias disponibles' else 'a tu saldo de inversión' end, r.cap, p.id);
      v_cap := v_cap + r.cap;
    end if;
  end loop;
  insert into public.payouts(project_id, kind, per_ha, note) values (p.id, v_kind, v_per, v_note);
  if v_kind = 'liquidacion' then update public.projects set status = 'Finalizado' where id = p.id; end if;
  perform public._aud(s.email, 'payout_' || v_kind, jsonb_build_object('project', p.id, 'per_ha', v_per, 'total', v_total, 'capital', v_cap));
  return jsonb_build_object('total', v_total, 'capital', v_cap, 'holders', v_holders);
end $$;

create or replace function public.admin_settings(p_withdraw_hours numeric, p_min_withdraw numeric, p_capital_to_earned text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin(); h int := round(coalesce(p_withdraw_hours, -1))::int; m bigint := public._money(p_min_withdraw);
begin
  if not (h >= 0 and h <= 720) then raise exception 'El plazo debe estar entre 0 y 720 horas'; end if;
  update public.settings set value = h::text where key = 'withdraw_hours';
  update public.settings set value = m::text where key = 'min_withdraw';
  update public.settings set value = case when p_capital_to_earned = '1' then '1' else '0' end where key = 'capital_to_earned';
  perform public._aud(s.email, 'ajustes_actualizados', jsonb_build_object('withdraw_hours', h, 'min_withdraw', m));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_fee_tier_save(p_min numeric, p_pct numeric, p_fixed numeric) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin(); mn bigint := round(coalesce(p_min, -1) * 100); pc int := round(coalesce(p_pct, 0) * 100)::int; fx bigint := round(coalesce(p_fixed, 0) * 100);
begin
  if mn < 0 or mn > 10000000000 then raise exception 'El monto desde el que aplica es inválido'; end if;
  if not (pc >= 0 and pc <= 5000) then raise exception 'El porcentaje debe estar entre 0 y 50'; end if;
  if not (fx >= 0 and fx <= 100000000) then raise exception 'La comisión fija es inválida'; end if;
  insert into public.fee_tiers(min_amount, pct, fixed) values (mn, pc, fx)
    on conflict (min_amount) do update set pct = excluded.pct, fixed = excluded.fixed;
  perform public._aud(s.email, 'comision_tramo_guardado', jsonb_build_object('desde', mn, 'pct', pc, 'fija', fx));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_fee_tier_delete(p_id bigint) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin();
begin
  delete from public.fee_tiers where id = p_id;
  if not found then raise exception 'Tramo no encontrado'; end if;
  perform public._aud(s.email, 'comision_tramo_eliminado', jsonb_build_object('id', p_id));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_new_invite_code() returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin();
begin
  update public.settings set value = public._rnd(8, 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789') where key = 'invite_code';
  perform public._aud(s.email, 'codigo_invitacion_renovado');
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_tasks_config(p_start text, p_end text, p_required numeric, p_valid_days numeric, p_enabled text[]) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin(); n int := round(coalesce(p_required, 0))::int; vd int := round(coalesce(p_valid_days, 0))::int; en text[];
begin
  if p_start !~ '^([01]\d|2[0-3]):[0-5]\d$' or p_end !~ '^([01]\d|2[0-3]):[0-5]\d$' or p_start >= p_end then
    raise exception 'El horario no es válido: la hora de inicio debe ser menor a la de cierre'; end if;
  if not (n between 1 and 5) then raise exception 'Las tareas por día deben estar entre 1 y 5'; end if;
  if not (vd between 1 and 30) then raise exception 'La vigencia debe estar entre 1 y 30 días'; end if;
  select array_agg(x) into en from unnest(coalesce(p_enabled, '{}')) x where public._tt(x) is not null;
  if en is null then raise exception 'Activa al menos un tipo de tarea'; end if;
  update public.settings set value = p_start where key = 'task_start';
  update public.settings set value = p_end where key = 'task_end';
  update public.settings set value = n::text where key = 'tasks_required';
  update public.settings set value = vd::text where key = 'reward_valid_days';
  update public.settings set value = array_to_string(en, ',') where key = 'tasks_enabled';
  perform public._aud(s.email, 'tareas_configuradas', jsonb_build_object('inicio', p_start, 'fin', p_end, 'tareas', n, 'vigencia', vd));
  return jsonb_build_object('ok', true);
end $$;

-- ------------------------------------------------------------ gestión de ayudantes
create or replace function public.admin_staff_add(p_email text, p_name text, p_role text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin(); em text := lower(trim(coalesce(p_email, '')));
begin
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Correo inválido'; end if;
  if p_role not in ('admin','helper') then raise exception 'Rol inválido'; end if;
  insert into public.staff(email, name, role, active) values (em, left(trim(coalesce(p_name, '')), 80), p_role, true)
    on conflict (email) do update set name = excluded.name, role = excluded.role, active = true;
  perform public._aud(s.email, 'personal_agregado', jsonb_build_object('email', em, 'role', p_role));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.admin_staff_set(p_email text, p_role text, p_active boolean) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare s public.staff := public._admin(); em text := lower(trim(coalesce(p_email, '')));
begin
  if p_role not in ('admin','helper') then raise exception 'Rol inválido'; end if;
  update public.staff set role = p_role, active = coalesce(p_active, true) where email = em;
  if not found then raise exception 'Usuario no encontrado'; end if;
  if not exists (select 1 from public.staff where role = 'admin' and active) then
    raise exception 'Debe quedar al menos un administrador activo';
  end if;
  perform public._aud(s.email, 'personal_modificado', jsonb_build_object('email', em, 'role', p_role, 'active', p_active));
  return jsonb_build_object('ok', true);
end $$;

-- ------------------------------------------------------ permisos y almacenamiento
create or replace function public.is_staff() returns boolean
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
begin
  perform public._staff();
  return true;
exception when others then
  return false;
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    if f.proname like 'client\_%' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    elsif f.proname like 'admin\_%' or f.proname in ('staff_me', 'is_staff') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;
grant usage on schema public to anon, authenticated;

-- Imágenes públicas (portadas, avances, noticias): solo el personal puede subir
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public) values ('media', 'media', true) on conflict (id) do nothing;
    execute 'drop policy if exists media_staff_insert on storage.objects';
    execute 'drop policy if exists media_staff_update on storage.objects';
    execute 'drop policy if exists media_staff_delete on storage.objects';
    execute $p$create policy media_staff_insert on storage.objects for insert to authenticated with check (bucket_id = 'media' and public.is_staff())$p$;
    execute $p$create policy media_staff_update on storage.objects for update to authenticated using (bucket_id = 'media' and public.is_staff())$p$;
    execute $p$create policy media_staff_delete on storage.objects for delete to authenticated using (bucket_id = 'media' and public.is_staff())$p$;
  end if;
end $$;
