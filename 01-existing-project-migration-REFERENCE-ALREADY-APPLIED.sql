-- REFERENCE ONLY: This migration was already executed successfully in the existing Supabase project. DO NOT RUN IT AGAIN.
-- MUHLUK Digital Solutions — additive migration for the EXISTING Supabase project
-- Project ref: dbmoqlmgwnnimrkykhpo
-- Run once in Supabase SQL Editor after taking a backup.
-- This script does not drop existing tables, buckets, users, or customer records.

begin;

create extension if not exists pgcrypto;

-- 1) Register the existing, confirmed owner account. Public signup never grants admin.
insert into public.site_admins (user_id)
select id from auth.users
where lower(email) = lower('muhluk2000@outlook.com')
on conflict (user_id) do nothing;

update public.customer_profiles
set full_name = case when coalesce(trim(full_name),'') = '' then 'MUHLUK Official' else full_name end,
    updated_at = now()
where user_id = (select id from auth.users where lower(email)=lower('muhluk2000@outlook.com') limit 1);

-- 2) Safer customer profile column permissions.
revoke update on public.customer_profiles from authenticated;
grant select on public.customer_profiles to authenticated;
grant update (full_name) on public.customer_profiles to authenticated;

-- 3) Enquiries are created through the Cloudflare Function after server-side
-- Turnstile + Supabase Auth verification. Remove direct browser inserts.
drop policy if exists "Customers create own enquiries" on public.contact_messages;
revoke insert on public.contact_messages from anon, authenticated;
grant select on public.contact_messages to authenticated;
grant select, insert, update, delete on public.contact_messages to service_role;
create index if not exists contact_messages_user_created_idx
  on public.contact_messages(user_id, created_at desc);
create index if not exists contact_messages_status_created_idx
  on public.contact_messages(status, created_at desc);

-- Atomic enquiry + first conversation message. Only service_role may call this;
-- the Cloudflare Function first validates the user's access token and Turnstile.
create or replace function public.create_customer_enquiry(
  p_user_id uuid,
  p_name text,
  p_email text,
  p_phone text,
  p_service text,
  p_budget text,
  p_subject text,
  p_message text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare v_enquiry_id uuid;
begin
  if p_user_id is null or coalesce(length(trim(p_name)),0) < 2
     or coalesce(length(trim(p_email)),0) < 5
     or coalesce(length(trim(p_service)),0) < 2
     or coalesce(length(trim(p_subject)),0) < 2
     or coalesce(length(trim(p_message)),0) < 10 then
    raise exception 'Please complete all required enquiry fields.';
  end if;
  insert into public.contact_messages
    (user_id,name,email,phone,service,budget,subject,message,status,is_read,archived)
  values
    (p_user_id,trim(p_name),lower(trim(p_email)),nullif(trim(p_phone),''),trim(p_service),
     nullif(trim(p_budget),''),trim(p_subject),trim(p_message),'new',false,false)
  returning id into v_enquiry_id;

  insert into public.customer_messages(customer_id,sender_id,body)
  values(p_user_id,p_user_id,'New project enquiry: '||trim(p_subject)||E'\n\n'||trim(p_message));
  return v_enquiry_id;
end;
$fn$;
revoke all on function public.create_customer_enquiry(uuid,text,text,text,text,text,text,text) from public, anon, authenticated;
grant execute on function public.create_customer_enquiry(uuid,text,text,text,text,text,text,text) to service_role;

-- 4) Tighten message permissions: customers and admins may send, but no client
-- may edit existing message text, sender identity, or conversation ownership.
drop policy if exists "Send own or admin messages" on public.customer_messages;
drop policy if exists "Customer sends own messages" on public.customer_messages;
drop policy if exists "Admin sends customer messages" on public.customer_messages;
drop policy if exists "Update message read status or admin archive" on public.customer_messages;
revoke update on public.customer_messages from authenticated;
grant select, insert on public.customer_messages to authenticated;
grant delete on public.customer_messages to authenticated;
create policy "Customer sends own messages"
on public.customer_messages for insert to authenticated
with check (customer_id = (select auth.uid()) and sender_id = (select auth.uid()));
create policy "Admin sends customer messages"
on public.customer_messages for insert to authenticated
with check (public.is_site_admin() and sender_id = (select auth.uid()));
-- Existing admin delete policy is retained; the RLS policy controls who may delete.
create index if not exists customer_messages_sender_created_idx
  on public.customer_messages(sender_id, created_at desc);

-- 5) Remove the permissive feedback insert rule that allowed customers to set
-- approved=true. Customers can submit pending feedback only.
drop policy if exists "Customers submit own feedback" on public.customer_feedback;
drop policy if exists "customer_submit_feedback" on public.customer_feedback;
drop policy if exists "Public reads approved feedback" on public.customer_feedback;
drop policy if exists "public_read_approved_feedback" on public.customer_feedback;
create policy "Public reads approved feedback"
on public.customer_feedback for select to anon, authenticated
using (approved = true);
create policy "Customers submit pending feedback"
on public.customer_feedback for insert to authenticated
with check (user_id = (select auth.uid()) and approved = false);
create index if not exists customer_feedback_user_created_idx
  on public.customer_feedback(user_id, created_at desc);

-- 6) Public site settings are limited to non-secret contact settings.
drop policy if exists "Public reads website settings" on public.site_settings;
drop policy if exists "Public reads safe settings" on public.site_settings;
create policy "Public reads safe settings"
on public.site_settings for select to anon, authenticated
using (key in ('whatsapp_number','whatsapp_enabled','public_email','public_phone'));


-- Split public item visibility from authenticated admin visibility so anonymous
-- visitors never need permission to execute the administrator-check function.
drop policy if exists "Public reads active site items" on public.site_items;
drop policy if exists "Public reads active items" on public.site_items;
drop policy if exists "Admins read all site items" on public.site_items;
create policy "Public reads active items"
on public.site_items for select to anon, authenticated
using (active = true);
create policy "Admins read all site items"
on public.site_items for select to authenticated
using (public.is_site_admin());

-- Bound upload sizes and content types for the existing buckets.
update storage.buckets
set file_size_limit = 20971520,
    allowed_mime_types = array[
      'application/pdf','image/jpeg','image/png','image/webp',
      'application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/zip','application/x-zip-compressed'
    ]
where id = 'customer-files';

update storage.buckets
set file_size_limit = 8388608,
    allowed_mime_types = array['image/jpeg','image/png','image/webp']
where id = 'portfolio';

-- 7) Portfolio metadata table. Image files remain in the existing public
-- 'portfolio' bucket; admin-only writes are enforced here and in storage.objects.
create table if not exists public.portfolio_items (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 2 and 120),
  description text not null default '',
  image_path text not null,
  image_url text not null,
  project_url text,
  sort_order integer not null default 100,
  published boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.portfolio_items enable row level security;
revoke all on public.portfolio_items from anon, authenticated;
grant select on public.portfolio_items to anon, authenticated;
grant insert, update, delete on public.portfolio_items to authenticated;
drop policy if exists "Public reads published portfolio" on public.portfolio_items;
drop policy if exists "Admin manages portfolio metadata" on public.portfolio_items;
create policy "Public reads published portfolio"
on public.portfolio_items for select to anon, authenticated
using (published = true);
create policy "Admins read all portfolio metadata"
on public.portfolio_items for select to authenticated
using (public.is_site_admin());
create policy "Admin manages portfolio metadata"
on public.portfolio_items for all to authenticated
using (public.is_site_admin()) with check (public.is_site_admin());

-- 8) Quotes and orders. Customer acceptance is performed through a checked RPC.
create table if not exists public.project_quotes (
  id uuid primary key default gen_random_uuid(),
  enquiry_id uuid not null references public.contact_messages(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'NGN' check (currency in ('NGN','USD','GBP','EUR','GHS','ZAR')),
  details text not null check (length(trim(details)) between 2 and 3000),
  status text not null default 'sent' check (status in ('draft','sent','accepted','declined')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.project_quotes enable row level security;
revoke all on public.project_quotes from anon, authenticated;
grant select on public.project_quotes to authenticated;
grant insert, update, delete on public.project_quotes to authenticated;
create policy "Customers read own quotes"
on public.project_quotes for select to authenticated
using (customer_id = (select auth.uid()) or public.is_site_admin());
create policy "Admins manage quotes"
on public.project_quotes for all to authenticated
using (public.is_site_admin()) with check (public.is_site_admin());
create index if not exists project_quotes_customer_created_idx
  on public.project_quotes(customer_id, created_at desc);

create table if not exists public.project_orders (
  id uuid primary key default gen_random_uuid(),
  quote_id uuid not null unique references public.project_quotes(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'awaiting_payment' check (status in ('awaiting_payment','in_progress','completed','closed')),
  payment_status text not null default 'not_submitted' check (payment_status in ('not_submitted','pending_review','verified','rejected')),
  payment_reference text,
  payment_proof_path text,
  payment_instructions text not null default 'Payment instructions will be shared after quotation acceptance.',
  delivery_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.project_orders add column if not exists payment_instructions text not null default 'Payment instructions will be shared after quotation acceptance.';
alter table public.project_orders enable row level security;
revoke all on public.project_orders from anon, authenticated;
grant select on public.project_orders to authenticated;
grant update (status,payment_status,payment_reference,payment_proof_path,payment_instructions,delivery_path,updated_at) on public.project_orders to authenticated;
create policy "Customers read own orders"
on public.project_orders for select to authenticated
using (customer_id = (select auth.uid()) or public.is_site_admin());
create policy "Admins manage orders"
on public.project_orders for all to authenticated
using (public.is_site_admin()) with check (public.is_site_admin());
create index if not exists project_orders_customer_created_idx
  on public.project_orders(customer_id, created_at desc);

create or replace function public.respond_to_project_quote(p_quote_id uuid, p_accept boolean)
returns uuid
language plpgsql security definer set search_path = ''
as $fn$
declare v_customer uuid; v_status text; v_order_id uuid;
begin
  select customer_id,status into v_customer,v_status
  from public.project_quotes where id=p_quote_id for update;
  if v_customer is null or v_customer <> (select auth.uid()) then
    raise exception 'Quotation not found for this account.';
  end if;
  if v_status <> 'sent' then raise exception 'This quotation is no longer awaiting a response.'; end if;
  update public.project_quotes set status=case when p_accept then 'accepted' else 'declined' end,updated_at=now()
  where id=p_quote_id;
  if p_accept then
    insert into public.project_orders(quote_id,customer_id)
    values(p_quote_id,v_customer)
    on conflict(quote_id) do update set quote_id=excluded.quote_id
    returning id into v_order_id;
  end if;
  return v_order_id;
end;
$fn$;
revoke all on function public.respond_to_project_quote(uuid,boolean) from public, anon;
grant execute on function public.respond_to_project_quote(uuid,boolean) to authenticated;

create or replace function public.submit_order_payment_proof(p_order_id uuid,p_reference text,p_file_path text)
returns void language plpgsql security definer set search_path = ''
as $fn$
begin
  update public.project_orders
  set payment_reference=left(trim(p_reference),120),
      payment_proof_path=p_file_path,
      payment_status='pending_review',updated_at=now()
  where id=p_order_id and customer_id=(select auth.uid())
    and p_file_path like ((select auth.uid())::text||'/payments/'||p_order_id::text||'/%')
    and length(trim(p_reference)) between 1 and 120;
  if not found then raise exception 'Order not found or payment details are invalid.'; end if;
end;
$fn$;
revoke all on function public.submit_order_payment_proof(uuid,text,text) from public, anon;
grant execute on function public.submit_order_payment_proof(uuid,text,text) to authenticated;

-- Ensure new tables are protected by RLS even if the event trigger is changed later.
alter table public.portfolio_items enable row level security;
alter table public.project_quotes enable row level security;
alter table public.project_orders enable row level security;

commit;
notify pgrst, 'reload schema';

-- After running, verify the owner role:
-- select sa.user_id, u.email from public.site_admins sa join auth.users u on u.id=sa.user_id;
-- select public.is_site_admin(); -- run while signed in as the owner via the app, not in SQL Editor
