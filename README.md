# Big Bazaar

Responsive supermarket storefront and admin dashboard built with HTML, CSS, vanilla JavaScript, and Supabase.

## Admin features

- Admin-only sign-in and role enforcement
- Daily sales, orders, product, and low-stock metrics
- Order search, status filters, detail view, and CSV export
- Cancellation flow that returns ordered stock and records the movement
- Product create/edit/archive/restore and zero-stock-only permanent deletion
- SKU, per-item low-stock thresholds, and stock adjustment history
- CSV inventory import/export
- Customer list with order counts and lifetime value
- Date-filtered sales report, best sellers, and CSV export
- Responsive screens and confirmation before permanent deletion

## Apply admin upgrades to the existing Supabase project

1. Open the Supabase SQL Editor and create a new query.
2. Paste all of supabase-admin-upgrade.sql and click Run. This is an additive migration; it preserves existing products, users, and orders. It adds SKU and stock threshold fields, stock history, a guarded delete policy, and safe order-cancellation stock returns.
3. Refresh the admin page. If it was already open, sign out and back in if necessary.

The original supabase-schema.sql is the initial setup for a new database. Existing projects should run the admin upgrade file, not rerun the initial setup.

## Run and configure

Use VS Code Live Server or another local HTTP server; opening index.html directly as a file will not connect to Supabase. Put the Supabase Project URL and Publishable key in config.js. Never use a secret/service-role key in browser code.

## Demo limits

The checkout creates test orders and updates inventory; no payment processor, tax engine, courier, or email delivery is connected. Supabase free email confirmation has a low send limit; use an existing account for testing or temporarily disable confirmations only in a private demo.

CSV import template: products-import-template.csv. Required columns: name, category, unit_label, price, and image_url. SKU, old_price, stock, low_stock_threshold, badge, and active are optional.

## Customer account and store pages
- `account.html` includes customer sign-in/sign-up, profile, password change/reset, order history, saved delivery addresses, and favourites.
- Run `supabase-customer-upgrade.sql` once in Supabase SQL Editor after the existing schema and admin upgrade. It creates the customer address, favourites, and cloud cart tables, profile update function, and extra sample products.
- Add your local account page URL to Supabase Authentication → URL Configuration → Redirect URLs so password reset links can return to the site. Store pages: `help.html`, `delivery.html`, `returns.html`, `contact.html`, `privacy.html`, and `terms.html`.
- Signed-in carts and favourites sync with Supabase. Guest cart contents remain only in page memory; this site does not use browser local storage.
- Checkout records orders and updates stock in Supabase but does not collect payments. Treat the current product, delivery, legal, and contact details as demo content until you replace them with real shop information and a payment provider.
## Worker orders
- Run `supabase-worker-upgrade.sql` after `supabase-schema.sql` and `supabase-admin-upgrade.sql` in the Supabase SQL Editor.
- Workers create their own account at `worker.html`; their account has no access until an admin grants it from Admin → Workers.
- Worker permissions are enforced by Supabase policies and `worker_update_order_status`: staff can read orders and product availability, confirm inventory checks, and advance an order through packing and delivery. They cannot change inventory or cancel orders.
- Admins can grant or remove worker access from the Worker access panel. Removing access downgrades the account to customer.