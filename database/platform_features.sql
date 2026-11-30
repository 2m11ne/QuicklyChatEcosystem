-- Apply after platform_hardening.sql. This migration is additive and re-runnable.

ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS dietary_tags text[] NOT NULL DEFAULT ARRAY[]::text[],
  ADD COLUMN IF NOT EXISTS allergens text[] NOT NULL DEFAULT ARRAY[]::text[];

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS estimated_prep_minutes integer
    CHECK (estimated_prep_minutes IS NULL OR estimated_prep_minutes BETWEEN 5 AND 240);

CREATE TABLE IF NOT EXISTS public.customer_addresses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  label text NOT NULL CHECK (char_length(trim(label)) BETWEEN 1 AND 40),
  address text NOT NULL CHECK (char_length(trim(address)) BETWEEN 1 AND 250),
  latitude double precision NOT NULL CHECK (latitude BETWEEN -90 AND 90),
  longitude double precision NOT NULL CHECK (longitude BETWEEN -180 AND 180),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.customer_favorites (
  customer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (customer_id, product_id)
);

CREATE TABLE IF NOT EXISTS public.support_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  subject text NOT NULL CHECK (char_length(trim(subject)) BETWEEN 3 AND 100),
  message text NOT NULL CHECK (char_length(trim(message)) BETWEEN 5 AND 2000),
  status text NOT NULL DEFAULT 'open'
    CHECK (status IN ('open', 'in_progress', 'resolved')),
  admin_response text CHECK (admin_response IS NULL OR char_length(admin_response) <= 2000),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.get_customer_order_driver_location(p_order_id uuid)
RETURNS TABLE (
  latitude double precision,
  longitude double precision,
  updated_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT
    ST_Y(location_row.location::geometry),
    ST_X(location_row.location::geometry),
    location_row.updated_at
  FROM public.orders order_row
  JOIN public.driver_locations location_row
    ON location_row.driver_id = order_row.driver_id
  WHERE auth.uid() IS NOT NULL
    AND public.has_platform_role('customer'::public.user_role)
    AND order_row.id = p_order_id
    AND order_row.customer_id = auth.uid()
    AND order_row.status = 'picked_up'
    AND location_row.updated_at > now() - interval '2 minutes';
$$;

REVOKE ALL ON FUNCTION public.get_customer_order_driver_location(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_order_driver_location(uuid) TO authenticated;

ALTER TABLE public.customer_addresses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_favorites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_tickets ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.customer_addresses TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.customer_favorites TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.support_tickets TO authenticated;

DROP POLICY IF EXISTS "customer_addresses_select_own" ON public.customer_addresses;
CREATE POLICY "customer_addresses_select_own" ON public.customer_addresses
FOR SELECT TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "customer_addresses_insert_own" ON public.customer_addresses;
CREATE POLICY "customer_addresses_insert_own" ON public.customer_addresses
FOR INSERT TO authenticated
WITH CHECK (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "customer_addresses_update_own" ON public.customer_addresses;
CREATE POLICY "customer_addresses_update_own" ON public.customer_addresses
FOR UPDATE TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
)
WITH CHECK (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "customer_addresses_delete_own" ON public.customer_addresses;
CREATE POLICY "customer_addresses_delete_own" ON public.customer_addresses
FOR DELETE TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "customer_favorites_select_own" ON public.customer_favorites;
CREATE POLICY "customer_favorites_select_own" ON public.customer_favorites
FOR SELECT TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "customer_favorites_insert_own" ON public.customer_favorites;
CREATE POLICY "customer_favorites_insert_own" ON public.customer_favorites
FOR INSERT TO authenticated
WITH CHECK (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
  AND EXISTS (
    SELECT 1
    FROM public.products product
    JOIN public.restaurants restaurant ON restaurant.id = product.restaurant_id
    WHERE product.id = product_id
      AND product.is_available
      AND restaurant.status = 'approved'
  )
);

DROP POLICY IF EXISTS "customer_favorites_delete_own" ON public.customer_favorites;
CREATE POLICY "customer_favorites_delete_own" ON public.customer_favorites
FOR DELETE TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "support_tickets_select_customer_or_admin" ON public.support_tickets;
CREATE POLICY "support_tickets_select_customer_or_admin" ON public.support_tickets
FOR SELECT TO authenticated
USING (customer_id = auth.uid() OR public.is_platform_admin());

DROP POLICY IF EXISTS "support_tickets_insert_order_customer" ON public.support_tickets;
CREATE POLICY "support_tickets_insert_order_customer" ON public.support_tickets
FOR INSERT TO authenticated
WITH CHECK (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
  AND status = 'open'
  AND admin_response IS NULL
  AND EXISTS (
    SELECT 1 FROM public.orders order_row
    WHERE order_row.id = order_id
      AND order_row.customer_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "support_tickets_update_admin" ON public.support_tickets;
CREATE POLICY "support_tickets_update_admin" ON public.support_tickets
FOR UPDATE TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());

CREATE OR REPLACE FUNCTION public.set_support_ticket_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_support_ticket_updated_at ON public.support_tickets;
CREATE TRIGGER set_support_ticket_updated_at
BEFORE UPDATE ON public.support_tickets
FOR EACH ROW EXECUTE FUNCTION public.set_support_ticket_updated_at();

CREATE INDEX IF NOT EXISTS customer_addresses_customer_created_idx
  ON public.customer_addresses (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS customer_favorites_customer_created_idx
  ON public.customer_favorites (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS support_tickets_status_created_idx
  ON public.support_tickets (status, created_at DESC);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.support_tickets;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
  END IF;
END;
$$;
