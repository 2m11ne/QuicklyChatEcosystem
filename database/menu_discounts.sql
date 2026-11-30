-- Apply after platform_hardening.sql.
-- Adds daily product discounts and safe aggregate customer ratings.

ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS discount_percent smallint,
  ADD COLUMN IF NOT EXISTS discount_starts_at timestamptz,
  ADD COLUMN IF NOT EXISTS discount_ends_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.products'::regclass
      AND conname = 'products_discount_fields_valid'
  ) THEN
    ALTER TABLE public.products
      ADD CONSTRAINT products_discount_fields_valid CHECK (
        (discount_percent IS NULL
          AND discount_starts_at IS NULL
          AND discount_ends_at IS NULL)
        OR
        (discount_percent BETWEEN 1 AND 90
          AND discount_starts_at IS NOT NULL
          AND discount_ends_at > discount_starts_at)
      );
  END IF;
END;
$$;

CREATE TABLE IF NOT EXISTS public.product_reviews (
  customer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (customer_id, product_id)
);

ALTER TABLE public.product_reviews ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.product_reviews TO authenticated;

DROP POLICY IF EXISTS "product_reviews_select_own" ON public.product_reviews;
CREATE POLICY "product_reviews_select_own" ON public.product_reviews
FOR SELECT TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

DROP POLICY IF EXISTS "product_reviews_insert_own" ON public.product_reviews;
CREATE POLICY "product_reviews_insert_own" ON public.product_reviews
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

DROP POLICY IF EXISTS "product_reviews_update_own" ON public.product_reviews;
CREATE POLICY "product_reviews_update_own" ON public.product_reviews
FOR UPDATE TO authenticated
USING (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
)
WITH CHECK (
  customer_id = auth.uid()
  AND public.has_platform_role('customer'::public.user_role)
);

CREATE INDEX IF NOT EXISTS product_reviews_product_idx
  ON public.product_reviews (product_id);

CREATE OR REPLACE FUNCTION public.set_product_review_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_product_review_updated_at ON public.product_reviews;
CREATE TRIGGER set_product_review_updated_at
BEFORE UPDATE ON public.product_reviews
FOR EACH ROW EXECUTE FUNCTION public.set_product_review_updated_at();

CREATE OR REPLACE FUNCTION public.get_product_rating_summaries(p_product_ids uuid[])
RETURNS TABLE (
  product_id uuid,
  average_rating numeric,
  review_count bigint,
  my_rating smallint
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    review.product_id,
    round(avg(review.rating)::numeric, 1),
    count(*)::bigint,
    max(review.rating) FILTER (WHERE review.customer_id = auth.uid())
  FROM public.product_reviews review
  JOIN public.products product ON product.id = review.product_id
  JOIN public.restaurants restaurant ON restaurant.id = product.restaurant_id
  WHERE review.product_id = ANY(coalesce(p_product_ids, ARRAY[]::uuid[]))
    AND product.is_available
    AND restaurant.status = 'approved'
  GROUP BY review.product_id;
$$;

REVOKE ALL ON FUNCTION public.get_product_rating_summaries(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_product_rating_summaries(uuid[]) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.place_order(
  p_restaurant_id uuid,
  p_items jsonb,
  p_delivery_address text,
  p_delivery_latitude double precision,
  p_delivery_longitude double precision
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  customer uuid := auth.uid();
  new_order_id uuid;
  fee numeric(10,2);
  total numeric(10,2);
BEGIN
  IF customer IS NULL OR NOT public.has_platform_role('customer'::public.user_role) THEN
    RAISE EXCEPTION 'A customer account is required to place an order';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Add at least one item to the order';
  END IF;
  IF NULLIF(trim(p_delivery_address), '') IS NULL THEN
    RAISE EXCEPTION 'A delivery address is required';
  END IF;
  IF p_delivery_latitude IS NULL OR p_delivery_longitude IS NULL
     OR p_delivery_latitude NOT BETWEEN -90 AND 90
     OR p_delivery_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'A valid delivery map location is required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.restaurants
    WHERE id = p_restaurant_id AND status = 'approved'
  ) THEN
    RAISE EXCEPTION 'This restaurant is not currently accepting orders';
  END IF;

  PERFORM product.id
  FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
  JOIN public.products product
    ON product.id = requested.product_id
   AND product.restaurant_id = p_restaurant_id
  ORDER BY product.id
  FOR SHARE OF product;

  IF EXISTS (
    SELECT 1
    FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
    WHERE requested.product_id IS NULL
       OR requested.quantity IS NULL
       OR requested.quantity < 1
       OR requested.quantity > 99
  ) THEN
    RAISE EXCEPTION 'Order items must have valid product ids and quantities';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
    LEFT JOIN public.products product
      ON product.id = requested.product_id
     AND product.restaurant_id = p_restaurant_id
     AND product.is_available
    WHERE product.id IS NULL
  ) THEN
    RAISE EXCEPTION 'An item is unavailable or does not belong to this restaurant';
  END IF;

  IF (
    SELECT count(*) <> count(DISTINCT requested.product_id)
    FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
  ) THEN
    RAISE EXCEPTION 'Each product may only appear once in the order';
  END IF;

  SELECT round(sum(
    CASE
      WHEN product.discount_percent IS NOT NULL
        AND product.discount_starts_at <= now()
        AND product.discount_ends_at > now()
      THEN round(product.price * (100 - product.discount_percent) / 100, 2)
      ELSE product.price
    END * requested.quantity
  ), 2)
  INTO total
  FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
  JOIN public.products product
    ON product.id = requested.product_id
   AND product.restaurant_id = p_restaurant_id;

  SELECT delivery_fee INTO fee
  FROM public.platform_settings
  WHERE id = true;
  fee := coalesce(fee, 2);

  INSERT INTO public.orders (
    customer_id, restaurant_id, status, total_amount, delivery_fee,
    delivery_address, delivery_location
  )
  VALUES (
    customer, p_restaurant_id, 'pending', total, fee,
    trim(p_delivery_address),
    ST_SetSRID(ST_MakePoint(p_delivery_longitude, p_delivery_latitude), 4326)::geography
  )
  RETURNING id INTO new_order_id;

  INSERT INTO public.order_items (order_id, product_id, product_name, quantity, unit_price)
  SELECT
    new_order_id,
    product.id,
    product.name,
    requested.quantity,
    CASE
      WHEN product.discount_percent IS NOT NULL
        AND product.discount_starts_at <= now()
        AND product.discount_ends_at > now()
      THEN round(product.price * (100 - product.discount_percent) / 100, 2)
      ELSE product.price
    END
  FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
  JOIN public.products product
    ON product.id = requested.product_id
   AND product.restaurant_id = p_restaurant_id;

  RETURN new_order_id;
END;
$$;