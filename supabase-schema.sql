-- Big Bazaar Supabase schema. Run this in the Supabase SQL Editor.
create extension if not exists pgcrypto;
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  role text not null default 'customer' check (role in ('customer','admin')),
  created_at timestamptz not null default now()
);
create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$
begin insert into public.profiles(id,email,role) values(new.id,new.email,'customer') on conflict(id) do update set email=excluded.email; return new; end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();
create or replace function public.is_admin() returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles where id=auth.uid() and role='admin'); $$;
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(), name text not null unique, category text not null, unit_label text not null,
  price numeric(10,2) not null check(price>=0), old_price numeric(10,2), badge text,
  image_url text not null, stock integer not null default 0 check(stock>=0), active boolean not null default true,
  sort_order integer not null default 0, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(), order_number text not null unique default ('BB-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8))),
  customer_id uuid references auth.users(id) on delete set null, customer_name text not null, customer_email text,
  customer_phone text not null, delivery_address text not null, total numeric(10,2) not null check(total>=0),
  status text not null default 'received' check(status in ('received','confirmed','packing','out_for_delivery','delivered','cancelled')),
  created_at timestamptz not null default now()
);
create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(), order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null, product_name text not null,
  quantity integer not null check(quantity>0), unit_price numeric(10,2) not null check(unit_price>=0), line_total numeric(10,2) not null
);
alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
drop policy if exists "read active catalog" on public.products;
create policy "read active catalog" on public.products for select to anon,authenticated using(active or public.is_admin());
drop policy if exists "admin manages catalog" on public.products;
create policy "admin manages catalog" on public.products for all to authenticated using(public.is_admin()) with check(public.is_admin());
drop policy if exists "read own profile" on public.profiles;
create policy "read own profile" on public.profiles for select to authenticated using(id=auth.uid() or public.is_admin());
drop policy if exists "read own orders" on public.orders;
create policy "read own orders" on public.orders for select to authenticated using(customer_id=auth.uid() or public.is_admin());
drop policy if exists "admin updates orders" on public.orders;
create policy "admin updates orders" on public.orders for update to authenticated using(public.is_admin()) with check(public.is_admin());
drop policy if exists "read items from own orders" on public.order_items;
create policy "read items from own orders" on public.order_items for select to authenticated using(exists(select 1 from public.orders o where o.id=order_id and (o.customer_id=auth.uid() or public.is_admin())));
grant select on public.products to anon,authenticated;
grant insert,update,delete on public.products to authenticated;
grant select on public.profiles,public.orders,public.order_items to authenticated;
grant update on public.orders to authenticated;
create or replace function public.place_order(p_customer_name text,p_customer_phone text,p_customer_email text,p_delivery_address text,p_items jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_item jsonb; v_product public.products%rowtype; v_qty integer; v_total numeric(10,2):=0; v_order public.orders%rowtype;
begin
  if length(trim(coalesce(p_customer_name,'')))<2 or length(trim(coalesce(p_customer_phone,'')))<8 or length(trim(coalesce(p_delivery_address,'')))<5 then raise exception 'Please check your delivery details.'; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 or jsonb_array_length(p_items)>50 then raise exception 'Your bag is empty or too large.'; end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_qty:=(v_item->>'quantity')::integer;
    if v_qty<1 or v_qty>50 then raise exception 'Please check item quantities.'; end if;
    select * into v_product from public.products where id=(v_item->>'product_id')::uuid and active for update;
    if not found then raise exception 'A product is no longer available.'; end if;
    if v_product.stock<v_qty then raise exception 'Not enough stock for %.',v_product.name; end if;
    v_total:=v_total+(v_product.price*v_qty);
  end loop;
  insert into public.orders(customer_id,customer_name,customer_email,customer_phone,delivery_address,total)
  values(auth.uid(),trim(p_customer_name),nullif(trim(coalesce(p_customer_email,'')),''),trim(p_customer_phone),trim(p_delivery_address),v_total) returning * into v_order;
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_qty:=(v_item->>'quantity')::integer;
    select * into v_product from public.products where id=(v_item->>'product_id')::uuid for update;
    update public.products set stock=stock-v_qty,updated_at=now() where id=v_product.id;
    insert into public.order_items(order_id,product_id,product_name,quantity,unit_price,line_total)
    values(v_order.id,v_product.id,v_product.name,v_qty,v_product.price,v_product.price*v_qty);
  end loop;
  return jsonb_build_object('order_id',v_order.id,'order_number',v_order.order_number,'total',v_order.total);
end; $$;
revoke all on function public.place_order(text,text,text,text,jsonb) from public;
grant execute on function public.place_order(text,text,text,text,jsonb) to anon,authenticated;
insert into public.products(name,category,unit_label,price,old_price,badge,image_url,stock,sort_order) values
('Avocado, ripe & ready','Fresh produce','2 pieces',129,159,'JUST IN','https://images.unsplash.com/photo-1523049673857-eb18f1d7b578?auto=format&fit=crop&w=700&q=82',30,1),
('Strawberries, sweet','Fresh produce','250 g',99,129,'SAVE 23%','https://images.unsplash.com/photo-1464965911861-746a04b4bca6?auto=format&fit=crop&w=700&q=82',35,2),
('Farm fresh whole milk','Dairy & eggs','1 litre',68,null,'FRESH DAILY','https://images.unsplash.com/photo-1550583724-b2692b85b150?auto=format&fit=crop&w=700&q=82',50,3),
('Sourdough country loaf','Pantry','400 g',149,null,'BAKERY PICK','https://images.unsplash.com/photo-1509440159596-0249088772ff?auto=format&fit=crop&w=700&q=82',18,4),
('Sweet baby oranges','Fresh produce','1 kg',119,149,'SAVE 20%','https://images.unsplash.com/photo-1547514701-42782101795e?auto=format&fit=crop&w=700&q=82',26,5),
('Greek style yoghurt','Dairy & eggs','400 g',115,null,'CUSTOMER LOVE','https://images.unsplash.com/photo-1488477181946-6428a0291777?auto=format&fit=crop&w=700&q=82',24,6),
('Creamy peanut butter','Pantry','340 g',189,219,'SAVE 14%','https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=700&q=82',20,7),
('Sea salt kettle chips','Snacks','150 g',79,null,'A LITTLE TREAT','https://images.unsplash.com/photo-1566478989037-eec170784d0b?auto=format&fit=crop&w=700&q=82',31,8),
('Golden bananas','Fresh produce','6 pieces',49,null,'FRESH DAILY','https://images.unsplash.com/photo-1571771894821-ce9b6c11b08e?auto=format&fit=crop&w=700&q=82',40,9),
('Free-range brown eggs','Dairy & eggs','6 pieces',89,null,'FARM PICK','https://images.unsplash.com/photo-1518569656558-1f25e69d93d7?auto=format&fit=crop&w=700&q=82',27,10),
('Cold pressed orange juice','Dairy & eggs','750 ml',159,189,'SAVE 16%','https://images.unsplash.com/photo-1600271886742-f049cd451bba?auto=format&fit=crop&w=700&q=82',16,11),
('Mixed nuts & berries','Snacks','200 g',229,null,'PANTRY HERO','https://images.unsplash.com/photo-1599599810694-b5ac4dd8f708?auto=format&fit=crop&w=700&q=82',19,12)
on conflict do nothing;
-- Optional: after signing up your admin account, grant it admin privileges:
-- update public.profiles set role='admin' where email='your-admin-email@example.com';