# Sidney Water Taxi: going live

The app runs as a website on Netlify, stores data in Supabase, and keeps its code in GitHub.
With an empty `config.js` it runs as the demo with sample data. With Supabase keys it becomes the real app.

## 1. Supabase: create the database (5 minutes)
1. Open the project at supabase.com.
2. Click **SQL Editor** in the left menu, then **New query**.
3. Open `supabase/schema.sql` from this repo, copy all of it, paste it in, and click **Run**. You should see "Success". It's safe to run again later.
4. Go to **Authentication → Sign In / Providers → Email**. Turn **Confirm email** off for now, then click **Save**.
   Supabase's built-in email sender only sends a few emails an hour, so confirmation emails would get stuck once customers start signing up.
   You can turn it back on later after you set up your own email sender (Authentication → Emails → SMTP).
5. After the site is on Netlify, go to **Authentication → URL Configuration**. Set **Site URL** to the Netlify address, for example `https://sidney-water-taxi.netlify.app`.

## 2. Netlify: put the site online (3 minutes)
1. At app.netlify.com, click **Add new project → Import an existing project → GitHub**, and pick `sidney-water-taxi`.
2. Leave the settings Netlify fills in (they come from `netlify.toml`) and click **Deploy**.
3. Go to **Project configuration → Environment variables** and add these:
   - `SUPABASE_URL`: the Project URL from Supabase
   - `SUPABASE_ANON_KEY`: the anon public (or publishable) key from Supabase
   - `AISSTREAM_KEY`: the API key from aisstream.io (powers live boat tracking)
4. Go to **Deploys → Trigger deploy → Deploy site** so the new settings are used.
5. Optional: under **Domain management**, connect a domain such as `book.sidneywatertaxi.com`.

## 3. First sign-in as owner
1. Open the site. Tap **Sign in**, then **New here? Create an account**.
2. Use **sidneywatertaxi@gmail.com**. That email is set as the owner in `schema.sql`, so the account opens straight into the owner view.
3. In the owner view, check these tabs:
   - **Routes:** route prices.
   - **Pricing:** booking fee, join minimum and GST.
   - **Today:** bookable hours, minimum notice and blocked-out times.

## 4. Crew
1. Crew open the site, tap **Sign in**, then **Crew? Apply for access**.
2. Their applications appear under **Crew** in the owner view. Tap **Approve**.
3. After approval, they sign in and see only their own trip offers and earnings.

## Keys: what is safe where
- The Supabase **anon / publishable** key is public by design. The database's security rules protect the data.
- **Never** put the Supabase `service_role` / secret key, the Square access token or the AIS key in the code. They go only in Netlify's environment variables.

## Still to come
**Square payments.** For now, customers get a message that a secure Square payment link will follow once their trip is confirmed. Until card payments are connected, send those links from the Square app.
To connect Square, add these Netlify environment variables:
- `SQUARE_APP_ID`
- `SQUARE_LOCATION_ID`
- `SQUARE_ACCESS_TOKEN`

## Why this repo is public
Netlify's free plan only deploys a private repo when its owner makes the change. Updates made through a helper's account are refused with "unrecognized Git contributor". Keeping the repo public avoids that.
Nothing secret is stored here: the Supabase publishable key is public by design, and every private key lives only in Netlify's environment variables.
