-- Apply after schema.sql in the Supabase SQL Editor.
-- Adds the security and transactional workflows used by all four apps.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS email text;
ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS product_name text;
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS image_credit text,
  ADD COLUMN IF NOT EXISTS image_source_url text,
  ADD COLUMN IF NOT EXISTS image_license text,
  ADD COLUMN IF NOT EXISTS image_license_url text;

CREATE OR REPLACE FUNCTION public.has_platform_role(required_role public.user_role)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND role = required_role
  );
$$;

CREATE OR REPLACE FUNCTION public.get_driver_available_orders()
RETURNS TABLE (
  order_id uuid,
  restaurant_name text,
  restaurant_address text,
  restaurant_latitude double precision,
  restaurant_longitude double precision,
  total_amount numeric,
  created_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT
    order_row.id,
    restaurant.name,
    restaurant.address,
    ST_Y(restaurant.location::geometry),
    ST_X(restaurant.location::geometry),
    order_row.total_amount,
    order_row.created_at
  FROM public.orders order_row
  JOIN public.restaurants restaurant ON restaurant.id = order_row.restaurant_id
  WHERE public.has_platform_role('driver'::public.user_role)
    AND order_row.status = 'ready_for_pickup'
    AND order_row.driver_id IS NULL
  ORDER BY order_row.created_at;
$$;

CREATE OR REPLACE FUNCTION public.get_driver_active_orders()
RETURNS TABLE (
  order_id uuid,
  status public.order_status,
  restaurant_name text,
  restaurant_address text,
  restaurant_latitude double precision,
  restaurant_longitude double precision,
  delivery_address text,
  delivery_latitude double precision,
  delivery_longitude double precision,
  total_amount numeric,
  created_at timestamptz,
  items jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT
    order_row.id,
    order_row.status,
    restaurant.name,
    restaurant.address,
    ST_Y(restaurant.location::geometry),
    ST_X(restaurant.location::geometry),
    order_row.delivery_address,
    ST_Y(order_row.delivery_location::geometry),
    ST_X(order_row.delivery_location::geometry),
    order_row.total_amount,
    order_row.created_at,
    coalesce(
      jsonb_agg(jsonb_build_object(
        'name', coalesce(item.product_name, product.name, 'Removed menu item'),
        'quantity', item.quantity
      )) FILTER (WHERE item.id IS NOT NULL),
      '[]'::jsonb
    )
  FROM public.orders order_row
  JOIN public.restaurants restaurant ON restaurant.id = order_row.restaurant_id
  LEFT JOIN public.order_items item ON item.order_id = order_row.id
  LEFT JOIN public.products product ON product.id = item.product_id
  WHERE public.has_platform_role('driver'::public.user_role)
    AND order_row.driver_id = auth.uid()
    AND order_row.status IN ('ready_for_pickup', 'picked_up')
  GROUP BY order_row.id, restaurant.id;
$$;

CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_platform_role('admin'::public.user_role);
$$;

CREATE OR REPLACE FUNCTION public.create_profile_for_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  requested_role public.user_role;
BEGIN
  requested_role := CASE
    WHEN NEW.raw_user_meta_data ->> 'role' = 'restaurant'
      THEN 'restaurant'::public.user_role
    ELSE 'customer'::public.user_role
  END;

  INSERT INTO public.profiles (id, role, full_name, email)
  VALUES (
    NEW.id,
    requested_role,
    NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''),
    NEW.email
  )
  ON CONFLICT (id) DO UPDATE
  SET role = EXCLUDED.role,
      full_name = coalesce(EXCLUDED.full_name, public.profiles.full_name),
      email = EXCLUDED.email;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created_profile ON auth.users;
CREATE TRIGGER on_auth_user_created_profile
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.create_profile_for_new_user();

INSERT INTO public.profiles (id)
SELECT id FROM auth.users
ON CONFLICT (id) DO NOTHING;

UPDATE public.profiles profile
SET email = auth_user.email
FROM auth.users auth_user
WHERE auth_user.id = profile.id
  AND profile.email IS DISTINCT FROM auth_user.email;

UPDATE public.order_items item
SET product_name = product.name
FROM public.products product
WHERE product.id = item.product_id
  AND item.product_name IS NULL;

CREATE OR REPLACE FUNCTION public.guard_profile_role_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role
     AND auth.uid() IS NOT NULL
     AND NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Only platform administrators can change account roles';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_profile_role_changes ON public.profiles;
CREATE TRIGGER guard_profile_role_changes
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.guard_profile_role_changes();

CREATE OR REPLACE FUNCTION public.guard_restaurant_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND NOT public.is_platform_admin()
     AND (
       NEW.owner_id IS DISTINCT FROM OLD.owner_id
       OR NEW.status IS DISTINCT FROM OLD.status
     ) THEN
    RAISE EXCEPTION 'Restaurant owner and approval status cannot be changed here';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_restaurant_changes ON public.restaurants;
CREATE TRIGGER guard_restaurant_changes
BEFORE UPDATE ON public.restaurants
FOR EACH ROW EXECUTE FUNCTION public.guard_restaurant_changes();

CREATE OR REPLACE FUNCTION public.guard_order_status_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  actor_role public.user_role;
  is_restaurant_owner boolean;
BEGIN
  IF public.is_platform_admin() OR auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT role INTO actor_role
  FROM public.profiles
  WHERE id = auth.uid();

  IF NEW.customer_id IS DISTINCT FROM OLD.customer_id
     OR NEW.restaurant_id IS DISTINCT FROM OLD.restaurant_id
     OR NEW.total_amount IS DISTINCT FROM OLD.total_amount
     OR NEW.delivery_fee IS DISTINCT FROM OLD.delivery_fee
     OR NEW.delivery_address IS DISTINCT FROM OLD.delivery_address
     OR NEW.delivery_location IS DISTINCT FROM OLD.delivery_location
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Order details cannot be changed after checkout';
  END IF;

  IF NEW.driver_id IS DISTINCT FROM OLD.driver_id
     AND NOT (
       actor_role = 'driver'
       AND OLD.driver_id IS NULL
       AND NEW.driver_id = auth.uid()
       AND OLD.status = 'ready_for_pickup'
       AND EXISTS (
         SELECT 1 FROM public.profiles
         WHERE id = auth.uid() AND is_online
       )
     ) THEN
    RAISE EXCEPTION 'Only the online driver accepting an order may claim it';
  END IF;

  IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.restaurants
    WHERE id = OLD.restaurant_id
      AND owner_id = auth.uid()
  ) INTO is_restaurant_owner;

  IF actor_role = 'restaurant' AND is_restaurant_owner THEN
    IF NOT (
      (OLD.status = 'pending' AND NEW.status IN ('accepted', 'cancelled'))
      OR (OLD.status = 'accepted' AND NEW.status = 'preparing')
      OR (OLD.status = 'preparing' AND NEW.status = 'ready_for_pickup')
    ) THEN
      RAISE EXCEPTION 'Invalid restaurant order status transition';
    END IF;
    RETURN NEW;
  END IF;

  IF actor_role = 'driver' AND OLD.driver_id = auth.uid() THEN
    IF NOT (
      (OLD.status = 'ready_for_pickup' AND NEW.status = 'picked_up')
      OR (OLD.status = 'picked_up' AND NEW.status = 'delivered')
    ) THEN
      RAISE EXCEPTION 'Invalid driver order status transition';
    END IF;
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'Not authorized to change this order';
END;
$$;

DROP TRIGGER IF EXISTS guard_order_status_changes ON public.orders;
CREATE TRIGGER guard_order_status_changes
BEFORE UPDATE ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.guard_order_status_changes();

CREATE OR REPLACE FUNCTION public.set_order_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS set_order_updated_at ON public.orders;
CREATE TRIGGER set_order_updated_at
BEFORE UPDATE ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.set_order_updated_at();

CREATE TABLE IF NOT EXISTS public.platform_settings (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  commission_percent numeric(5,2) NOT NULL DEFAULT 15
    CHECK (commission_percent >= 0 AND commission_percent <= 100),
  delivery_fee numeric(10,2) NOT NULL DEFAULT 2
    CHECK (delivery_fee >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.platform_settings (id)
VALUES (true)
ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.get_public_delivery_fee()
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce(
    (SELECT delivery_fee FROM public.platform_settings WHERE id = true),
    2
  );
$$;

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

  SELECT round(sum(product.price * requested.quantity), 2)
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
  SELECT new_order_id, product.id, product.name, requested.quantity, product.price
  FROM jsonb_to_recordset(p_items) AS requested(product_id uuid, quantity integer)
  JOIN public.products product
    ON product.id = requested.product_id
   AND product.restaurant_id = p_restaurant_id;

  RETURN new_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_ready_order(p_order_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  claimed_order_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_platform_role('driver'::public.user_role) THEN
    RAISE EXCEPTION 'An authenticated driver account is required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND is_online
  ) THEN
    RAISE EXCEPTION 'Go online before accepting a delivery';
  END IF;

  UPDATE public.orders
  SET driver_id = auth.uid()
  WHERE id = p_order_id
    AND status = 'ready_for_pickup'
    AND driver_id IS NULL
  RETURNING id INTO claimed_order_id;

  RETURN claimed_order_id IS NOT NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_driver_location(
  p_latitude double precision,
  p_longitude double precision
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_platform_role('driver'::public.user_role) THEN
    RAISE EXCEPTION 'An authenticated driver account is required';
  END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL
     OR p_latitude NOT BETWEEN -90 AND 90
     OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Invalid driver coordinates';
  END IF;

  INSERT INTO public.driver_locations (driver_id, location, updated_at)
  VALUES (
    auth.uid(),
    ST_SetSRID(ST_MakePoint(p_longitude, p_latitude), 4326)::geography,
    now()
  )
  ON CONFLICT (driver_id) DO UPDATE
  SET location = EXCLUDED.location, updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.set_driver_online(p_is_online boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_platform_role('driver'::public.user_role) THEN
    RAISE EXCEPTION 'An authenticated driver account is required';
  END IF;
  IF p_is_online IS NULL THEN
    RAISE EXCEPTION 'Online status must be provided';
  END IF;

  UPDATE public.profiles
  SET is_online = p_is_online
  WHERE id = auth.uid();

  IF NOT p_is_online THEN
    DELETE FROM public.driver_locations
    WHERE driver_id = auth.uid();
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_live_driver_locations()
RETURNS TABLE (
  driver_id uuid,
  full_name text,
  phone text,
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
    profile.id,
    profile.full_name,
    profile.phone,
    ST_Y(location_row.location::geometry),
    ST_X(location_row.location::geometry),
    location_row.updated_at
  FROM public.driver_locations location_row
  JOIN public.profiles profile ON profile.id = location_row.driver_id
  WHERE public.is_platform_admin()
    AND profile.is_online
    AND location_row.updated_at > now() - interval '2 minutes'
  ORDER BY location_row.updated_at DESC;
$$;

CREATE OR REPLACE FUNCTION public.replace_restaurant_demo_menu()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_restaurant_id uuid;
  v_restaurant_count integer;
  v_item record;
  v_category_id uuid;
  v_product_id uuid;
  v_item_count integer := 0;
  v_menu constant jsonb := $menu$
  [
    {
      "category": "Tunisian Classics",
      "name": "Brik à l'oeuf et au thon",
      "description": "Crispy Tunisian pastry filled with egg, tuna, parsley, and a touch of harissa.",
      "price": 6.5,
      "image_url": "https://live.staticflickr.com/7270/7810334014_d753ca09a0_b.jpg",
      "image_credit": "Rusty Clark ~ 100K Photos",
      "image_source_url": "https://www.flickr.com/photos/23206546@N04/7810334014",
      "image_license": "CC BY 2.0",
      "image_license_url": "https://creativecommons.org/licenses/by/2.0/"
    },
    {
      "category": "Tunisian Classics",
      "name": "Ojja Merguez",
      "description": "Spicy tomato and pepper stew with eggs and merguez sausage.",
      "price": 14.5,
      "image_url": "https://upload.wikimedia.org/wikipedia/commons/d/db/Ojja_merguez%2C_Tunisie%2C_avril_2019.jpg",
      "image_credit": "Habib M'henni",
      "image_source_url": "https://commons.wikimedia.org/w/index.php?curid=77916727",
      "image_license": "CC BY-SA 4.0",
      "image_license_url": "https://creativecommons.org/licenses/by-sa/4.0/"
    },
    {
      "category": "Tunisian Classics",
      "name": "Tunisian Couscous with Chicken",
      "description": "Steamed semolina with tender chicken, vegetables, and aromatic Tunisian spices.",
      "price": 18.5,
      "image_url": "https://upload.wikimedia.org/wikipedia/commons/d/df/Chicken_couscous_in_Tangier.jpg",
      "image_credit": "Ypsilon from Finland",
      "image_source_url": "https://commons.wikimedia.org/w/index.php?curid=114816526",
      "image_license": "CC0 1.0",
      "image_license_url": "https://creativecommons.org/publicdomain/zero/1.0/"
    },
    {
      "category": "Tunisian Classics",
      "name": "Kafteji Plate",
      "description": "A comforting Tunisian mix of fried vegetables, potato, egg, and herbs.",
      "price": 10.5,
      "image_url": "https://live.staticflickr.com/5554/15002237780_a21571991f_b.jpg",
      "image_credit": "slim_ks",
      "image_source_url": "https://www.flickr.com/photos/97414438@N08/15002237780",
      "image_license": "CC BY 2.0",
      "image_license_url": "https://creativecommons.org/licenses/by/2.0/"
    },
    {
      "category": "Tunisian Classics",
      "name": "Shakshuka with Smoked Salmon",
      "description": "Eggs in a gently spiced tomato and pepper sauce, finished with smoked salmon and herbs.",
      "price": 13.5,
      "image_url": "https://live.staticflickr.com/5584/15305126182_fce224af50_b.jpg",
      "image_credit": "ultrakml",
      "image_source_url": "https://www.flickr.com/photos/34948727@N00/15305126182",
      "image_license": "CC BY 2.0",
      "image_license_url": "https://creativecommons.org/licenses/by/2.0/"
    },
    {
      "category": "Burgers and Sandwiches",
      "name": "Classic Beef Burger",
      "description": "Grilled beef, crisp lettuce, tomato, and house sauce in a toasted bun.",
      "price": 17.5,
      "image_url": "https://images.pexels.com/photos/1639557/pexels-photo-1639557.jpeg?auto=compress&cs=tinysrgb&w=1200",
      "image_credit": "Pexels",
      "image_source_url": "https://www.pexels.com/photo/ham-burger-with-vegetables-1639557/",
      "image_license": "Pexels License",
      "image_license_url": "https://www.pexels.com/license/"
    },
    {
      "category": "Pizza and Pasta",
      "name": "Margherita Pizza",
      "description": "Tomato, mozzarella, and fresh basil on a crisp, oven-baked crust.",
      "price": 15.5,
      "image_url": "https://images.unsplash.com/photo-1513104890138-7c749659a591?auto=format&fit=crop&w=1200&q=80",
      "image_credit": "Unsplash",
      "image_source_url": "https://unsplash.com/license",
      "image_license": "Unsplash License",
      "image_license_url": "https://unsplash.com/license"
    },
    {
      "category": "Pizza and Pasta",
      "name": "Tomato and Basil Pasta",
      "description": "Pasta tossed with ripe tomatoes, basil, olive oil, and parmesan.",
      "price": 16.5,
      "image_url": "https://images.pexels.com/photos/1279330/pexels-photo-1279330.jpeg?auto=compress&cs=tinysrgb&w=1200",
      "image_credit": "Pexels",
      "image_source_url": "https://www.pexels.com/photo/selective-focus-photography-of-pasta-with-tomato-and-basil-1279330/",
      "image_license": "Pexels License",
      "image_license_url": "https://www.pexels.com/license/"
    },
    {
      "category": "Sides and Salads",
      "name": "Colorful Quinoa Salad",
      "description": "Quinoa, crunchy seasonal vegetables, herbs, and a bright lemon dressing.",
      "price": 12.5,
      "image_url": "https://images.pexels.com/photos/1640777/pexels-photo-1640777.jpeg?auto=compress&cs=tinysrgb&w=1200",
      "image_credit": "Ella Olsson via Pexels",
      "image_source_url": "https://www.pexels.com/photo/flat-lay-photography-of-vegetable-salad-on-plate-1640777/",
      "image_license": "Pexels License",
      "image_license_url": "https://www.pexels.com/license/"
    },
    {
      "category": "Sides and Salads",
      "name": "Golden Crispy Fries",
      "description": "Golden-cut fries seasoned with sea salt and served with house dip.",
      "price": 5.0,
      "image_url": "https://images.unsplash.com/photo-1573080496219-bb080dd4f877?auto=format&fit=crop&w=1200&q=80",
      "image_credit": "Unsplash",
      "image_source_url": "https://unsplash.com/license",
      "image_license": "Unsplash License",
      "image_license_url": "https://unsplash.com/license"
    },
    {
      "category": "Desserts and Drinks",
      "name": "Strawberry Pancakes",
      "description": "Fluffy pancakes topped with fresh strawberries and a drizzle of maple syrup.",
      "price": 9.5,
      "image_url": "https://images.pexels.com/photos/376464/pexels-photo-376464.jpeg?auto=compress&cs=tinysrgb&w=1200",
      "image_credit": "Pexels",
      "image_source_url": "https://www.pexels.com/photo/pancake-with-sliced-strawberry-376464/",
      "image_license": "Pexels License",
      "image_license_url": "https://www.pexels.com/license/"
    },
    {
      "category": "Desserts and Drinks",
      "name": "Fresh Orange Juice",
      "description": "Freshly squeezed orange juice, served chilled.",
      "price": 4.5,
      "image_url": "https://live.staticflickr.com/7412/9286421176_fd1285cbbb_b.jpg",
      "image_credit": "John Loo",
      "image_source_url": "https://www.flickr.com/photos/8510225@N07/9286421176",
      "image_license": "CC BY 2.0",
      "image_license_url": "https://creativecommons.org/licenses/by/2.0/"
    }
  ]
  $menu$::jsonb;
BEGIN
  IF auth.uid() IS NULL
     OR NOT public.has_platform_role('restaurant'::public.user_role) THEN
    RAISE EXCEPTION 'A signed-in restaurant owner is required';
  END IF;

  SELECT count(*) INTO v_restaurant_count
  FROM public.restaurants
  WHERE owner_id = auth.uid()
    AND status = 'approved';

  IF v_restaurant_count <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one approved restaurant for this account; found %', v_restaurant_count;
  END IF;

  SELECT id INTO v_restaurant_id
  FROM public.restaurants
  WHERE owner_id = auth.uid()
    AND status = 'approved';

  FOR v_item IN
    SELECT DISTINCT item.category
    FROM jsonb_to_recordset(v_menu) AS item(category text)
  LOOP
    INSERT INTO public.food_categories (restaurant_id, name)
    SELECT v_restaurant_id, v_item.category
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.food_categories category
      WHERE category.restaurant_id = v_restaurant_id
        AND category.name = v_item.category
    );
  END LOOP;

  UPDATE public.products
  SET is_available = false
  WHERE restaurant_id = v_restaurant_id;

  FOR v_item IN
    SELECT *
    FROM jsonb_to_recordset(v_menu) AS item(
      category text,
      name text,
      description text,
      price numeric,
      image_url text,
      image_credit text,
      image_source_url text,
      image_license text,
      image_license_url text
    )
  LOOP
    SELECT id INTO v_category_id
    FROM public.food_categories
    WHERE restaurant_id = v_restaurant_id
      AND name = v_item.category
    ORDER BY id
    LIMIT 1;

    SELECT id INTO v_product_id
    FROM public.products
    WHERE restaurant_id = v_restaurant_id
      AND name = v_item.name
    ORDER BY created_at, id
    LIMIT 1;

    IF v_product_id IS NULL THEN
      INSERT INTO public.products (
        restaurant_id, category_id, name, description, price, image_url,
        image_credit, image_source_url, image_license, image_license_url, is_available
      )
      VALUES (
        v_restaurant_id, v_category_id, v_item.name, v_item.description, v_item.price, v_item.image_url,
        v_item.image_credit, v_item.image_source_url, v_item.image_license, v_item.image_license_url, true
      );
    ELSE
      UPDATE public.products
      SET category_id = v_category_id,
          description = v_item.description,
          price = v_item.price,
          image_url = v_item.image_url,
          image_credit = v_item.image_credit,
          image_source_url = v_item.image_source_url,
          image_license = v_item.image_license,
          image_license_url = v_item.image_license_url,
          is_available = true
      WHERE id = v_product_id;
    END IF;

    v_item_count := v_item_count + 1;
  END LOOP;

  RETURN v_item_count;
END;
$$;

REVOKE ALL ON FUNCTION public.place_order(uuid, jsonb, text, double precision, double precision) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.place_order(uuid, jsonb, text, double precision, double precision) TO authenticated;
REVOKE ALL ON FUNCTION public.claim_ready_order(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.claim_ready_order(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.update_driver_location(double precision, double precision) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_driver_location(double precision, double precision) TO authenticated;
REVOKE ALL ON FUNCTION public.set_driver_online(boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.set_driver_online(boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.get_live_driver_locations() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_live_driver_locations() TO authenticated;
REVOKE ALL ON FUNCTION public.get_public_delivery_fee() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_delivery_fee() TO anon, authenticated;
REVOKE ALL ON FUNCTION public.get_driver_available_orders() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_driver_available_orders() TO authenticated;
REVOKE ALL ON FUNCTION public.get_driver_active_orders() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_driver_active_orders() TO authenticated;
REVOKE ALL ON FUNCTION public.has_platform_role(public.user_role) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.has_platform_role(public.user_role) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.is_platform_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_platform_admin() TO anon, authenticated;
REVOKE ALL ON FUNCTION public.replace_restaurant_demo_menu() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.replace_restaurant_demo_menu() TO authenticated;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.restaurants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.food_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "profiles_select_self_or_admin" ON public.profiles;
CREATE POLICY "profiles_select_self_or_admin" ON public.profiles
FOR SELECT TO authenticated
USING (
  id = auth.uid()
  OR public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.orders order_row
    WHERE order_row.driver_id = profiles.id
      AND (
        order_row.customer_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.restaurants restaurant
          WHERE restaurant.id = order_row.restaurant_id AND restaurant.owner_id = auth.uid()
        )
      )
  )
);

DROP POLICY IF EXISTS "profiles_update_self_or_admin" ON public.profiles;
CREATE POLICY "profiles_update_self_or_admin" ON public.profiles
FOR UPDATE TO authenticated
USING (id = auth.uid() OR public.is_platform_admin())
WITH CHECK (id = auth.uid() OR public.is_platform_admin());

DROP POLICY IF EXISTS "restaurants_read_available_or_owned" ON public.restaurants;
CREATE POLICY "restaurants_read_available_or_owned" ON public.restaurants
FOR SELECT TO anon, authenticated
USING (
  status = 'approved'
  OR owner_id = auth.uid()
  OR public.is_platform_admin()
);

DROP POLICY IF EXISTS "restaurants_create_application" ON public.restaurants;
CREATE POLICY "restaurants_create_application" ON public.restaurants
FOR INSERT TO authenticated
WITH CHECK (
  owner_id = auth.uid()
  AND status = 'pending'
  AND public.has_platform_role('restaurant'::public.user_role)
);

DROP POLICY IF EXISTS "restaurants_update_owned_or_admin" ON public.restaurants;
CREATE POLICY "restaurants_update_owned_or_admin" ON public.restaurants
FOR UPDATE TO authenticated
USING (owner_id = auth.uid() OR public.is_platform_admin())
WITH CHECK (owner_id = auth.uid() OR public.is_platform_admin());

DROP POLICY IF EXISTS "restaurants_delete_admin" ON public.restaurants;
CREATE POLICY "restaurants_delete_admin" ON public.restaurants
FOR DELETE TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "food_categories_read_visible" ON public.food_categories;
CREATE POLICY "food_categories_read_visible" ON public.food_categories
FOR SELECT TO anon, authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id
      AND restaurant.status = 'approved'
  )
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id
      AND restaurant.owner_id = auth.uid()
  )
  OR public.is_platform_admin()
);

DROP POLICY IF EXISTS "food_categories_manage_owned" ON public.food_categories;
CREATE POLICY "food_categories_manage_owned" ON public.food_categories
FOR ALL TO authenticated
USING (
  public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
  )
)
WITH CHECK (
  public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "products_read_visible" ON public.products;
CREATE POLICY "products_read_visible" ON public.products
FOR SELECT TO anon, authenticated
USING (
  (is_available AND EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.status = 'approved'
  ))
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
  )
  OR public.is_platform_admin()
);

DROP POLICY IF EXISTS "products_manage_owned" ON public.products;
CREATE POLICY "products_manage_owned" ON public.products
FOR ALL TO authenticated
USING (
  public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
  )
)
WITH CHECK (
  public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "orders_read_participants_or_admin" ON public.orders;
CREATE POLICY "orders_read_participants_or_admin" ON public.orders
FOR SELECT TO authenticated
USING (
  customer_id = auth.uid()
  OR driver_id = auth.uid()
  OR public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.restaurants restaurant
    WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "orders_update_participants_or_admin" ON public.orders;
CREATE POLICY "orders_update_participants_or_admin" ON public.orders
FOR UPDATE TO authenticated
USING (
  public.is_platform_admin()
  OR (driver_id = auth.uid() AND public.has_platform_role('driver'::public.user_role))
  OR (
    public.has_platform_role('restaurant'::public.user_role)
    AND EXISTS (
      SELECT 1 FROM public.restaurants restaurant
      WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
    )
  )
)
WITH CHECK (
  public.is_platform_admin()
  OR (driver_id = auth.uid() AND public.has_platform_role('driver'::public.user_role))
  OR (
    public.has_platform_role('restaurant'::public.user_role)
    AND EXISTS (
      SELECT 1 FROM public.restaurants restaurant
      WHERE restaurant.id = restaurant_id AND restaurant.owner_id = auth.uid()
    )
  )
);

DROP POLICY IF EXISTS "orders_delete_admin" ON public.orders;
CREATE POLICY "orders_delete_admin" ON public.orders
FOR DELETE TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "order_items_read_order_participants" ON public.order_items;
CREATE POLICY "order_items_read_order_participants" ON public.order_items
FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.orders order_row
    WHERE order_row.id = order_id
      AND (
        order_row.customer_id = auth.uid()
        OR order_row.driver_id = auth.uid()
        OR public.is_platform_admin()
        OR EXISTS (
          SELECT 1 FROM public.restaurants restaurant
          WHERE restaurant.id = order_row.restaurant_id AND restaurant.owner_id = auth.uid()
        )
      )
  )
);

DROP POLICY IF EXISTS "driver_locations_read_authorized" ON public.driver_locations;
CREATE POLICY "driver_locations_read_authorized" ON public.driver_locations
FOR SELECT TO authenticated
USING (
  driver_id = auth.uid()
  OR public.is_platform_admin()
  OR EXISTS (
    SELECT 1 FROM public.orders order_row
    WHERE order_row.driver_id = driver_locations.driver_id
      AND (
        order_row.customer_id = auth.uid()
        OR EXISTS (
          SELECT 1 FROM public.restaurants restaurant
          WHERE restaurant.id = order_row.restaurant_id AND restaurant.owner_id = auth.uid()
        )
      )
  )
);

DROP POLICY IF EXISTS "driver_locations_write_self" ON public.driver_locations;
CREATE POLICY "driver_locations_write_self" ON public.driver_locations
FOR INSERT TO authenticated
WITH CHECK (
  driver_id = auth.uid()
  AND public.has_platform_role('driver'::public.user_role)
);

DROP POLICY IF EXISTS "driver_locations_update_self" ON public.driver_locations;
CREATE POLICY "driver_locations_update_self" ON public.driver_locations
FOR UPDATE TO authenticated
USING (
  driver_id = auth.uid()
  AND public.has_platform_role('driver'::public.user_role)
)
WITH CHECK (
  driver_id = auth.uid()
  AND public.has_platform_role('driver'::public.user_role)
);

DROP POLICY IF EXISTS "platform_settings_admin_only" ON public.platform_settings;
CREATE POLICY "platform_settings_admin_only" ON public.platform_settings
FOR ALL TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());

CREATE INDEX IF NOT EXISTS orders_customer_created_at_idx
  ON public.orders (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS orders_restaurant_status_created_at_idx
  ON public.orders (restaurant_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS orders_driver_status_created_at_idx
  ON public.orders (driver_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS products_restaurant_available_idx
  ON public.products (restaurant_id, is_available);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.driver_locations;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.profiles;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.restaurants;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.products;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.food_categories;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
    BEGIN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.platform_settings;
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    END;
  END IF;
END;
$$;
