# How to Compile, Run, and Deploy Dojo & Club Membership Tracker

This application is a single Flutter/Dart codebase (Web, Desktop, Android, iOS) backed by a multi-tenant **Supabase** backend (Postgres with Row Level Security, Supabase Auth with OIDC + enforced TOTP MFA, and private Supabase Storage for Consent Waiver media).

Native platforms also retain **Standalone Local Admin Mode** (offline-only, gated by OS biometrics) and full offline-first per-club caching when signed into Supabase.

---

## Prerequisites

1. **Flutter SDK**: Install the [Flutter SDK](https://docs.flutter.dev/get-started/install) (`>=3.10.8`) and verify with `flutter doctor`.
2. **Supabase CLI** *(for local development or pushing migrations)*: Install the [Supabase CLI](https://supabase.com/docs/guides/cli) (`supabase --version`).
3. **Docker or Podman** *(only needed when running a local Supabase stack via `supabase start`)*.

---

## 1. Setting Up Supabase (Local or Hosted)

### Option A — Local Supabase Stack (Development)

From the repository root, start the local Supabase services and apply the multi-tenant schema, RLS policies, private `club-media` Storage bucket, and onboarding/admin RPCs:

```bash
supabase start
supabase db reset
```

`supabase start` prints your local **API URL** (typically `http://127.0.0.1:54321`) and **anon / publishable key**.

### Option B — Hosted Supabase Project (Production)

1. Create a project at [supabase.com](https://supabase.com).
2. Link and push the migration in [supabase/migrations/20261223000001_multi_tenant_schema_and_rls.sql](supabase/migrations/20261223000001_multi_tenant_schema_and_rls.sql):
   ```bash
   supabase link --project-ref <your-project-ref>
   supabase db push
   ```
3. Copy your project's **Project URL** (`https://<project-ref>.supabase.co`) and **Publishable / Anon Key** from **Project Settings → API**.

---

## 2. Configuring OIDC Providers & Redirect URLs in Supabase

In the Supabase Dashboard under **Authentication → URL Configuration**:
- **Site URL**: `https://yoseikan.com.au/dojo/` (or your hosted subfolder URL).
- **Additional Redirect URLs**:
  - `https://yoseikan.com.au/dojo/**`
  - `http://localhost:5000/**` *(for local Web dev)*
  - `dojo://login-callback` *(for native mobile deep-link OAuth callbacks)*

Under **Authentication → Providers**, enable the OIDC providers you want to offer:
- **Google**, **Apple**, and **Facebook**: configure each provider's Client ID and Secret in Supabase, and register Supabase's callback URL with each provider:
  ```text
  https://<your-project-ref>.supabase.co/auth/v1/callback
  ```
- **Email/Password**: enabled by default; the app and Postgres RLS (`auth_satisfies_mfa()`) require TOTP authenticator enrollment/verification (`aal2`) for Email/Password accounts.

---

## 3. Running in Development (`--dart-define`)

Fetch dependencies first:

```bash
flutter pub get
```

Pass your Supabase URL and key at build/run time using `--dart-define`:

### Flutter Web (Chrome)

```bash
flutter run -d chrome --web-port=5000 \
  --dart-define=SUPABASE_URL=http://127.0.0.1:54321 \
  --dart-define=SUPABASE_ANON_KEY=<your-anon-key>
```

### Android Emulator / Physical Device / Desktop

- On **Android Emulator**, use `http://10.0.2.2:54321` to reach a local Supabase instance running on your host machine (or your hosted `https://<project-ref>.supabase.co` URL).
- On **Linux / Windows / macOS Desktop**, use `http://127.0.0.1:54321` or your hosted Supabase URL:

```bash
flutter run -d linux \
  --dart-define=SUPABASE_URL=https://<your-project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-anon-key>
```

*Note: Running without `--dart-define=SUPABASE_URL` / `SUPABASE_ANON_KEY` launches native builds in offline **Standalone Local Admin Mode**.*

---

## 4. Building & Deploying Pure Static `/dojo/` Web Hosting

The Web build is 100% static (HTML, JS, WASM/assets, and a subfolder `.htaccess`) — **zero PHP files** are needed on your shared web host, and your existing public root website remains completely untouched.

Build the uploadable subfolder bundle (defaults to `/dojo/` → `dist/dojo/`):

```bash
SUPABASE_URL="https://<your-project-ref>.supabase.co" \
SUPABASE_ANON_KEY="<your-publishable-or-anon-key>" \
./scripts/build_web_bundle.sh /dojo/
```

Upload the contents of `dist/dojo/` into `public_html/dojo/` on your web host:
- Your public site stays at `https://yoseikan.com.au/`.
- The Dojo app runs at `https://yoseikan.com.au/dojo/`.
- The generated `dist/dojo/.htaccess` turns off parent `mod_rewrite` rules (such as WordPress) inside `/dojo/` so static Flutter assets load cleanly.
- Direct club invite links work out of the box:
  - `https://yoseikan.com.au/dojo/?club=<club-slug>` — pre-selects a Club after sign-in.
  - `https://yoseikan.com.au/dojo/?join=<join-code>` — joins a Club as a `Member` on sign-in.

---

## 5. Migrating Existing Pre-Supabase Data (`.xlsx` / `.zip`)

Existing `.xlsx` spreadsheets and `.zip` backups (including Consent Waiver signatures and photos) remain 100% backward compatible:
1. Sign in as a Club `Admin` (or create your Club via **Create a New Club**).
2. Open **Settings → Advanced → Restore Data Backup (.zip / .xlsx)**.
3. Select your existing `.xlsx` or `.zip` backup — all entities and waiver images are imported strictly into the currently active `Club` and synced to Supabase Postgres and private Supabase Storage.

---

## 6. Building Native Release Artifacts

### Android APK

```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<your-project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-anon-key>
```

> [!WARNING]
> **Data Loss Warning**: Do NOT use `flutter install` if you want to preserve local device data — `flutter install` uninstalls the existing app first. Use `adb install -r build/app/outputs/flutter-apk/app-release.apk` to update in place.

### iOS (macOS only)

```bash
flutter build ios --release \
  --dart-define=SUPABASE_URL=https://<your-project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-anon-key>
```
