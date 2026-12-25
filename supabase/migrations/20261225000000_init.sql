-- Homestretch. The rules a shop would lose money over live here, not in the app:
--   1. An order is "delivered" only with its photo      orders.proof_of -> proofs
--   2. An order is in one van only                      stops, primary key (order_id)
--   3. Its cash is counted once                         takings, primary key (order_id)
--   4. The same act, sent twice, happens once           acts, primary key (id)
-- No table can be read or written from outside. Every way in is a function below,
-- and each one checks who is asking.

create schema if not exists private;
revoke all on schema private from public;

create type public.order_state as enum ('shelf', 'loaded', 'delivered', 'cancelled');
create type public.person_role as enum ('owner', 'driver');

create table public.shops (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  feed uuid not null default gen_random_uuid(),
  next_number integer not null default 1,
  first_code bytea not null unique, -- only its SHA-256 is kept, like every code
  code_kept boolean not null default false, -- the owner says the first code is on paper
  owner_code bytea unique, -- for the shop's other phones, once somebody asked for it
  opened_at timestamptz not null default now()
);

create table public.people (
  id uuid primary key default gen_random_uuid(),
  -- Clearing out old sign-ins must not take a round or a proof with it. The driver gets a new phone then.
  user_id uuid references auth.users (id) on delete set null,
  shop_id uuid not null references public.shops (id) on delete cascade,
  role public.person_role not null,
  name text not null check (char_length(btrim(name)) between 1 and 60),
  first boolean not null default false, -- the phone that opened the shop
  seen_at timestamptz not null default now(), -- an owner's phone: when it last looked, to the hour
  left_at timestamptz
);
create unique index one_place_per_person on public.people (user_id) where left_at is null;
create unique index one_driver_per_name on public.people (shop_id, lower(name)) where role = 'driver' and left_at is null;
create index people_of_shop on public.people (shop_id);

create table public.invites (
  code bytea primary key, -- only its SHA-256 is kept
  shop_id uuid not null references public.shops (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 60),
  person_id uuid references public.people (id) on delete cascade, -- a new phone for a driver who is already here
  expires_at timestamptz not null default now() + interval '2 days',
  used_at timestamptz
);
create index invites_of_shop on public.invites (shop_id);

create table public.wrong_codes (
  user_id uuid not null references auth.users (id) on delete cascade,
  at timestamptz not null default now()
);
create index wrong_codes_lately on public.wrong_codes (user_id, at);

create table public.orders (
  id uuid primary key,
  shop_id uuid not null references public.shops (id) on delete cascade,
  number integer not null,
  customer text not null check (char_length(btrim(customer)) between 1 and 60),
  street text not null check (char_length(btrim(street)) between 1 and 60),
  note text not null default '' check (char_length(note) <= 140),
  items text not null check (char_length(btrim(items)) between 1 and 200),
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  cash_cents integer not null default 0 check (cash_cents between 0 and 500000),
  state public.order_state not null default 'shelf',
  token text not null unique default replace(gen_random_uuid()::text, '-', ''),
  returned text, -- why it came back last time
  added_at timestamptz not null default now(),
  done_at timestamptz,
  -- Filled only when delivered, and then it must point at a proof (key below).
  proof_of uuid generated always as (case when state = 'delivered' then id end) stored,
  unique (shop_id, number),
  check ((state in ('delivered', 'cancelled')) = (done_at is not null))
);
create index orders_of_shop on public.orders (shop_id, state);
create index orders_lately on public.orders (shop_id, added_at);
create index orders_long_done on public.orders (done_at);

create table public.rounds (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops (id) on delete cascade,
  driver_id uuid not null references public.people (id) on delete cascade,
  opened_at timestamptz not null default now(),
  set_off_at timestamptz,
  finished_at timestamptz
);
create unique index one_open_round_per_driver on public.rounds (driver_id) where finished_at is null;
create index rounds_of_shop on public.rounds (shop_id, finished_at);

create table public.stops (
  order_id uuid primary key references public.orders (id) on delete cascade,
  round_id uuid not null references public.rounds (id) on delete cascade,
  position integer not null check (position between 1 and 1000),
  unique (round_id, position) deferrable initially deferred
);

create table public.proofs (
  order_id uuid primary key references public.orders (id) on delete cascade,
  driver_id uuid not null references public.people (id),
  photo bytea not null check (
    octet_length(photo) between 1024 and 307200
    and substring(photo from 1 for 3) = '\xffd8ff'::bytea
    and substring(photo from octet_length(photo) - 1 for 2) = '\xffd9'::bytea
  ),
  sha256 text generated always as (encode(sha256(photo), 'hex')) stored,
  taken_at timestamptz not null,
  got_at timestamptz not null default now(),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  away_m integer,
  check ((lat is null) = (lng is null))
);

-- Rule 1. No state of the code can get round a key.
alter table public.orders add constraint delivered_needs_a_photo
  foreign key (proof_of) references public.proofs (order_id);
create index orders_of_proof on public.orders (proof_of); -- or deleting a proof reads every order

create table public.takings (
  order_id uuid primary key references public.orders (id) on delete cascade,
  round_id uuid not null references public.rounds (id) on delete cascade,
  cents integer not null check (cents > 0)
);
create index takings_of_round on public.takings (round_id);

create table public.returns (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.orders (id) on delete cascade,
  round_id uuid not null references public.rounds (id) on delete cascade,
  reason text not null check (reason in ('nobody', 'refused', 'address', 'damaged')),
  at timestamptz not null default now()
);
create index returns_of_round on public.returns (round_id);
create index returns_of_order on public.returns (order_id);

-- Where the van is now. Where it was before is nobody's business.
create table public.vans (
  round_id uuid primary key references public.rounds (id) on delete cascade,
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  at timestamptz not null
);

create table public.acts (
  id uuid primary key,
  person_id uuid not null references public.people (id) on delete cascade,
  kind text not null,
  about uuid, -- the order, round or driver it was about
  at timestamptz not null default now()
);
create index acts_of_person on public.acts (person_id);

do $$
declare t text;
begin
  foreach t in array array['shops','people','invites','wrong_codes','orders','rounds','stops','proofs','takings','returns','vans','acts'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ------------------------------------------------------------------ helpers

create function private.me() returns public.people
language sql stable security definer set search_path = '' as $$
  select p from public.people p where p.user_id = (select auth.uid()) and p.left_at is null
$$;

create function private.metres(a_lat float8, a_lng float8, b_lat float8, b_lng float8) returns integer
language sql immutable set search_path = '' as $$
  select least(2000000000, sqrt(
    power((a_lat - b_lat) * 111195, 2)
    + power((a_lng - b_lng) * 111195 * cos(radians((a_lat + b_lat) / 2)), 2)))::integer
$$;

-- Without the empty space around it, of every kind there is. btrim knows only one.
create function private.clean(words text) returns text
language sql immutable set search_path = '' as $$
  select regexp_replace(coalesce(words, ''),
    '^[\s\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+|[\s\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]+$', '', 'g')
$$;

-- A code people can read out loud: no 0, O, 1, I or L.
create function private.new_code(letters integer) returns text
language plpgsql volatile set search_path = '' as $$
declare
  abc constant text := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  raw bytea := ''; out text := ''; n integer; i integer := 0;
begin
  while char_length(out) < letters loop
    if i >= octet_length(raw) then
      raw := decode(replace(gen_random_uuid()::text, '-', ''), 'hex'); i := 0;
    end if;
    n := get_byte(raw, i);
    -- Bytes 6 and 8 of a random uuid are partly fixed. 248 is 8 * 31: no letter comes more often.
    if i not in (6, 8) and n < 248 then out := out || substr(abc, n % 31 + 1, 1); end if;
    i := i + 1;
  end loop;
  return out;
end $$;

create function private.hash(code text) returns bytea
language sql immutable set search_path = '' as $$
  select sha256(convert_to(regexp_replace(upper(coalesce(code, '')), '[^A-Z0-9]', '', 'g'), 'UTF8'))
$$;

-- Says only "something changed". Whoever hears it asks again, with their own rights.
create function private.nudge(topic text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform realtime.send('{}'::jsonb, 'changed', topic, false);
end $$;

create function private.nudge_shop(shop uuid) returns void
language sql security definer set search_path = '' as $$
  select private.nudge('shop:' || s.feed) from public.shops s where s.id = shop
$$;

-- Whoever knew the old topic hears this once, asks again, and is told the new one, or nothing.
create function private.new_feed(shop uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.nudge_shop(shop);
  update public.shops set feed = gen_random_uuid() where id = shop;
end $$;

create function private.nudge_order(o uuid) returns void
language sql security definer set search_path = '' as $$
  select private.nudge('order:' || encode(sha256(convert_to(x.token, 'UTF8')), 'hex')) from public.orders x where x.id = o
$$;

create function private.nudge_round(r uuid) returns void
language sql security definer set search_path = '' as $$
  select private.nudge_order(o.id) from public.stops s join public.orders o on o.id = s.order_id
  where s.round_id = r and o.state = 'loaded'
$$;

create function private.finish_if_empty(r uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.stops s join public.orders o on o.id = s.order_id
                 where s.round_id = r and o.state = 'loaded') then
    update public.rounds set finished_at = now() where id = r and set_off_at is not null;
    delete from public.vans where round_id = r;
    delete from public.rounds where id = r and set_off_at is null;
  end if;
end $$;

-- Names, doors and photos are not kept for ever: 90 days after an order is done it
-- is gone, whichever shop it was of. Run when any shop looks, at most once an hour each.
create function private.forget_old() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.orders o where o.id in (
    select x.id from public.orders x where x.done_at < now() - interval '90 days'
    order by x.done_at limit 500 for update skip locked);
  delete from public.rounds r where r.finished_at < now() - interval '90 days'
    and not exists (select 1 from public.stops s where s.round_id = r.id);
end $$;

-- ------------------------------------------------------------------- opening

-- The phone that asks is the shop's first one. Its code is the shop's first
-- code: shown until the owner has written it down, never again, and stronger than
-- every later one. Asked again before that, it is the answer that got lost.
create function public.open_shop(shop_name text, owner_name text, at_lat float8, at_lng float8) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare who uuid := (select auth.uid()); me public.people := private.me(); code text := private.new_code(20); shop uuid;
begin
  if who is null then return '{"no":"not_allowed"}'; end if;
  if char_length(private.clean(shop_name)) not between 1 and 60
    or char_length(private.clean(owner_name)) not between 1 and 60
    or at_lat is null or at_lng is null or at_lat not between -90 and 90 or at_lng not between -180 and 180 then
    return '{"no":"bad_input"}';
  end if;
  if me.id is not null then
    perform 1 from public.shops s where s.id = me.shop_id for no key update;
    me := private.me(); -- another phone may have put this one out while it waited
    update public.shops s set first_code = private.hash(code), name = private.clean(shop_name), lat = at_lat, lng = at_lng
      where s.id = me.shop_id and me.first and not s.code_kept;
    if not found then return '{"no":"already_in"}'; end if;
    return jsonb_build_object('ok', true, 'code', code);
  end if;
  insert into public.shops (name, lat, lng, first_code)
    values (private.clean(shop_name), at_lat, at_lng, private.hash(code)) returning id into shop;
  insert into public.people (user_id, shop_id, role, name, first)
    values (who, shop, 'owner', private.clean(owner_name), true);
  return jsonb_build_object('ok', true, 'code', code);
exception when unique_violation then
  return '{"no":"already_in"}';
end $$;

-- The first code again, as a new one. Or, with [paper], what the owner has written
-- down: if that is the right one, it is not shown any more.
create function public.first_code(paper text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.people := private.me(); code text := private.new_code(20);
begin
  perform 1 from public.shops s where s.id = me.shop_id for no key update;
  me := private.me(); -- another phone may have put this one out while it waited
  if not exists (select 1 from public.shops s where s.id = me.shop_id and me.first
      and (not s.code_kept or s.first_code = private.hash(paper))) then
    return '{"no":"not_allowed"}';
  end if;
  if paper is null then
    update public.shops s set first_code = private.hash(code) where s.id = me.shop_id;
    return jsonb_build_object('ok', true, 'code', code);
  end if;
  update public.shops s set code_kept = true where s.id = me.shop_id and s.first_code = private.hash(paper);
  if not found then return '{"no":"bad_code"}'; end if;
  return '{"ok":true}';
end $$;

-- With [driver], the code gives a driver who is already here a new phone: their
-- round goes on there, and the old phone is out.
create function public.invite_driver(driver_name text, driver uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.people := private.me(); code text := private.new_code(10); called text := private.clean(driver_name);
begin
  perform 1 from public.shops s where s.id = me.shop_id for no key update;
  me := private.me(); -- another phone may have put this one out while it waited
  if me.id is null or me.role <> 'owner' then return '{"no":"not_allowed"}'; end if;
  if driver is not null then
    select p.name into called from public.people p
      where p.id = driver and p.shop_id = me.shop_id and p.role = 'driver' and p.left_at is null;
    if called is null then return '{"no":"not_found"}'; end if;
  end if;
  if char_length(called) not between 1 and 60 then return '{"no":"bad_input"}'; end if;
  -- Or a driver with a new phone would become somebody else, without their round.
  if driver is null and exists (select 1 from public.people p
    where p.shop_id = me.shop_id and p.role = 'driver' and p.left_at is null and lower(p.name) = lower(called)) then
    return '{"no":"name_taken"}';
  end if;
  -- A second code for the same person takes the place of the first.
  delete from public.invites i where i.shop_id = me.shop_id and (i.expires_at < now()
    or (i.used_at is null and lower(i.name) = lower(called) and i.person_id is not distinct from driver));
  if (select count(*) from public.invites where shop_id = me.shop_id and used_at is null) >= 20 then
    return '{"no":"too_many"}';
  end if;
  insert into public.invites (code, shop_id, name, person_id) values (private.hash(code), me.shop_id, called, driver);
  return jsonb_build_object('ok', true, 'code', code);
end $$;

-- [p] becomes the only owner phone of the shop. Every other one is out, codes
-- that nobody used are gone, and [code] is the one that opens the shop from now on.
create function private.only_owner(p uuid, shop uuid, code bytea) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.invites i where i.shop_id = shop and i.used_at is null;
  update public.people set left_at = now() where shop_id = shop and role = 'owner' and id <> p and left_at is null;
  if found then perform private.new_feed(shop); end if;
  update public.people set first = (id = p) where shop_id = shop and role = 'owner';
  update public.shops set owner_code = code where id = shop;
end $$;

-- A driver's code works once. The shop's own long code opens the shop on another
-- phone. The shop's first code also puts every other owner phone out: it is for
-- the day the first phone is stolen.
create function public.use_code(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  who uuid := (select auth.uid()); h bytea := private.hash(use_code.code);
  shop uuid; is_first boolean; invite public.invites; me public.people; busy boolean;
begin
  if who is null then return '{"no":"not_allowed"}'; end if;
  -- One at a time for each person, or many tries at once would all count as the first.
  perform pg_advisory_xact_lock(hashtextextended(who::text, 7));
  -- The shop before its people and its codes, here and everywhere: whoever comes
  -- second waits, and then looks again.
  select coalesce((select i.shop_id from public.invites i where i.code = h),
                  (select s.id from public.shops s where h in (s.owner_code, s.first_code))) into shop;
  perform 1 from public.shops s where s.id = shop for no key update;
  me := private.me();
  delete from public.wrong_codes w where w.user_id = who and w.at < now() - interval '1 hour';
  if (select count(*) from public.wrong_codes w where w.user_id = who) >= 10 then
    return '{"no":"wait"}';
  end if;
  if me.id is not null then
    perform 1 from public.people p where p.id = me.id for no key update; -- its own acts may be on their way
    busy := exists (select 1 from public.rounds r where r.driver_id = me.id and r.finished_at is null);
  end if;

  select s.first_code = h into is_first from public.shops s where s.id = shop and h in (s.owner_code, s.first_code);
  if is_first and not coalesce(busy, false) and (me.id is null or me.shop_id = shop) then
    if me.role is distinct from 'owner' then
      update public.people set left_at = now() where id = me.id;
      insert into public.people (user_id, shop_id, role, name) values (who, shop, 'owner', 'Shop') returning * into me;
    end if;
    perform private.only_owner(me.id, shop, null);
    return '{"ok":true,"role":"owner","alone":true}';
  end if;

  select * into invite from public.invites i where i.code = h and i.used_at is null and i.expires_at > now();
  -- A phone that drives already can still become the new phone of another driver,
  -- if the wrong code was used on it first, and has no round.
  if me.id is not null and (me.role = 'owner' or busy or invite.person_id is null
      or invite.person_id = me.id or invite.shop_id <> me.shop_id) then
    insert into public.wrong_codes (user_id) values (who);
    -- An owner who mistypes the first code must not think that it worked.
    if me.role = 'owner' and (is_first is null or me.shop_id <> shop) then return '{"no":"bad_code"}'; end if;
    return '{"no":"already_in"}';
  end if;
  if invite.code is not null then
    update public.invites i set used_at = now() where i.code = h;
    update public.people set left_at = now() where id = me.id;
    if invite.person_id is not null then
      update public.people p set user_id = who where p.id = invite.person_id and p.left_at is null;
      if not found then return '{"no":"bad_code"}'; end if;
      perform private.new_feed(shop);
    else
      insert into public.people (user_id, shop_id, role, name) values (who, shop, 'driver', invite.name);
      perform private.nudge_shop(shop);
    end if;
    return '{"ok":true,"role":"driver"}';
  end if;
  if is_first is not null then
    insert into public.people (user_id, shop_id, role, name) values (who, shop, 'owner', 'Shop');
    return '{"ok":true,"role":"owner"}';
  end if;
  insert into public.wrong_codes (user_id) values (who);
  return '{"no":"bad_code"}';
end $$;

-- A new long code for another phone of the shop. Only the first phone can make
-- one, or whoever holds a seen code could put the owner out. If the first phone
-- is lost and so is the first code, another phone takes its place once it has
-- not looked for seven days.
create function public.new_owner_code() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.people := private.me(); code text := private.new_code(20);
begin
  perform 1 from public.shops s where s.id = me.shop_id for no key update;
  me := private.me(); -- another phone may have put this one out while it waited
  if me.id is null or me.role <> 'owner' then return '{"no":"not_allowed"}'; end if;
  if not me.first and exists (select 1 from public.people p where p.shop_id = me.shop_id and p.first
    and p.left_at is null and p.seen_at > now() - interval '7 days') then
    return '{"no":"not_first"}';
  end if;
  perform private.only_owner(me.id, me.shop_id, private.hash(code));
  return jsonb_build_object('ok', true, 'code', code);
end $$;

-- --------------------------------------------------------------------- acts
-- Each returns null for yes, or the name of the refusal. lib/domain/ledger.dart
-- gives the same answers, and one list of cases runs against both.

create function private.add_order(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if me.role <> 'owner' then return 'not_allowed'; end if;
  if exists (select 1 from public.orders where id = (b ->> 'order')::uuid) then return 'bad_input'; end if;
  perform 1 from public.shops s where s.id = me.shop_id for no key update; -- or many at once would all count as the last
  if (select count(*) from public.orders o where o.shop_id = me.shop_id and o.state in ('shelf', 'loaded')) >= 500
    or (select count(*) from public.orders o where o.shop_id = me.shop_id and o.added_at > now() - interval '1 day') >= 300 then
    return 'too_many';
  end if;
  update public.shops set next_number = next_number + 1 where id = me.shop_id returning next_number - 1 into n;
  insert into public.orders (id, shop_id, number, customer, street, note, items, lat, lng, cash_cents)
    values ((b ->> 'order')::uuid, me.shop_id, n, private.clean(b ->> 'customer'), private.clean(b ->> 'street'),
            private.clean(b ->> 'note'), private.clean(b ->> 'items'), (b ->> 'lat')::float8, (b ->> 'lng')::float8,
            (b ->> 'cash')::integer);
  return null;
end $$;

-- A time by the phone's clock. The phone says what its clock showed when it sent the
-- act, so a clock that is wrong is put right. Two minutes are the slowness of a signal.
create function private.phone_time(b jsonb, what text) returns timestamptz
language sql stable set search_path = '' as $$
  select (b ->> what)::timestamptz + case
    when abs(extract(epoch from now() - (b ->> 'sent')::timestamptz)) > 120 then now() - (b ->> 'sent')::timestamptz
    else interval '0' end
$$;

-- The order of the shop, locked. Every act takes the order first and the round second.
create function private.lock_order(me public.people, b jsonb) returns public.orders
language sql security definer set search_path = '' as $$
  select o from public.orders o where o.id = (b ->> 'order')::uuid and o.shop_id = me.shop_id for update
$$;

create function private.cancel_order(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare o public.orders;
begin
  if me.role <> 'owner' then return 'not_allowed'; end if;
  o := private.lock_order(me, b);
  if o.id is null then return 'not_found'; end if;
  if o.state in ('delivered', 'cancelled') then return 'already_done'; end if;
  if o.state = 'loaded' then return 'already_out'; end if;
  update public.orders set state = 'cancelled', done_at = now() where id = o.id;
  perform private.nudge_order(o.id);
  return null;
end $$;

create function private.hand_out(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare o public.orders; d public.people; r public.rounds; n integer;
begin
  if me.role <> 'owner' then return 'not_allowed'; end if;
  o := private.lock_order(me, b);
  -- Also keeps two first orders for one driver from opening two rounds.
  select * into d from public.people p
    where p.id = (b ->> 'driver')::uuid and p.shop_id = me.shop_id and p.role = 'driver' and p.left_at is null for update;
  if o.id is null or d.id is null then return 'not_found'; end if;
  if o.state in ('delivered', 'cancelled') then return 'already_done'; end if;
  if o.state = 'loaded' then return 'already_out'; end if;
  select * into r from public.rounds x where x.driver_id = d.id and x.finished_at is null for update;
  if r.set_off_at is not null then return 'driver_left'; end if;
  if r.id is null then
    insert into public.rounds (shop_id, driver_id) values (me.shop_id, d.id) returning * into r;
  end if;
  select count(*) into n from public.stops s where s.round_id = r.id;
  if n >= 40 then return 'van_full'; end if;
  insert into public.stops (order_id, round_id, position)
    values (o.id, r.id, 1 + coalesce((select max(s.position) from public.stops s where s.round_id = r.id), 0));
  update public.orders set state = 'loaded' where id = o.id;
  perform private.nudge_order(o.id);
  return null;
end $$;

create function private.take_back(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare o public.orders; r public.rounds;
begin
  if me.role <> 'owner' then return 'not_allowed'; end if;
  o := private.lock_order(me, b);
  if o.id is null then return 'not_found'; end if;
  if o.state in ('delivered', 'cancelled') then return 'already_done'; end if;
  if o.state = 'shelf' then return 'not_out'; end if;
  select x.* into r from public.rounds x join public.stops s on s.round_id = x.id where s.order_id = o.id for update of x;
  if r.set_off_at is not null then return 'driver_left'; end if;
  delete from public.stops where order_id = o.id;
  update public.orders set state = 'shelf' where id = o.id;
  perform private.finish_if_empty(r.id);
  perform private.nudge_order(o.id);
  return null;
end $$;

create function private.arrange(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare r public.rounds; wanted uuid[];
begin
  if me.role <> 'owner' then return 'not_allowed'; end if;
  select * into r from public.rounds x
    where x.id = (b ->> 'round')::uuid and x.shop_id = me.shop_id and x.finished_at is null for update;
  if r.id is null then return 'not_found'; end if;
  if r.set_off_at is not null then return 'driver_left'; end if;
  select array_agg(v::uuid order by i) into wanted from jsonb_array_elements_text(b -> 'orders') with ordinality t(v, i);
  -- Exactly the orders that are in the van now, each once. Otherwise the list was old.
  if (select array_agg(s.order_id order by s.order_id) from public.stops s where s.round_id = r.id)
    is distinct from (select array_agg(w order by w) from unnest(wanted) w) then
    return 'changed';
  end if;
  update public.stops s set position = w.i from unnest(wanted) with ordinality w(id, i)
    where s.order_id = w.id and s.round_id = r.id;
  perform private.nudge_round(r.id);
  return null;
end $$;

create function private.set_off(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare r public.rounds; at timestamptz := private.phone_time(b, 'at');
begin
  if me.role <> 'driver' then return 'not_allowed'; end if;
  select * into r from public.rounds x
    where x.id = (b ->> 'round')::uuid and x.driver_id = me.id and x.finished_at is null for update;
  if r.id is null then return 'not_found'; end if;
  if r.set_off_at is not null then return 'already_done'; end if;
  -- The van may have left long before the phone found a signal. A phone's clock can
  -- be wrong, so: after the round was opened and before now.
  update public.rounds set set_off_at = greatest(r.opened_at, least(coalesce(at, now()), now())) where id = r.id;
  perform private.nudge_round(r.id);
  return null;
end $$;

-- What a driver may do at a door: the order is in their own van, and the van has left.
create function private.at_the_door(me public.people, o public.orders, out no text, out r public.rounds)
language plpgsql security definer set search_path = '' as $$
begin
  if o.id is null then no := 'not_yours'; return; end if;
  if o.state in ('delivered', 'cancelled') then no := 'already_done'; return; end if;
  select x.* into r from public.rounds x join public.stops s on s.round_id = x.id
    where s.order_id = o.id and x.driver_id = me.id and x.finished_at is null for update of x;
  if r.id is null then no := 'not_yours'; return; end if;
  if r.set_off_at is null then no := 'not_started'; end if;
end $$;

create function private.deliver(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare o public.orders; door record; r public.rounds; photo bytea; lat float8; lng float8; taken timestamptz;
begin
  if me.role <> 'driver' then return 'not_allowed'; end if;
  o := private.lock_order(me, b);
  door := private.at_the_door(me, o);
  if door.no is not null then return door.no; end if;
  r := door.r;
  begin
    photo := decode(b ->> 'photo', 'base64');
  exception when others then
    return 'no_proof';
  end;
  if photo is null or octet_length(photo) not between 1024 and 307200
    or substring(photo from 1 for 3) <> '\xffd8ff'::bytea
    or substring(photo from octet_length(photo) - 1 for 2) <> '\xffd9'::bytea then
    return 'no_proof';
  end if;
  if (b ->> 'cash')::integer is distinct from o.cash_cents then return 'wrong_cash'; end if;
  lat := (b ->> 'lat')::float8; lng := (b ->> 'lng')::float8; taken := private.phone_time(b, 'taken');
  if taken is null then return 'bad_input'; end if;
  -- A phone's clock can be wrong. The photo was taken after the van left and before now.
  insert into public.proofs (order_id, driver_id, photo, taken_at, lat, lng, away_m)
    values (o.id, me.id, photo, greatest(r.set_off_at, least(taken, now())), lat, lng,
            case when lat is not null then private.metres(lat, lng, o.lat, o.lng) end);
  if o.cash_cents > 0 then
    insert into public.takings (order_id, round_id, cents) values (o.id, r.id, o.cash_cents);
  end if;
  update public.orders set state = 'delivered', done_at = now() where id = o.id;
  perform private.nudge_order(o.id);
  perform private.nudge_round(r.id);
  perform private.finish_if_empty(r.id);
  return null;
end $$;

create function private.bring_back(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare o public.orders; door record;
begin
  if me.role <> 'driver' then return 'not_allowed'; end if;
  o := private.lock_order(me, b);
  door := private.at_the_door(me, o);
  if door.no is not null then return door.no; end if;
  if coalesce(b ->> 'reason', '') not in ('nobody', 'refused', 'address', 'damaged') then return 'bad_input'; end if;
  insert into public.returns (order_id, round_id, reason) values (o.id, (door.r).id, b ->> 'reason');
  delete from public.stops where order_id = o.id;
  update public.orders set state = 'shelf', returned = b ->> 'reason' where id = o.id;
  perform private.nudge_order(o.id);
  perform private.nudge_round((door.r).id);
  perform private.finish_if_empty((door.r).id);
  return null;
end $$;

create function private.let_go(me public.people, b jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare d public.people;
begin
  if me.role <> 'owner' then return 'not_allowed'; end if;
  perform 1 from public.shops s where s.id = me.shop_id for no key update;
  select * into d from public.people p
    where p.id = (b ->> 'driver')::uuid and p.shop_id = me.shop_id and p.role = 'driver' and p.left_at is null for update;
  if d.id is null then return 'not_found'; end if;
  if exists (select 1 from public.rounds r where r.driver_id = d.id and r.finished_at is null) then return 'still_out'; end if;
  update public.people set left_at = now() where id = d.id;
  delete from public.invites i where i.person_id = d.id; -- a code for somebody who is gone would only do harm
  perform private.new_feed(me.shop_id);
  return null;
end $$;

-- The one way to change anything. [act_id] is made on the phone: a repeat gets
-- the first answer. A refusal is a value and is not remembered.
create function public.act(act_id uuid, kind text, body jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.people := private.me(); no text; old public.acts; subject uuid;
begin
  if me.id is null then return '{"no":"not_allowed"}'; end if;
  begin
    if act_id is null or body is null then return '{"no":"bad_input"}'; end if;
    subject := coalesce(body ->> 'order', body ->> 'round', body ->> 'driver')::uuid;
    insert into public.acts (id, person_id, kind, about) values (act_id, me.id, act.kind, subject) on conflict do nothing;
    if not found then
      select * into old from public.acts a where a.id = act_id;
      if old.person_id = me.id and old.kind = act.kind and old.about is not distinct from subject then
        return '{"ok":true,"again":true}';
      end if;
      return '{"no":"bad_input"}';
    end if;
    no := case act.kind
      when 'add' then private.add_order(me, body)
      when 'cancel' then private.cancel_order(me, body)
      when 'hand_out' then private.hand_out(me, body)
      when 'take_back' then private.take_back(me, body)
      when 'arrange' then private.arrange(me, body)
      when 'set_off' then private.set_off(me, body)
      when 'deliver' then private.deliver(me, body)
      when 'bring_back' then private.bring_back(me, body)
      when 'let_go' then private.let_go(me, body)
      else 'bad_input' end;
  exception
    when check_violation or not_null_violation or unique_violation or invalid_text_representation or numeric_value_out_of_range
      or invalid_datetime_format or datetime_field_overflow or invalid_parameter_value then
      return '{"no":"bad_input"}';
  end;
  if no is not null then
    delete from public.acts where id = act_id;
    return jsonb_build_object('no', no);
  end if;
  perform private.nudge_shop(me.shop_id);
  return '{"ok":true}';
end $$;

create function public.report_place(at_lat float8, at_lng float8) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.people := private.me(); r uuid;
begin
  if me.id is null or me.role <> 'driver' then return '{"no":"not_allowed"}'; end if;
  if at_lat is null or at_lng is null or at_lat not between -90 and 90 or at_lng not between -180 and 180 then
    return '{"no":"bad_input"}';
  end if;
  select x.id into r from public.rounds x where x.driver_id = me.id and x.finished_at is null and x.set_off_at is not null for share;
  if r is null then return '{"no":"not_started"}'; end if;
  insert into public.vans as v (round_id, lat, lng, at) values (r, at_lat, at_lng, now()) -- the server's clock: a phone's can be wrong
    on conflict (round_id) do update set lat = excluded.lat, lng = excluded.lng, at = excluded.at;
  perform private.nudge_shop(me.shop_id);
  perform private.nudge_round(r);
  return '{"ok":true}';
end $$;

-- ------------------------------------------------------------------ reading

create function private.order_json(o public.orders, with_token boolean) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', o.id, 'number', o.number, 'customer', o.customer, 'street', o.street, 'note', o.note, 'items', o.items,
    'lat', o.lat, 'lng', o.lng, 'cash', o.cash_cents, 'state', o.state, 'returned', o.returned, 'done', o.done_at,
    'token', case when with_token then o.token end,
    'round', s.round_id, 'position', s.position, 'taken', p.taken_at, 'away', p.away_m)
  from (select 1) one
  left join public.stops s on s.order_id = o.id
  left join public.proofs p on p.order_id = o.id
$$;

create function private.round_json(r public.rounds) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', r.id, 'driver', r.driver_id, 'name', (select p.name from public.people p where p.id = r.driver_id),
    'setOff', r.set_off_at, 'finished', r.finished_at,
    'takings', coalesce((select sum(t.cents) from public.takings t where t.round_id = r.id), 0),
    'van', (select jsonb_build_object('lat', v.lat, 'lng', v.lng, 'at', v.at) from public.vans v where v.round_id = r.id))
$$;

create function private.shop_json(shop uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('name', s.name, 'lat', s.lat, 'lng', s.lng, 'feed', s.feed, 'now', now())
  from public.shops s where s.id = shop
$$;

create function public.whoami() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select jsonb_build_object('ok', true, 'role', p.role, 'name', p.name) from private.me() p where p.id is not null),
                  '{"no":"nobody"}')
$$;

-- The shop's day: what is open, and what was finished in the last 18 hours.
create function public.board() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.people := private.me();
begin
  if me.id is null or me.role <> 'owner' then return '{"no":"not_allowed"}'; end if;
  update public.people set seen_at = now() where id = me.id and seen_at < now() - interval '1 hour';
  if found then perform private.forget_old(); end if;
  return jsonb_build_object(
    'shop', private.shop_json(me.shop_id),
    'code_kept', not me.first or (select s.code_kept from public.shops s where s.id = me.shop_id),
    'drivers', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name, p.id)
      from public.people p where p.shop_id = me.shop_id and p.role = 'driver' and p.left_at is null), '[]'),
    'rounds', coalesce((select jsonb_agg(private.round_json(r) order by r.opened_at, r.id)
      from public.rounds r where r.shop_id = me.shop_id and (r.finished_at is null or r.finished_at > now() - interval '18 hours')), '[]'),
    'orders', coalesce((select jsonb_agg(private.order_json(o, true) order by o.number)
      from public.orders o where o.shop_id = me.shop_id and (o.done_at is null or o.done_at > now() - interval '18 hours')), '[]'));
end $$;

-- The rounds before those of the board, newest first, twenty at a time: for the
-- customer who asks about last week. [before] is the end of the last one seen.
create function public.earlier(before timestamptz default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare me public.people := private.me(); ids uuid[];
begin
  if me.id is null or me.role <> 'owner' then return '{"no":"not_allowed"}'; end if;
  select array_agg(x.id) into ids from (
    select r.id from public.rounds r where r.shop_id = me.shop_id
      and r.finished_at < least(coalesce(before, now()), now() - interval '18 hours')
    order by r.finished_at desc limit 20) x;
  return jsonb_build_object(
    'shop', private.shop_json(me.shop_id),
    'drivers', '[]'::jsonb,
    'rounds', coalesce((select jsonb_agg(private.round_json(r) order by r.finished_at desc)
      from public.rounds r where r.id = any (ids)), '[]'),
    'orders', coalesce((select jsonb_agg(private.order_json(o, true) order by o.number)
      from public.orders o join public.stops s on s.order_id = o.id where s.round_id = any (ids)), '[]'));
end $$;

-- The driver's own van, or the round they finished last today. With a new round in the
-- van, [owed] is the cash of the last one: it is still in the driver's pocket.
create function public.my_round() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare me public.people := private.me(); r public.rounds;
begin
  if me.id is null or me.role <> 'driver' then return '{"no":"not_allowed"}'; end if;
  select * into r from public.rounds x where x.driver_id = me.id
    and (x.finished_at is null or x.finished_at > now() - interval '18 hours')
    order by x.finished_at desc nulls first limit 1;
  return jsonb_build_object(
    'me', me.id,
    'shop', private.shop_json(me.shop_id),
    'round', case when r.id is not null then private.round_json(r) end,
    'owed', case when r.set_off_at is null then coalesce((select sum(t.cents) from public.takings t
      where t.round_id = (select x.id from public.rounds x where x.driver_id = me.id
        and x.finished_at > now() - interval '18 hours' order by x.finished_at desc limit 1)), 0) else 0 end,
    'orders', coalesce((select jsonb_agg(private.order_json(o, false) order by s.position)
      from public.stops s join public.orders o on o.id = s.order_id where s.round_id = r.id), '[]'));
end $$;

-- A link stops opening 30 days after the order is finished.
create function private.by_token(link text) returns public.orders
language sql stable security definer set search_path = '' as $$
  select o from public.orders o
  where o.token = link and char_length(link) = 32 and (o.done_at is null or o.done_at > now() - interval '30 days')
$$;

-- What the customer sees. Never who the other doors are. The van only to about 100
-- metres, until theirs is the next door and the van is well away from every other
-- door of the round: otherwise it would show where the last customer lives.
create function public.track(link text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare o public.orders := private.by_token(link); r public.rounds; s public.stops; before integer; near boolean; v public.vans;
begin
  if o.id is null then return '{"no":"not_found"}'; end if;
  select * into s from public.stops x where x.order_id = o.id;
  select * into r from public.rounds x where x.id = s.round_id;
  if o.state = 'loaded' and r.set_off_at is not null then
    select count(*) into before from public.stops x join public.orders y on y.id = x.order_id
      where x.round_id = r.id and y.state = 'loaded' and x.position < s.position;
  end if;
  select * into v from public.vans x where x.round_id = r.id;
  near := coalesce(before = 0, false) and v.round_id is not null and not exists (
    select 1 from public.orders d
    where d.id <> o.id and private.metres(v.lat, v.lng, d.lat, d.lng) < 150
      and (d.id in (select x.order_id from public.stops x where x.round_id = r.id)
        or d.id in (select x.order_id from public.returns x where x.round_id = r.id)));
  return jsonb_build_object(
    'shop', (select jsonb_build_object('name', p.name, 'lat', p.lat, 'lng', p.lng, 'now', now()) from public.shops p where p.id = o.shop_id),
    'number', o.number, 'customer', o.customer, 'street', o.street, 'items', o.items, 'cash', o.cash_cents,
    'lat', o.lat, 'lng', o.lng, 'state', o.state, 'returned', o.returned, 'before', before,
    'driver', case when o.state in ('loaded', 'delivered') then
      (select split_part(p.name, ' ', 1) from public.people p where p.id = r.driver_id) end,
    'taken', (select p.taken_at from public.proofs p where p.order_id = o.id),
    'van', case when before is not null and v.round_id is not null then jsonb_build_object(
        'lat', case when near then v.lat else round(v.lat::numeric, 3)::float8 end,
        'lng', case when near then v.lng else round(v.lng::numeric, 3)::float8 end,
        'at', v.at, 'exact', near) end);
end $$;

create function public.track_photo(link text) returns text
language sql stable security definer set search_path = '' as $$
  select replace(encode(p.photo, 'base64'), E'\n', '') from public.proofs p where p.order_id = (private.by_token(link)).id
$$;

create function public.photo(order_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select replace(encode(p.photo, 'base64'), E'\n', '')
  from public.proofs p join public.orders o on o.id = p.order_id, private.me() m
  where p.order_id = photo.order_id and o.shop_id = m.shop_id and (m.role = 'owner' or p.driver_id = m.id)
$$;

-- -------------------------------------------------------------------- doors

revoke all on all functions in schema public, private from public, anon, authenticated;
grant execute on function public.track(text), public.track_photo(text) to anon, authenticated;
grant execute on function
  public.open_shop(text, text, float8, float8), public.invite_driver(text, uuid), public.use_code(text),
  public.new_owner_code(), public.first_code(text), public.act(uuid, text, jsonb), public.report_place(float8, float8),
  public.whoami(), public.board(), public.earlier(timestamptz), public.my_round(), public.photo(uuid)
  to authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on functions from public, anon, authenticated;
