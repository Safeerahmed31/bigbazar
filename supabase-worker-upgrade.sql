-- Worker access and order workflow. Run after the schema, admin, and customer upgrades.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (role in ('customer','worker','admin'));
alter table public.orders add column if not exists inventory_checked_by uuid references auth.users(id) on delete set null;
alter table public.orders add column if not exists inventory_checked_at timestamptz;

create or replace function public.is_worker() returns boolean
language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.profiles where id=auth.uid() and role='worker');
$$;

drop policy if exists "workers read orders" on public.orders;
create policy "workers read orders" on public.orders for select to authenticated using(public.is_worker() and status in ('received','confirmed','packing','out_for_delivery'));
drop policy if exists "workers read order items" on public.order_items;
create policy "workers read order items" on public.order_items for select to authenticated using(exists(select 1 from public.orders o where o.id=order_id and public.is_worker() and o.status in ('received','confirmed','packing','out_for_delivery')));
grant select on public.orders,public.order_items to authenticated;
drop policy if exists "workers read inventory" on public.products;
create policy "workers read inventory" on public.products for select to authenticated using(public.is_worker());
grant select on public.products to authenticated;
drop policy if exists "admin updates orders" on public.orders;
revoke update on public.orders from authenticated;

create or replace function public.admin_set_worker_access(p_profile_id uuid,p_enable boolean)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_admin() then raise exception 'Admin access required.'; end if;
 if p_profile_id=auth.uid() then raise exception 'You cannot change your own admin access.'; end if;
 update public.profiles set role=case when p_enable then 'worker' else 'customer' end
 where id=p_profile_id and role in ('customer','worker');
 if not found then raise exception 'Customer account not found or cannot be changed.'; end if;
end; $$;
revoke all on function public.admin_set_worker_access(uuid,boolean) from public;
grant execute on function public.admin_set_worker_access(uuid,boolean) to authenticated;

create or replace function public.worker_update_order_status(p_order_id uuid,p_status text,p_inventory_checked boolean default false)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_order public.orders%rowtype; v_allowed boolean:=false;
begin
 if not public.is_worker() then raise exception 'Worker access required.'; end if;
 select * into v_order from public.orders where id=p_order_id for update;
 if not found then raise exception 'Order not found.'; end if;
 if v_order.status='received' and p_status='confirmed' then
   if not coalesce(p_inventory_checked,false) then raise exception 'Confirm that you checked the order items against available inventory.'; end if;
   v_allowed:=true;
 elsif (v_order.status='confirmed' and p_status='packing')
    or (v_order.status='packing' and p_status='out_for_delivery')
    or (v_order.status='out_for_delivery' and p_status='delivered') then
   v_allowed:=true;
 end if;
 if not v_allowed then raise exception 'This order cannot move from % to %.',v_order.status,p_status; end if;
 update public.orders set status=p_status,
   inventory_checked_by=case when p_status='confirmed' then auth.uid() else inventory_checked_by end,
   inventory_checked_at=case when p_status='confirmed' then now() else inventory_checked_at end
 where id=p_order_id;
 return jsonb_build_object('order_id',p_order_id,'status',p_status);
end; $$;
revoke all on function public.worker_update_order_status(uuid,text,boolean) from public;
grant execute on function public.worker_update_order_status(uuid,text,boolean) to authenticated;

-- Enable live order status updates for admin and worker dashboards.
do $$
begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime')
    and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='orders') then
   alter publication supabase_realtime add table public.orders;
 end if;
end; $$;

-- Staff accounts cannot use the customer checkout flow.
create or replace function public.block_worker_customer_orders() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is not null and not public.is_customer() then raise exception 'Staff accounts cannot place customer orders.'; end if;
 return new;
end; $$;
drop trigger if exists block_worker_customer_orders on public.orders;
create trigger block_worker_customer_orders before insert on public.orders
for each row execute function public.block_worker_customer_orders();
