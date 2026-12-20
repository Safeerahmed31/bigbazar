-- Big Bazaar customer account upgrade. Run once in Supabase SQL Editor.
alter table public.profiles add column if not exists full_name text;
alter table public.profiles add column if not exists phone text;
create or replace function public.is_customer() returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles where id=auth.uid() and role='customer'); $$;
create or replace function public.update_customer_profile(p_full_name text,p_phone text) returns void language plpgsql security definer set search_path=public as $$ begin if auth.uid() is null then raise exception 'Sign in required.'; end if; if not public.is_customer() then raise exception 'Customer account access required.'; end if; update public.profiles set full_name=nullif(trim(coalesce(p_full_name,'')),''), phone=nullif(trim(coalesce(p_phone,'')),'') where id=auth.uid(); end; $$;
revoke all on function public.update_customer_profile(text,text) from public;
grant execute on function public.update_customer_profile(text,text) to authenticated;
create table if not exists public.customer_addresses (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 label text not null, recipient text not null, phone text not null, address text not null, city text,
 is_default boolean not null default false, created_at timestamptz not null default now()
);
create table if not exists public.customer_favorites (
 user_id uuid not null references auth.users(id) on delete cascade,
 product_id uuid not null references public.products(id) on delete cascade,
 created_at timestamptz not null default now(), primary key(user_id,product_id)
);
create table if not exists public.customer_cart_items (
 user_id uuid not null references auth.users(id) on delete cascade,
 product_id uuid not null references public.products(id) on delete cascade,
 quantity integer not null check(quantity between 1 and 50), updated_at timestamptz not null default now(),
 primary key(user_id,product_id)
);
alter table public.customer_addresses enable row level security;
alter table public.customer_favorites enable row level security;
alter table public.customer_cart_items enable row level security;
drop policy if exists "customers manage own addresses" on public.customer_addresses;
create policy "customers manage own addresses" on public.customer_addresses for all to authenticated using(user_id=auth.uid() and public.is_customer()) with check(user_id=auth.uid() and public.is_customer());
drop policy if exists "customers manage own favorites" on public.customer_favorites;
create policy "customers manage own favorites" on public.customer_favorites for all to authenticated using(user_id=auth.uid() and public.is_customer()) with check(user_id=auth.uid() and public.is_customer());
drop policy if exists "customers manage own cart" on public.customer_cart_items;
create policy "customers manage own cart" on public.customer_cart_items for all to authenticated using(user_id=auth.uid() and public.is_customer()) with check(user_id=auth.uid() and public.is_customer());
grant select,insert,update,delete on public.customer_addresses,public.customer_favorites,public.customer_cart_items to authenticated;
drop policy if exists "read own orders" on public.orders;
create policy "read own orders" on public.orders for select to authenticated using((customer_id=auth.uid() and public.is_customer()) or public.is_admin());
-- More sample products for the storefront. Images are real product photography from Unsplash.
insert into public.products(name,category,unit_label,price,old_price,badge,image_url,stock,sort_order) values
('Alphonso mangoes','Fresh produce','1 kg',249,299,'SEASONAL','https://images.unsplash.com/photo-1553279768-865429fa0078?auto=format&fit=crop&w=700&q=82',28,13),
('Baby spinach','Fresh produce','200 g',49,null,'FRESH DAILY','https://images.unsplash.com/photo-1576045057995-568f588f82fb?auto=format&fit=crop&w=700&q=82',22,14),
('Red bell peppers','Fresh produce','3 pieces',89,null,'FARM PICK','https://images.unsplash.com/photo-1563565375-f3fdfdbefa83?auto=format&fit=crop&w=700&q=82',25,15),
('Brown onions','Fresh produce','1 kg',39,null,'EVERYDAY PICK','https://images.unsplash.com/photo-1508747703725-719777637510?auto=format&fit=crop&w=700&q=82',60,16),
('Avocado oil','Pantry','250 ml',349,399,'SAVE 12%','https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?auto=format&fit=crop&w=700&q=82',15,17),
('Rolled oats','Pantry','500 g',119,null,'PANTRY HERO','https://images.unsplash.com/photo-1517673132405-a56a62b18caf?auto=format&fit=crop&w=700&q=82',34,18),
('Basmati rice','Pantry','1 kg',139,null,'EVERYDAY PICK','https://images.unsplash.com/photo-1586201375761-83865001e31c?auto=format&fit=crop&w=700&q=82',42,19),
('Dark chocolate','Snacks','100 g',99,119,'SAVE 17%','https://images.unsplash.com/photo-1548907040-4d42e3f86b1d?auto=format&fit=crop&w=700&q=82',30,20),
('Masala trail mix','Snacks','180 g',159,null,'A LITTLE TREAT','https://images.unsplash.com/photo-1536591375668-95c0f45c3f6a?auto=format&fit=crop&w=700&q=82',18,21),
('Ground coffee','Pantry','250 g',289,null,'ROASTED FRESH','https://images.unsplash.com/photo-1559056199-641a0ac8b55e?auto=format&fit=crop&w=700&q=82',17,22),
('Dishwashing liquid','Home care','500 ml',89,null,'HOME ESSENTIAL','https://images.unsplash.com/photo-1585421514738-01798e348b17?auto=format&fit=crop&w=700&q=82',20,23),
('Cotton kitchen towels','Home care','2 pieces',149,null,'HOME ESSENTIAL','https://images.unsplash.com/photo-1600210492486-724fe5c67fb0?auto=format&fit=crop&w=700&q=82',12,24)
on conflict do nothing;
