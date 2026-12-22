--
-- PostgreSQL database dump
--

\restrict VVvC9qOjKOeilLF81CJarLTzelkpRwlaTt9f61wyrQS2DCgr24nf3LgQv9VINQT

-- Dumped from database version 16.15 (Ubuntu 16.15-0ubuntu0.24.04.1)
-- Dumped by pg_dump version 16.15 (Ubuntu 16.15-0ubuntu0.24.04.1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: auth; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA auth;


--
-- Name: private; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA private;


--
-- Name: uid(); Type: FUNCTION; Schema: auth; Owner: -
--

CREATE FUNCTION auth.uid() RETURNS uuid
    LANGUAGE sql
    AS $$ select nullif(current_setting('test.uid',true),'')::uuid $$;


--
-- Name: assert_cart_min_orders(uuid); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.assert_cart_min_orders(p_cart_id uuid) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
declare
  r record;
begin
  for r in
    select p.name, p.min_order_qty, sum(ci.quantity)::integer qty
    from public.cart_items ci join public.products p on p.id = ci.product_id
    where ci.cart_id = p_cart_id
    group by p.id, p.name, p.min_order_qty
    having sum(ci.quantity) < p.min_order_qty
  loop
    raise exception 'min_order_not_reached'
      using hint = r.name || ' : minimum ' || r.min_order_qty || ', vous en avez ' || r.qty || '.';
  end loop;
end;
$$;


--
-- Name: assert_product_owner(uuid); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.assert_product_owner(p_product_id uuid) RETURNS void
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
begin
  if not exists (select 1 from public.products p join public.shops s on s.id = p.shop_id
                 where p.id = p_product_id and s.seller_id = private.owned_seller_id((select auth.uid()))) then
    raise exception 'product_not_owned';
  end if;
end;
$$;


--
-- Name: owned_seller_id(uuid); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.owned_seller_id(u uuid) RETURNS uuid
    LANGUAGE sql
    AS $$ select id from public.sellers where user_id=u $$;


--
-- Name: require_active_account(); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.require_active_account() RETURNS void
    LANGUAGE sql
    AS $$select$$;


--
-- Name: require_recent_code(); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.require_recent_code() RETURNS void
    LANGUAGE plpgsql
    AS $$ begin if coalesce(current_setting('test.code',true),'')<>'ok' then raise exception 'personal_code_required'; end if; end $$;


--
-- Name: tier_discount_for(uuid, integer); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.tier_discount_for(p_product_id uuid, p_qty integer) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
  select coalesce((select t.discount_percent from public.product_price_tiers t
                   where t.product_id = p_product_id and t.min_qty <= p_qty
                   order by t.min_qty desc limit 1), 0);
$$;


--
-- Name: tiered_unit_price(uuid, numeric, uuid); Type: FUNCTION; Schema: private; Owner: -
--

CREATE FUNCTION private.tiered_unit_price(p_product_id uuid, p_base numeric, p_cart_id uuid) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
  select round(p_base * (1 - private.tier_discount_for(p_product_id,
           (select coalesce(sum(ci.quantity),0)::integer from public.cart_items ci
            where ci.cart_id = p_cart_id and ci.product_id = p_product_id)) / 100), 0);
$$;


--
-- Name: add_to_cart(uuid, integer, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.add_to_cart(p_product_id uuid, p_quantity integer, p_variant_id uuid) RETURNS uuid
    LANGUAGE plpgsql
    AS $$
declare c uuid; begin select id into c from public.carts where customer_id=auth.uid() and status='ACTIVE'; if c is null then insert into public.carts(customer_id) values(auth.uid()) returning id into c; end if;
insert into public.cart_items(cart_id,product_id,variant_id,quantity) values(c,p_product_id,p_variant_id,p_quantity); return c; end $$;


--
-- Name: add_variants_to_cart(uuid, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.add_variants_to_cart(p_product_id uuid, p_items jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
declare
  v_item jsonb;
  v_total integer := 0;
  v_in_cart integer;
  v_min integer;
  v_lines integer := 0;
begin
  perform private.require_active_account();
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'items_required';
  end if;
  if jsonb_array_length(p_items) > 50 then raise exception 'too_many_items'; end if;

  select min_order_qty into v_min from public.products where id = p_product_id;
  if v_min is null then raise exception 'product_unavailable'; end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    if coalesce((v_item->>'quantity')::integer, 0) > 0 then
      v_total := v_total + (v_item->>'quantity')::integer;
    end if;
  end loop;

  select coalesce(sum(ci.quantity),0)::integer into v_in_cart
  from public.cart_items ci join public.carts c on c.id = ci.cart_id
  where c.customer_id = (select auth.uid()) and c.status = 'ACTIVE' and ci.product_id = p_product_id;

  if v_total + v_in_cart < v_min then
    raise exception 'min_order_not_reached'
      using hint = 'Minimum ' || v_min || ' pour ce produit.';
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    if coalesce((v_item->>'quantity')::integer, 0) > 0 then
      perform public.add_to_cart(p_product_id, (v_item->>'quantity')::integer,
                                 nullif(v_item->>'variant_id','')::uuid);
      v_lines := v_lines + 1;
    end if;
  end loop;
  return v_lines;
end;
$$;


--
-- Name: err(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.err(s text) RETURNS text
    LANGUAGE plpgsql
    AS $$ begin execute s; return 'ok'; exception when others then return sqlerrm || coalesce(' / '||nullif(pg_catalog.current_setting('test.x',true),''),''); end $$;


--
-- Name: product_buy_options(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.product_buy_options(p_product_id uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
  select case when p.id is null then null else jsonb_build_object(
    'min_order_qty', p.min_order_qty,
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('min_qty', t.min_qty,
                               'discount_percent', t.discount_percent) order by t.min_qty)
                       from public.product_price_tiers t where t.product_id = p.id), '[]'::jsonb),
    'variants', coalesce((select jsonb_agg(jsonb_build_object(
                    'id', v.id, 'name', v.name, 'price', coalesce(v.price, p.price),
                    'image_path', pi.storage_path,
                    'available', greatest(0, coalesce(vi.quantity - vi.reserved_quantity, 0)))
                    order by v.sort_order, v.created_at)
                  from public.product_variants v
                  left join public.product_images pi on pi.id = v.image_id
                  left join public.product_variant_inventory vi on vi.variant_id = v.id
                  where v.product_id = p.id and v.active), '[]'::jsonb))
  end
  from public.products p
  join public.shops s on s.id = p.shop_id
  where p.id = p_product_id
    and p.status = 'ACTIVE'
    and s.status = 'ACTIVE' and s.verification_status = 'VERIFIED';
$$;


--
-- Name: seller_product_variants(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.seller_product_variants(p_product_id uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  return jsonb_build_object(
    'min_order_qty', (select min_order_qty from public.products where id = p_product_id),
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('min_qty', min_qty,
                       'discount_percent', discount_percent) order by min_qty)
                       from public.product_price_tiers where product_id = p_product_id), '[]'::jsonb),
    'images', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path) order by sort_order)
                        from public.product_images where product_id = p_product_id), '[]'::jsonb),
    'variants', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', v.id, 'name', v.name, 'price', v.price, 'image_id', v.image_id,
                  'sort_order', v.sort_order, 'active', v.active,
                  'stock', vi.quantity, 'reserved', vi.reserved_quantity) order by v.sort_order, v.created_at)
                  from public.product_variants v
                  left join public.product_variant_inventory vi on vi.variant_id = v.id
                  where v.product_id = p_product_id), '[]'::jsonb));
end;
$$;


--
-- Name: seller_save_variant(uuid, uuid, text, numeric, uuid, integer, boolean, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.seller_save_variant(p_product_id uuid, p_variant_id uuid, p_name text, p_price numeric, p_image_id uuid DEFAULT NULL::uuid, p_sort_order integer DEFAULT 0, p_active boolean DEFAULT true, p_initial_stock integer DEFAULT 0) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
declare
  v_id uuid := p_variant_id;
  v_old_price numeric;
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  if length(trim(coalesce(p_name,''))) < 1 or length(p_name) > 120 then raise exception 'variant_name_invalid'; end if;
  if p_price is not null and p_price < 0 then raise exception 'price_invalid'; end if;
  if p_image_id is not null and not exists (select 1 from public.product_images
                                            where id = p_image_id and product_id = p_product_id) then
    raise exception 'image_not_of_product';
  end if;

  if v_id is null then
    insert into public.product_variants(product_id, name, price, image_id, sort_order, active)
    values (p_product_id, trim(p_name), p_price, p_image_id, coalesce(p_sort_order,0), coalesce(p_active,true))
    returning id into v_id;
    insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity)
    values (v_id, p_product_id, greatest(coalesce(p_initial_stock,0),0), 0)
    on conflict do nothing;
  else
    select price into v_old_price from public.product_variants
    where id = v_id and product_id = p_product_id for update;
    if not found then raise exception 'invalid_variant'; end if;
    -- Un changement de prix exige le code personnel, comme pour le produit.
    if p_price is distinct from v_old_price then
      perform private.require_recent_code();
    end if;
    update public.product_variants
       set name = trim(p_name), price = p_price, image_id = p_image_id,
           sort_order = coalesce(p_sort_order,0), active = coalesce(p_active,true)
     where id = v_id;
  end if;
  return v_id;
end;
$$;


--
-- Name: seller_set_sales_rules(uuid, integer, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.seller_set_sales_rules(p_product_id uuid, p_min_order_qty integer, p_tiers jsonb DEFAULT '[]'::jsonb) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
declare
  v_tier jsonb;
  v_old jsonb;
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  if p_min_order_qty is null or p_min_order_qty < 1 or p_min_order_qty > 10000 then
    raise exception 'min_order_invalid';
  end if;
  if p_tiers is null or jsonb_typeof(p_tiers) <> 'array' or jsonb_array_length(p_tiers) > 6 then
    raise exception 'tiers_invalid';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('min_qty', min_qty, 'discount_percent', discount_percent)
                            order by min_qty), '[]'::jsonb)
    into v_old from public.product_price_tiers where product_id = p_product_id;
  -- Les paliers sont des prix : code personnel exigé s'ils changent.
  if (select coalesce(jsonb_agg(jsonb_build_object('min_qty', (t->>'min_qty')::integer,
                     'discount_percent', (t->>'discount_percent')::numeric(5,2))
                     order by (t->>'min_qty')::integer), '[]'::jsonb)
      from jsonb_array_elements(p_tiers) t) is distinct from v_old then
    perform private.require_recent_code();
  end if;

  update public.products set min_order_qty = p_min_order_qty, updated_at = now() where id = p_product_id;
  delete from public.product_price_tiers where product_id = p_product_id;
  for v_tier in select value from jsonb_array_elements(p_tiers) loop
    insert into public.product_price_tiers(product_id, min_qty, discount_percent)
    values (p_product_id, (v_tier->>'min_qty')::integer, (v_tier->>'discount_percent')::numeric);
  end loop;
end;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: cart_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cart_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    cart_id uuid,
    product_id uuid,
    variant_id uuid,
    quantity integer
);


--
-- Name: carts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.carts (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    customer_id uuid,
    status text DEFAULT 'ACTIVE'::text
);


--
-- Name: product_images; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product_images (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    product_id uuid,
    storage_path text,
    sort_order integer DEFAULT 0
);


--
-- Name: product_price_tiers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product_price_tiers (
    product_id uuid NOT NULL,
    min_qty integer NOT NULL,
    discount_percent numeric(5,2) NOT NULL,
    CONSTRAINT product_price_tiers_discount_percent_check CHECK (((discount_percent > (0)::numeric) AND (discount_percent <= (90)::numeric))),
    CONSTRAINT product_price_tiers_min_qty_check CHECK (((min_qty >= 2) AND (min_qty <= 100000)))
);


--
-- Name: product_variant_inventory; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product_variant_inventory (
    variant_id uuid NOT NULL,
    product_id uuid,
    quantity integer,
    reserved_quantity integer DEFAULT 0
);


--
-- Name: product_variants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product_variants (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    product_id uuid,
    name text,
    sku text,
    price numeric,
    attributes jsonb DEFAULT '{}'::jsonb,
    created_at timestamp with time zone DEFAULT now(),
    image_id uuid,
    sort_order integer DEFAULT 0 NOT NULL,
    active boolean DEFAULT true NOT NULL
);


--
-- Name: products; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.products (
    id uuid NOT NULL,
    shop_id uuid,
    name text,
    price numeric,
    status text DEFAULT 'ACTIVE'::text,
    updated_at timestamp with time zone,
    min_order_qty integer DEFAULT 1 NOT NULL,
    CONSTRAINT products_min_order_qty_valid CHECK (((min_order_qty >= 1) AND (min_order_qty <= 10000)))
);


--
-- Name: sellers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sellers (
    id uuid NOT NULL,
    user_id uuid
);


--
-- Name: shops; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.shops (
    id uuid NOT NULL,
    seller_id uuid,
    status text DEFAULT 'ACTIVE'::text,
    verification_status text DEFAULT 'VERIFIED'::text
);


--
-- Data for Name: cart_items; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.cart_items (id, cart_id, product_id, variant_id, quantity) FROM stdin;
0e47d14f-6f51-4bc8-9aa9-b031a799746b	5fb74796-f545-4b05-845c-800b3d64539b	71000000-0000-0000-0000-000000000001	3a38dd83-f5ea-4ab2-835b-ed365423f840	4
9bcac62d-830e-494d-924a-f5f321d1ab81	5fb74796-f545-4b05-845c-800b3d64539b	71000000-0000-0000-0000-000000000001	f5281a5c-b698-4c5a-9013-768d8e45936c	8
\.


--
-- Data for Name: carts; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.carts (id, customer_id, status) FROM stdin;
5fb74796-f545-4b05-845c-800b3d64539b	b1000000-0000-0000-0000-00000000000b	ACTIVE
\.


--
-- Data for Name: product_images; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.product_images (id, product_id, storage_path, sort_order) FROM stdin;
1a000000-0000-0000-0000-000000000001	71000000-0000-0000-0000-000000000001	products/71000000-0000-0000-0000-000000000001/a.jpg	0
\.


--
-- Data for Name: product_price_tiers; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.product_price_tiers (product_id, min_qty, discount_percent) FROM stdin;
71000000-0000-0000-0000-000000000001	10	5.00
71000000-0000-0000-0000-000000000001	50	10.00
\.


--
-- Data for Name: product_variant_inventory; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.product_variant_inventory (variant_id, product_id, quantity, reserved_quantity) FROM stdin;
f5281a5c-b698-4c5a-9013-768d8e45936c	71000000-0000-0000-0000-000000000001	2670	0
3a38dd83-f5ea-4ab2-835b-ed365423f840	71000000-0000-0000-0000-000000000001	100	0
\.


--
-- Data for Name: product_variants; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.product_variants (id, product_id, name, sku, price, attributes, created_at, image_id, sort_order, active) FROM stdin;
f5281a5c-b698-4c5a-9013-768d8e45936c	71000000-0000-0000-0000-000000000001	Samyang original	\N	330	{}	2026-12-02 22:14:55.462603+00	1a000000-0000-0000-0000-000000000001	1	t
3a38dd83-f5ea-4ab2-835b-ed365423f840	71000000-0000-0000-0000-000000000001	Shin ramen	\N	\N	{}	2026-12-02 22:14:55.467682+00	\N	2	t
\.


--
-- Data for Name: products; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.products (id, shop_id, name, price, status, updated_at, min_order_qty) FROM stdin;
71000000-0000-0000-0000-000000000001	61000000-0000-0000-0000-000000000006	Nouilles	330	ACTIVE	2026-12-02 22:14:55.47284+00	20
\.


--
-- Data for Name: sellers; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.sellers (id, user_id) FROM stdin;
51000000-0000-0000-0000-000000000005	a1000000-0000-0000-0000-00000000000a
\.


--
-- Data for Name: shops; Type: TABLE DATA; Schema: public; Owner: -
--

COPY public.shops (id, seller_id, status, verification_status) FROM stdin;
61000000-0000-0000-0000-000000000006	51000000-0000-0000-0000-000000000005	ACTIVE	VERIFIED
\.


--
-- Name: cart_items cart_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cart_items
    ADD CONSTRAINT cart_items_pkey PRIMARY KEY (id);


--
-- Name: carts carts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.carts
    ADD CONSTRAINT carts_pkey PRIMARY KEY (id);


--
-- Name: product_images product_images_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_images
    ADD CONSTRAINT product_images_pkey PRIMARY KEY (id);


--
-- Name: product_price_tiers product_price_tiers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_price_tiers
    ADD CONSTRAINT product_price_tiers_pkey PRIMARY KEY (product_id, min_qty);


--
-- Name: product_variant_inventory product_variant_inventory_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_variant_inventory
    ADD CONSTRAINT product_variant_inventory_pkey PRIMARY KEY (variant_id);


--
-- Name: product_variants product_variants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_variants
    ADD CONSTRAINT product_variants_pkey PRIMARY KEY (id);


--
-- Name: products products_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.products
    ADD CONSTRAINT products_pkey PRIMARY KEY (id);


--
-- Name: sellers sellers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sellers
    ADD CONSTRAINT sellers_pkey PRIMARY KEY (id);


--
-- Name: shops shops_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shops
    ADD CONSTRAINT shops_pkey PRIMARY KEY (id);


--
-- Name: product_variants_image_id_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX product_variants_image_id_idx ON public.product_variants USING btree (image_id);


--
-- Name: product_variants_product_sort_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX product_variants_product_sort_idx ON public.product_variants USING btree (product_id, sort_order);


--
-- Name: product_price_tiers product_price_tiers_product_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_price_tiers
    ADD CONSTRAINT product_price_tiers_product_id_fkey FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE CASCADE;


--
-- Name: product_variants product_variants_image_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_variants
    ADD CONSTRAINT product_variants_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.product_images(id) ON DELETE SET NULL;


--
-- Name: product_price_tiers; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.product_price_tiers ENABLE ROW LEVEL SECURITY;

--
-- Name: product_price_tiers product_price_tiers_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY product_price_tiers_read ON public.product_price_tiers FOR SELECT TO anon, authenticated USING (true);


--
-- PostgreSQL database dump complete
--

\unrestrict VVvC9qOjKOeilLF81CJarLTzelkpRwlaTt9f61wyrQS2DCgr24nf3LgQv9VINQT

