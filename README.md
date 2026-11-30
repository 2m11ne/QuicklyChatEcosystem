# Quickly Chat Ecosystem

This workspace contains four apps backed by one Supabase project:

1. `1-admin-web` — platform operations, restaurant approvals, customer/driver access, order oversight, settings, and driver map.
2. `2-restaurant-web` — owner registration, restaurant profile, menu, and live order preparation.
3. `3-client-app` — customer sign-in, food discovery, cart, map/GPS delivery point, order placement, and order history.
4. `4-driver-app` — driver sign-in, availability, delivery claiming, pickup/drop-off status, live foreground GPS, and navigation.

## Required Supabase setup

The database was already created from `database/schema.sql`. In Supabase, open **SQL Editor**, back up the project first, then run all of [`database/platform_hardening.sql`](./database/platform_hardening.sql). It adds row-level security, account profile creation, admin settings, safe order placement, status rules, driver assignment/location functions, and Realtime publication entries.

The SQL is additive and can be re-run, but it expects the tables and types from `schema.sql` to exist. Do not rerun the original `schema.sql` against a database where those types/tables already exist.

The hardening script also adds the profile, restaurant, product, category, and platform-settings tables to Supabase Realtime. It adds photo-attribution fields and the restaurant-owner-only demo-menu function. If you already ran an earlier version of this script, run the updated `platform_hardening.sql` once more in the SQL Editor so these features work.

The newer customer and order-management features use [`database/platform_features.sql`](./database/platform_features.sql). After `platform_hardening.sql` succeeds, run this additive migration in Supabase SQL Editor. It adds saved customer addresses, favorites, dietary/allergen labels, restaurant prep estimates, private order-support tickets, and the customer-authorized live driver-location function. It does not rerun or replace the base schema, menu, or existing orders. Do not run `schema.sql` again.

### Skip email confirmation during development

All four apps use the same Supabase project, so email confirmation is controlled once for the whole platform. In the Supabase Dashboard, open **Authentication → Sign In / Providers → Email** and turn off **Confirm email**. New customer and restaurant accounts can then sign in immediately without receiving a confirmation message.

The email still needs valid email syntax and must be unique, but it does not need to be a real, reachable mailbox while confirmation is disabled. For local testing, use unique reserved example addresses such as `customer1@example.com` and `restaurant1@example.com`. The admin and driver apps intentionally have no public sign-up; create customer accounts and assign their admin/driver roles through the documented admin setup.

This setting is for development/testing only. Unconfirmed accounts can use addresses they do not own. Re-enable confirmation before production and configure a working email provider.

### Create the first admin

After the hardening SQL succeeds, replace the email below with the email of an existing Supabase Auth user and run this in the SQL Editor:

```sql
UPDATE public.profiles
SET role = 'admin'
WHERE lower(email) = lower('YOUR_ADMIN_EMAIL@example.com')
RETURNING id, email, role;
```

Confirm exactly one row is returned with role `admin`, then sign in at the admin web app. Never put a Supabase `service_role` key in any of these apps.

### First end-to-end test

1. Register a restaurant account in the restaurant portal, submit its profile and map coordinates, then approve it in the admin portal.
2. Add an available menu item in the restaurant portal.
3. Create a customer account in the client app, save or select a delivery address, add menu items from that single restaurant, review any dietary/allergen labels, and place an order.
4. Accept and prepare the order in the restaurant portal, then mark it ready for pickup.
5. To test driver access, register a separate account in the customer app, use **Customers → Enable driver** in the admin portal, then sign into the driver app with that account.
6. In the driver app, go online, accept the ready order, confirm pickup, and mark it delivered. The customer order history should reflect status changes.
7. Test reordering, customer issue reports, support responses in the admin portal, and saved favorites with test accounts.

If email confirmation is enabled in Supabase Auth, users must confirm before signing in. Driver GPS updates run while the driver app is open; test location permissions and GPS on a real device or an emulator with a configured simulated location.

## Run and verify locally

Run each command from its project folder:

```powershell
Push-Location .\1-admin-web
npm run dev
Pop-Location

Push-Location .\2-restaurant-web
npm run dev
Pop-Location

Push-Location .\3-client-app
flutter run
Pop-Location

Push-Location .\4-driver-app
flutter run
Pop-Location
```

Web builds use `npm run lint` and `npm run build`. Flutter apps use `flutter analyze` and `flutter test`.

## Integrations still requiring a product decision

- Online payments have not been integrated. Checkout currently creates a database order; choose a Tunisia-supported payment provider and provide its public/backend setup requirements before enabling real charges. The commission setting is stored but is not used for settlement.
- Driver GPS is foreground-only. Background tracking/push notifications require additional permission, platform configuration, and a privacy decision.
- Restaurant and product image URLs can be entered, but image upload/storage policies have not been configured.
- The restaurant menu includes a **Replace test menu** action that archives current products (it does not delete them or alter past orders) and installs 12 demo items with sample TND prices and licensed photo credits. Use it only on the test restaurant and adjust prices before accepting real orders.

The Supabase SQL must be applied and the full four-app flow tested against your live project and physical devices before this platform can be considered production-ready.
