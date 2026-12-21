-- =====================================================================
-- POULTRY FARM APP: Supabase schema (v1)
-- Run in Supabase SQL Editor. Layers now, broilers later (flock.type).
-- Roles: owner | manager | worker. Invite-only access, any email.
-- Rule: nothing is hard-deleted by users; mistakes are VOIDED (audit trail).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------- Core: farm, people, invitations, settings ----------------
create table farms (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz default now()
);

create table profiles (                      -- one row per approved person
  user_id uuid primary key references auth.users(id) on delete cascade,
  farm_id uuid not null references farms(id),
  email text not null,
  full_name text,
  role text not null check (role in ('owner','manager','worker')),
  active boolean not null default true,      -- false = access removed, history kept
  created_at timestamptz default now()
);

create table invitations (                   -- owner invites by email + role
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  email text not null,
  role text not null check (role in ('owner','manager','worker')),
  status text not null default 'pending' check (status in ('pending','accepted','cancelled')),
  invited_by uuid references auth.users(id),
  created_at timestamptz default now()
);
create unique index on invitations (farm_id, lower(email)) where status = 'pending';

create table settings (                      -- editable later in the app
  farm_id uuid primary key references farms(id),
  sender_email text,                         -- FILL IN LATER (Brevo sender)
  sender_name text,
  report_recipients text[] default '{}',     -- who gets daily/weekly summaries
  mortality_alert_pct numeric default 1.0,   -- daily mortality % that triggers alert
  low_feed_alert_bags numeric default 10,
  eggs_per_crate int not null default 30
);

-- ---------- Flocks ----------------------------------------------------
create table flocks (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  name text not null,                        -- e.g. "Batch 3 / House A"
  type text not null default 'layer' check (type in ('layer','broiler')),
  breed text,
  source text,                               -- hatchery / supplier
  date_placed date not null,
  age_at_placement_days int default 0,
  opening_count int not null check (opening_count >= 0),
  status text not null default 'active' check (status in ('active','closed')),
  closed_on date,
  notes text,
  created_by uuid references auth.users(id),
  created_at timestamptz default now()
);

-- ---------- Daily records (workers enter these) ----------------------
create table egg_collections (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  flock_id uuid not null references flocks(id),
  date date not null,
  good int not null default 0 check (good >= 0),
  cracked int not null default 0 check (cracked >= 0),
  rejected int not null default 0 check (rejected >= 0),
  notes text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);
create unique index on egg_collections (flock_id, date) where voided_at is null;

create table mortality_records (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  flock_id uuid not null references flocks(id),
  date date not null,
  deaths int not null default 0 check (deaths >= 0),
  culls int not null default 0 check (culls >= 0),
  cause text,
  notes text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

create table feed_usage (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  flock_id uuid not null references flocks(id),
  date date not null,
  feed_type text,
  bags numeric not null check (bags >= 0),
  kg numeric,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

create table health_records (                -- vaccines & medication
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  flock_id uuid not null references flocks(id),
  date date not null,
  kind text not null check (kind in ('vaccine','medication','other')),
  product text, dose text, notes text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

-- ---------- Accounts & ledger ----------------------------------------
create table accounts (                      -- Cash, MoMo, Bank...
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  name text not null,
  kind text not null check (kind in ('cash','momo','bank')),
  opening_balance numeric not null default 0,
  active boolean not null default true
);

create table ledger (                        -- single source of financial truth
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  date date not null,
  type text not null check (type in ('receipt','payment','transfer_in','transfer_out')),
  account_id uuid not null references accounts(id),
  amount numeric not null check (amount > 0),
  source_table text,                         -- traceability: where it came from
  source_id uuid,
  description text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

-- ---------- Customers, prices, sales ---------------------------------
create table customers (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  name text not null,
  phone text, email text,
  customer_type text not null default 'retail' check (customer_type in ('retail','wholesale','regular')),
  credit_allowed boolean not null default false,
  credit_limit numeric default 0,
  active boolean not null default true,
  created_at timestamptz default now()
);

create table price_list (                    -- defaults only; sale line can override
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  item text not null check (item in ('eggs','spent_hen','broiler','manure','other')),
  egg_size text,                             -- e.g. small/medium/large (eggs)
  customer_type text,                        -- null = applies to all
  unit text not null,                        -- crate | egg | bird | bag
  price numeric not null check (price >= 0),
  effective_from date not null default current_date
);

create table sales (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  date date not null,
  customer_id uuid references customers(id), -- null = walk-in (must be paid in full)
  total_amount numeric not null default 0,
  notes text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

create table sale_items (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references sales(id) on delete cascade,
  farm_id uuid not null references farms(id),
  flock_id uuid references flocks(id),
  item text not null check (item in ('eggs','spent_hen','broiler','manure','other')),
  egg_size text,
  unit text not null,                        -- crate | egg | bird | bag
  quantity numeric not null check (quantity > 0),
  unit_price numeric not null check (unit_price >= 0),  -- price actually charged
  line_total numeric generated always as (quantity * unit_price) stored,
  birds_out int not null default 0           -- birds leaving stock (bird sales)
);

create table payments (                      -- customer payments (also sale-time payments)
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  date date not null,
  customer_id uuid references customers(id),
  sale_id uuid references sales(id),         -- optional link
  account_id uuid not null references accounts(id),
  amount numeric not null check (amount > 0),
  reference text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

-- ---------- Suppliers & purchases ------------------------------------
create table suppliers (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  name text not null, phone text, email text,
  active boolean not null default true
);

create table purchases (
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  date date not null,
  supplier_id uuid references suppliers(id),
  category text not null check (category in
    ('feed','drugs_vaccines','chicks_birds','labour','utilities','transport','equipment','other')),
  description text,
  flock_id uuid references flocks(id),       -- optional: cost attributed to a flock
  quantity numeric, unit text,
  total_amount numeric not null check (total_amount >= 0),
  amount_paid numeric not null default 0 check (amount_paid >= 0),
  account_id uuid references accounts(id),   -- required when amount_paid > 0
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

create table supplier_payments (             -- paying off credit purchases
  id uuid primary key default gen_random_uuid(),
  farm_id uuid not null references farms(id),
  date date not null,
  supplier_id uuid not null references suppliers(id),
  account_id uuid not null references accounts(id),
  amount numeric not null check (amount > 0),
  reference text,
  created_by uuid references auth.users(id) default auth.uid(),
  created_at timestamptz default now(),
  voided_at timestamptz, voided_by uuid, void_reason text
);

-- ---------- Audit log -------------------------------------------------
create table audit_log (
  id bigserial primary key,
  farm_id uuid, user_id uuid, action text, table_name text, record_id uuid,
  detail jsonb, at timestamptz default now()
);

-- =====================================================================
-- ACCESS HELPERS
-- =====================================================================
create or replace function my_farm() returns uuid
language sql stable security definer set search_path = public as
$$ select farm_id from profiles where user_id = auth.uid() and active $$;

create or replace function my_role() returns text
language sql stable security definer set search_path = public as
$$ select role from profiles where user_id = auth.uid() and active $$;

-- New auth user: gets access ONLY if a pending invitation matches their email.
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare inv invitations%rowtype;
begin
  select * into inv from invitations
   where lower(email) = lower(new.email) and status = 'pending' limit 1;
  if found then
    insert into profiles (user_id, farm_id, email, role)
      values (new.id, inv.farm_id, new.email, inv.role);
    update invitations set status = 'accepted' where id = inv.id;
  end if;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function handle_new_user();

-- =====================================================================
-- LEDGER POSTING (source records -> ledger, always traceable)
-- =====================================================================
create or replace function post_to_ledger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'payments' then
    insert into ledger (farm_id,date,type,account_id,amount,source_table,source_id,description,created_by)
    values (new.farm_id,new.date,'receipt',new.account_id,new.amount,'payments',new.id,
            coalesce(new.reference,'Customer payment'),new.created_by);
  elsif tg_table_name = 'purchases' and new.amount_paid > 0 then
    insert into ledger (farm_id,date,type,account_id,amount,source_table,source_id,description,created_by)
    values (new.farm_id,new.date,'payment',new.account_id,new.amount_paid,'purchases',new.id,
            coalesce(new.description,new.category),new.created_by);
  elsif tg_table_name = 'supplier_payments' then
    insert into ledger (farm_id,date,type,account_id,amount,source_table,source_id,description,created_by)
    values (new.farm_id,new.date,'payment',new.account_id,new.amount,'supplier_payments',new.id,
            coalesce(new.reference,'Supplier payment'),new.created_by);
  end if;
  return new;
end $$;

create trigger t_post_payments after insert on payments
  for each row execute function post_to_ledger();
create trigger t_post_purchases after insert on purchases
  for each row execute function post_to_ledger();
create trigger t_post_supplier_payments after insert on supplier_payments
  for each row execute function post_to_ledger();

-- Voiding a source record voids its ledger entry too.
create or replace function void_ledger_for_source() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.voided_at is not null and old.voided_at is null then
    update ledger set voided_at = new.voided_at, voided_by = new.voided_by,
           void_reason = new.void_reason
     where source_table = tg_table_name and source_id = new.id and voided_at is null;
    insert into audit_log (farm_id,user_id,action,table_name,record_id,detail)
    values (new.farm_id,auth.uid(),'void',tg_table_name,new.id,
            jsonb_build_object('reason',new.void_reason));
  end if;
  return new;
end $$;
create trigger t_void_payments after update on payments
  for each row execute function void_ledger_for_source();
create trigger t_void_purchases after update on purchases
  for each row execute function void_ledger_for_source();
create trigger t_void_supplier_payments after update on supplier_payments
  for each row execute function void_ledger_for_source();

-- =====================================================================
-- ROW-LEVEL SECURITY
--  worker : read flocks/customers/prices/own recent records; INSERT daily
--           records, sales and customer payments. No edit, no void.
--  manager: everything except users/invitations/settings.
--  owner  : everything.
-- =====================================================================
do $$
declare t text;
begin
  -- all tables with farm_id: enable RLS
  for t in select unnest(array['farms','profiles','invitations','settings','flocks',
    'egg_collections','mortality_records','feed_usage','health_records','accounts','ledger',
    'customers','price_list','sales','sale_items','payments','suppliers','purchases',
    'supplier_payments','audit_log']) loop
    execute format('alter table %I enable row level security', t);
  end loop;

  -- READ for everyone on the farm
  for t in select unnest(array['flocks','egg_collections','mortality_records','feed_usage',
    'health_records','customers','price_list','sales','sale_items','payments','accounts']) loop
    execute format('create policy "%1$s_read" on %1$s for select using (farm_id = my_farm())', t);
  end loop;

  -- READ for manager/owner only (money & supplier side)
  for t in select unnest(array['ledger','suppliers','purchases','supplier_payments','audit_log']) loop
    execute format('create policy "%1$s_read" on %1$s for select using (farm_id = my_farm() and my_role() in (''manager'',''owner''))', t);
  end loop;

  -- INSERT: workers may insert daily records, sales, sale items, payments
  for t in select unnest(array['egg_collections','mortality_records','feed_usage',
    'health_records','sales','sale_items','payments']) loop
    execute format('create policy "%1$s_ins" on %1$s for insert with check (farm_id = my_farm())', t);
  end loop;

  -- INSERT + UPDATE (incl. void): manager/owner only
  for t in select unnest(array['flocks','customers','price_list','accounts','ledger','suppliers',
    'purchases','supplier_payments']) loop
    execute format('create policy "%1$s_ins" on %1$s for insert with check (farm_id = my_farm() and my_role() in (''manager'',''owner''))', t);
  end loop;

  for t in select unnest(array['flocks','egg_collections','mortality_records','feed_usage',
    'health_records','customers','price_list','accounts','suppliers','sales','sale_items',
    'payments','purchases','supplier_payments']) loop
    execute format('create policy "%1$s_upd" on %1$s for update using (farm_id = my_farm() and my_role() in (''manager'',''owner'')) with check (farm_id = my_farm())', t);
  end loop;
  -- No DELETE policies anywhere: records are voided, never deleted.
end $$;

create policy farms_read on farms for select using (id = my_farm());
create policy farms_owner_upd on farms for update
  using (id = my_farm() and my_role() = 'owner');   -- rename the business later
create policy profiles_read on profiles for select using (farm_id = my_farm());
create policy profiles_owner_upd on profiles for update using (farm_id = my_farm() and my_role() = 'owner');
create policy inv_owner_all on invitations for all
  using (farm_id = my_farm() and my_role() = 'owner')
  with check (farm_id = my_farm() and my_role() = 'owner');
create policy settings_read on settings for select using (farm_id = my_farm());
create policy settings_owner_upd on settings for update using (farm_id = my_farm() and my_role() = 'owner');

-- =====================================================================
-- VIEWS: live bird stock, balances, lay rate
-- (create with security_invoker so RLS applies to the viewer)
-- =====================================================================
create view flock_stock with (security_invoker = true) as
select f.id as flock_id, f.farm_id, f.name, f.type, f.status, f.opening_count,
  coalesce(m.deaths,0) as deaths, coalesce(m.culls,0) as culls,
  coalesce(s.birds_out,0) as birds_sold,
  f.opening_count - coalesce(m.deaths,0) - coalesce(m.culls,0) - coalesce(s.birds_out,0) as live_birds,
  case when f.opening_count > 0
       then round(100.0 * coalesce(m.deaths,0) / f.opening_count, 2) end as mortality_pct
from flocks f
left join (select flock_id, sum(deaths) deaths, sum(culls) culls
           from mortality_records where voided_at is null group by flock_id) m on m.flock_id = f.id
left join (select si.flock_id, sum(si.birds_out) birds_out
           from sale_items si join sales s on s.id = si.sale_id and s.voided_at is null
           group by si.flock_id) s on s.flock_id = f.id;

create view customer_balances with (security_invoker = true) as
select c.id as customer_id, c.farm_id, c.name, c.credit_limit,
  coalesce(s.total,0) as total_sales,
  coalesce(p.total,0) as total_paid,
  coalesce(s.total,0) - coalesce(p.total,0) as balance_owed
from customers c
left join (select customer_id, sum(total_amount) total from sales
           where voided_at is null group by customer_id) s on s.customer_id = c.id
left join (select customer_id, sum(amount) total from payments
           where voided_at is null group by customer_id) p on p.customer_id = c.id;

create view supplier_balances with (security_invoker = true) as
select sp.id as supplier_id, sp.farm_id, sp.name,
  coalesce(b.owed,0) - coalesce(pp.paid,0) as balance_owed_to_supplier
from suppliers sp
left join (select supplier_id, sum(total_amount - amount_paid) owed from purchases
           where voided_at is null group by supplier_id) b on b.supplier_id = sp.id
left join (select supplier_id, sum(amount) paid from supplier_payments
           where voided_at is null group by supplier_id) pp on pp.supplier_id = sp.id;

create view account_balances with (security_invoker = true) as
select a.id as account_id, a.farm_id, a.name, a.kind,
  a.opening_balance
  + coalesce(sum(case when l.type in ('receipt','transfer_in') then l.amount end),0)
  - coalesce(sum(case when l.type in ('payment','transfer_out') then l.amount end),0) as balance
from accounts a
left join ledger l on l.account_id = a.id and l.voided_at is null
group by a.id;

create view daily_lay_rate with (security_invoker = true) as
select e.farm_id, e.flock_id, e.date,
  e.good, e.cracked, e.rejected, (e.good + e.cracked + e.rejected) as total_eggs,
  fs.live_birds,
  case when fs.live_birds > 0
       then round(100.0 * (e.good + e.cracked + e.rejected) / fs.live_birds, 1) end as lay_rate_pct
from egg_collections e
join flock_stock fs on fs.flock_id = e.flock_id
where e.voided_at is null;
-- NOTE: live_birds here is current stock, a fine v1 approximation. A later
-- version can compute birds alive on each date.

-- =====================================================================
-- FIRST-TIME SETUP (run once, with YOUR email)
-- 1. Create the farm and settings:
--    insert into farms (name) values ('Loki Farm') returning id;
--    insert into settings (farm_id) values ('<farm id>');
--    (The name lives in farms.name; the app will let the owner rename it
--    later, and every page, report and email reads it from there.)
-- 2. Create an owner invitation for yourself:
--    insert into invitations (farm_id, email, role)
--      values ('<farm id>', 'juniaagenda@gmail.com', 'owner');
-- 3. Sign in once with that email: the trigger creates your owner profile.
-- 4. Add accounts (Cash, MoMo, Bank) and a first flock in the app.
-- Turn OFF public sign-ups in Supabase Auth settings; invite via the
-- Netlify function (service-role key stays server-side).
-- =====================================================================
