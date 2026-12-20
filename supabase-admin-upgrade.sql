-- Big Bazaar admin upgrades. Run once in Supabase SQL Editor after supabase-schema.sql.
alter table public.products add column if not exists sku text;
alter table public.products add column if not exists low_stock_threshold integer not null default 5 check (low_stock_threshold >= 0);
create unique index if not exists products_sku_unique on public.products(sku) where sku is not null and sku <> '';
create table if not exists public.stock_movements (
 id uuid primary key default gen_random_uuid(), product_id uuid references public.products(id) on delete set null,
 product_name text not null, quantity_change integer not null, quantity_before integer not null, quantity_after integer not null,
 reason text not null, actor_id uuid references auth.users(id) on delete set null, created_at timestamptz not null default now()
);
alter table public.stock_movements enable row level security;
grant select on public.stock_movements to authenticated;
drop policy if exists "admin reads stock movements" on public.stock_movements;
create policy "admin reads stock movements" on public.stock_movements for select to authenticated using(public.is_admin());
create or replace function public.record_stock_movement() returns trigger language plpgsql security definer set search_path=public as $$
declare v_before integer; v_reason text;
begin
  v_before:=case when tg_op='INSERT' then 0 else old.stock end;
  if tg_op='UPDATE' and old.stock is not distinct from new.stock then return new; end if;
  v_reason:=coalesce(nullif(current_setting('app.stock_reason',true),''),case when tg_op='INSERT' then 'initial stock' when auth.uid() is null then 'customer order' else 'admin stock adjustment' end);
  insert into public.stock_movements(product_id,product_name,quantity_change,quantity_before,quantity_after,reason,actor_id)
  values(new.id,new.name,new.stock-v_before,v_before,new.stock,v_reason,auth.uid());
  return new;
end; $$;
drop trigger if exists products_stock_movement on public.products;
create trigger products_stock_movement after insert or update on public.products for each row execute function public.record_stock_movement();
insert into public.stock_movements(product_id,product_name,quantity_change,quantity_before,quantity_after,reason,actor_id)
select p.id,p.name,p.stock,0,p.stock,'opening balance',null from public.products p where p.stock>0 and not exists(select 1 from public.stock_movements m where m.product_id=p.id and m.reason='opening balance');
-- Replace broad product admin policy with granular policies, including a database-side zero-stock delete guard.
drop policy if exists "admin manages catalog" on public.products;
drop policy if exists "admins insert products" on public.products;
drop policy if exists "admins update products" on public.products;
drop policy if exists "admins delete zero-stock products" on public.products;
create policy "admins insert products" on public.products for insert to authenticated with check(public.is_admin());
create policy "admins update products" on public.products for update to authenticated using(public.is_admin()) with check(public.is_admin());
create policy "admins delete zero-stock products" on public.products for delete to authenticated using(public.is_admin() and stock=0);
-- Order status changes go through a function so cancellation returns stock exactly once.
drop policy if exists "admin updates orders" on public.orders;
revoke update on public.orders from authenticated;
create or replace function public.update_order_status(p_order_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_order public.orders%rowtype; v_item record;
begin
 if not public.is_admin() then raise exception 'Admin access required.'; end if;
 if p_status not in ('received','confirmed','packing','out_for_delivery','delivered','cancelled') then raise exception 'Invalid order status.'; end if;
 select * into v_order from public.orders where id=p_order_id for update;
 if not found then raise exception 'Order not found.'; end if;
 if v_order.status='cancelled' and p_status<>'cancelled' then raise exception 'Cancelled orders cannot be reopened.'; end if;
 if v_order.status='delivered' and p_status='cancelled' then raise exception 'Delivered orders cannot be cancelled; use a return workflow.'; end if;
 if p_status='cancelled' and v_order.status<>'cancelled' then
   perform set_config('app.stock_reason','cancelled order returned to stock',true);
   for v_item in select product_id,quantity from public.order_items where order_id=v_order.id and product_id is not null loop
     update public.products set stock=stock+v_item.quantity,updated_at=now() where id=v_item.product_id;
   end loop;
 end if;
 update public.orders set status=p_status where id=v_order.id;
 return jsonb_build_object('order_id',v_order.id,'status',p_status);
end; $$;
revoke all on function public.update_order_status(uuid,text) from public;
grant execute on function public.update_order_status(uuid,text) to authenticated;
