-- =====================================================================
-- The Frame Story — "Quantity left" feature
-- Run ONCE in Supabase: SQL Editor → New query → paste all → Run
-- Safe to run on the existing database (keeps all products and orders).
-- =====================================================================

alter table public.products
  add column if not exists show_stock boolean not null default false,
  add column if not exists stock int check (stock >= 0);

-- Same as before, plus: when a product shows its quantity left, the order
-- can't exceed what's left and the stock goes down by the ordered quantity.
create or replace function public.create_order(
  p_product_id uuid,
  p_size text,
  p_quantity int,
  p_customer_name text,
  p_phone text,
  p_address text,
  p_pincode text,
  p_notes text,
  p_photo_paths text[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_product public.products%rowtype;
  v_price numeric(10,2);
  v_size jsonb;
  v_paths text[] := coalesce(p_photo_paths, '{}');
  v_no bigint;
begin
  -- "for update" locks the row so two customers can't buy the last piece at once
  select * into v_product from public.products where id = p_product_id and is_active for update;
  if not found then
    raise exception 'This product is not available right now.';
  end if;

  if length(trim(coalesce(p_customer_name, ''))) < 2 then
    raise exception 'Please enter your name.';
  end if;
  if regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g') !~ '^[0-9]{10,13}$' then
    raise exception 'Please enter a valid phone number.';
  end if;
  if length(trim(coalesce(p_address, ''))) < 10 then
    raise exception 'Please enter your full address.';
  end if;
  if coalesce(p_quantity, 0) not between 1 and 50 then
    raise exception 'Quantity must be between 1 and 50.';
  end if;
  if v_product.show_stock then
    if coalesce(v_product.stock, 0) = 0 then
      raise exception 'Sorry, this item is sold out.';
    end if;
    if p_quantity > v_product.stock then
      raise exception 'Only % left in stock.', v_product.stock;
    end if;
  end if;
  if cardinality(v_paths) > v_product.max_photos then
    raise exception 'You can upload up to % photos for this product.', v_product.max_photos;
  end if;
  if exists (select 1 from unnest(v_paths) p where p !~ '^[0-9a-f-]{36}/[A-Za-z0-9._-]+$') then
    raise exception 'Invalid photo upload.';
  end if;

  v_price := v_product.price;
  if jsonb_array_length(v_product.sizes) > 0 then
    select s into v_size
    from jsonb_array_elements(v_product.sizes) s
    where s->>'label' = p_size
    limit 1;
    if v_size is null then
      raise exception 'Please choose a size.';
    end if;
    v_price := nullif(v_size->>'price', '')::numeric;
  end if;

  insert into public.orders (
    product_id, product_title, size_label, unit_price, quantity, total,
    customer_name, phone, address, pincode, notes, photo_paths
  ) values (
    v_product.id, v_product.title, nullif(p_size, ''), v_price, p_quantity, v_price * p_quantity,
    trim(p_customer_name), trim(p_phone), trim(p_address), nullif(trim(p_pincode), ''),
    nullif(left(trim(p_notes), 1000), ''), v_paths
  )
  returning order_no into v_no;

  if v_product.show_stock then
    update public.products set stock = stock - p_quantity where id = v_product.id;
  end if;

  return 'FS-' || v_no;
end;
$$;
