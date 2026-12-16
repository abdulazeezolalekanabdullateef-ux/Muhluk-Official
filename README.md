# MUHLUK Digital Solutions — Vercel package

This package adapts the existing MUHLUK Digital Solutions website to Vercel while keeping the existing Supabase project. It contains no Cloudflare Pages Functions or Turnstile integration. The homepage includes a subtle navy/cyan circuit-light background.

## Preserved backend

- Supabase project URL: `https://dbmoqlmgwnnimrkykhpo.supabase.co`
- Existing Auth users, database tables, storage buckets and files remain in the same Supabase project.
- Existing owner account is checked through `public.is_site_admin()` and `public.site_admins`; public signups do not receive admin rights.
- Customer enquiries are submitted to the Vercel `/api/enquiries` function. It validates the Supabase access token, then calls the existing service-role-only `create_customer_enquiry` RPC.
- Quotations retain their `enquiry_id` relationship and are also displayed inside the customer's message conversation. Quote acceptance/decline posts a conversation update and accepted quotes create orders.

## Before deployment

1. Open `index.html` and replace `PASTE_YOUR_SUPABASE_PUBLISHABLE_KEY_HERE` with the **publishable** key from the existing Supabase project. Do not use a service-role key here.
2. In Vercel Project Settings → Environment Variables, add these for Production (and Preview only if you plan to test previews):
   - `SUPABASE_URL` = `https://dbmoqlmgwnnimrkykhpo.supabase.co`
   - `SUPABASE_ANON_KEY` = the same Supabase publishable/anon key used by the browser
   - `SUPABASE_SERVICE_ROLE_KEY` = the Supabase service-role secret (server-side only)
3. Never put `SUPABASE_SERVICE_ROLE_KEY` in `index.html`, Git, or any `NEXT_PUBLIC_` variable.
4. Deploy the contents of this folder to Vercel. Vercel detects `api/enquiries.js` as a serverless function.
5. In Supabase → Authentication → URL Configuration, add the deployed Vercel URL to the allowed redirect URLs and set the Site URL as appropriate.
6. Test sign-up/sign-in, customer enquiry, owner reply, quote creation, quote accept/decline, order creation, payment-proof upload, and private delivery download with a separate test customer account before announcing the site.

## Database migration

`database/01-existing-project-migration-REFERENCE-ALREADY-APPLIED.sql` is included for reference only. The migration already ran successfully in the existing Supabase project. **Do not run it again.** No database reset or new Supabase project is required.

## Honest limitations

- The publishable key must be inserted before deployment.
- The server-side service-role secret must be configured in Vercel before enquiries can be submitted.
- This package has not yet been deployed or live-tested against your account. Automatic email notifications are not configured; payment verification remains manual.
- This website uses the existing `customer-files` and `portfolio` storage buckets. Verify their current Storage policies and test uploads/downloads after deployment.


### Supabase browser configuration
The static homepage loads its Supabase URL and publishable/anon key from `/api/config`, using `SUPABASE_URL` and `SUPABASE_ANON_KEY` configured in Vercel. The service-role key is used only by server-side API functions and must never be exposed in browser code or committed to Git. After changing Vercel environment variables, redeploy the project.
