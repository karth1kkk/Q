# Q:Table Relay

A two-sided marketplace for Malaysia. Diners pay queue runners to hold a table and pre-order food, then walk in and sit.

**Tagline:** *Never queue again. Pre-order, pre-pay, walk in and sit.*

This README describes both the product idea and the current local MVP, so the idea can be improved before the next build.

---

## Table of Contents

1. [Current Status](#current-status)
2. [What This Is](#what-this-is)
3. [Decisions Already Made](#decisions-already-made)
4. [How It Works Today](#how-it-works-today)
5. [Business Model](#business-model)
6. [Core User Flows](#core-user-flows)
7. [Tech Stack](#tech-stack)
8. [UI / UX](#ui--ux)
9. [Data Model](#data-model)
10. [Backend: RPCs and Edge Functions](#backend-rpcs-and-edge-functions)
11. [App Structure](#app-structure)
12. [Payments](#payments)
13. [Trust & Safety](#trust--safety)
14. [Restaurant Partnerships](#restaurant-partnerships)
15. [Phase 1 Scope vs Built](#phase-1-scope-vs-built)
16. [Open Product Questions](#open-product-questions)
17. [Roadmap](#roadmap)
18. [Launch Plan](#launch-plan)
19. [Legal & Compliance (Malaysia)](#legal--compliance-malaysia)
20. [Risks & Mitigations](#risks--mitigations)
21. [Metrics to Track](#metrics-to-track)
22. [Getting Started (Local Dev)](#getting-started-local-dev)
23. [Manual MVP First](#manual-mvp-first)

---

## Current Status

**As of 16 Dec 2026.** The Flutter + Supabase MVP can run locally on this Mac as a web app. A diner can sign in, book a partner restaurant, pay with Stripe test checkout, and a runner can accept the job, check in, upload a receipt, and complete QR / code handoff. Ratings work after completion.

This is a local prototype, not a launch-ready product.

| Area | Status |
|---|---|
| Local app | Web at `http://127.0.0.1:5173` |
| Local backend | Supabase at `http://127.0.0.1:54321` |
| Local OTP inbox | Mailpit at `http://127.0.0.1:54324` |
| Local Studio | `http://127.0.0.1:54323` |
| Auth | Email OTP, 6-digit code |
| Payments | Stripe test mode. Web uses Checkout. Native uses Payment Sheet. |
| UI | Grab-inspired diner and runner flows |
| Platforms generated | Android, iOS, Web, macOS |
| Admin dashboard | Not built |
| Billplz / FPX / DuitNow | Not built |
| Phone OTP | Not built |
| Live queue data | Static `avg_queue_minutes` only |
| Escrow / instant payout | Ledger rows only; payouts stay `pending` |

Repo location: `/Users/karth1kkk/Documents/Q/q`  
Git branch: `main`  
Latest committed work: core booking, Stripe, maps. Grab-style UI and runner booking-read policy are currently uncommitted local changes.

---

## What This Is

Table Relay connects two groups:

- **Diners** who do not want to wait in line at popular restaurants.
- **Queue runners** who queue, get a table, pre-order food, and hand the table to the diner for a fee.

The platform earns a commission per completed job plus a booking fee from the diner. Runners are meant to place a **refundable RM50 deposit** to filter out flakes. That deposit is recorded in the current app, and is not collected through a payment provider yet.

> This is not table-scalping. Every partner restaurant must explicitly consent to proxy queuing. See [Restaurant Partnerships](#restaurant-partnerships).

---

## Decisions Already Made

These were confirmed during the current build:

| Decision | Choice | Why |
|---|---|---|
| Client | **Flutter / Dart** | Stay on the existing app. No React Native rewrite. |
| Backend | **Supabase + TypeScript Edge Functions** | Keep Postgres, Auth, Storage, and Deno functions. No Node.js API yet. |
| Local run target | **Web on this Mac**, plus macOS support | `flutter run` looking for a phone is not the local workflow. |
| Auth for MVP | **Email OTP** | Faster to test locally with Mailpit. Phone OTP remains a Phase 1 gap. |
| Payments for MVP | **Stripe** | Cards / Checkout work locally. Billplz is still the intended Malaysia rail. |
| UI direction | **Grab-like** | Green, cards, sticky CTAs, tracking timeline, Home / Activity / Account. |

Do not switch stack unless the idea itself changes.

---

## How It Works Today

### For diners
1. Sign in with email OTP and choose **Diner**.
2. Browse partner restaurants. Search by name/address. Filter **Long wait** for queues of 25+ minutes.
3. Open a restaurant, set party size, and pre-order at least one menu item.
4. Booking is created for **now through the next hour**. There is no date/slot picker yet.
5. Pay convenience fee + booking fee + food deposit.
6. Watch the relay timeline: payment → matching → runner on the way → holding table → handoff.
7. When the runner marks food ordered, go to the restaurant, scan the runner QR or paste the handoff code.
8. Rate the runner.

### For runners
1. Sign in with email OTP and choose **Runner**.
2. Optional onboarding: save IC number. The app records a RM50 deposit as `held` for MVP.
3. See available jobs with restaurant, address, party size, and RM payout.
4. Accept a job. Location is required. Distance is calculated and shown; far jobs are still accepted.
5. Check in within **250 m** of the restaurant.
6. Mark seated, upload a receipt photo, then show the handoff QR and code.
7. After diner handoff, rate the diner.

### For restaurants
The current app has no restaurant portal. Partner venues are seeded in the database:
- Oriental Kopi (Mid Valley) — 35 min typical queue
- Nasi Kandar Pelita — 20 min
- Village Park Restaurant — 25 min

---

## Business Model

| Stream | Amount | Payer | Notes |
|---|---|---|---|
| Convenience fee | **RM12** per booking | Diner | Current hardcoded amount |
| Booking fee | **RM2** per booking | Diner | Current hardcoded amount |
| Food deposit | Sum of pre-order prices | Diner | Charged up front with the booking |
| Runner payout | **RM10** default | Platform | Plus **RM1** if diner is more than 10 minutes late after order |
| Platform commission | **RM4** per job | Deducted from diner fees | Current hardcoded amount |
| Runner deposit | RM50 refundable | Runner | Recorded as `held`. Not charged yet. |
| Featured placement | TBD | Restaurant | Later phase |

**Current unit economics per job:**
- Diner pays: RM12 + RM2 + food deposit
- Runner earns: RM10, or RM11 if the diner is late
- Platform keeps: RM4, before Stripe fees and any late-penalty adjustment
- 100 jobs/day → RM400/day gross platform revenue, before payment costs

The late-diner rule currently **adds RM1 to the runner payout**. It does not yet forfeit the diner food deposit.

---

## Core User Flows

### 1. Diner booking flow (current app)
```
[Login with email OTP]
  → [Choose Diner]
  → [Home: search / filter restaurants]
  → [Restaurant: party size + pre-order]
  → [Create booking: now → +1 hour]
  → [Pay with Stripe]
  → [Relay timeline]
  → [Runner assigned / holding table / food ordered]
  → [Scan QR or paste handoff code]
  → [Rate runner]
```

### 2. Runner job flow (current app)
```
[Login with email OTP]
  → [Choose Runner]
  → [Jobs: available list]
  → [Accept job with GPS]
  → [Active job map]
  → [Check in within 250 m]
  → [Mark seated]
  → [Upload receipt and mark ordered]
  → [Show QR + code]
  → [Job completes after diner handoff]
  → [Rate diner]
```

### 3. Handoff confirmation
- Runner sees a QR and a selectable handoff token.
- Diner scans the QR, or pastes the code on web where camera scan is unreliable.
- Backend checks the token, job status `ordered`, and that the caller is the diner or runner.
- Diner confirmation requires a token. After more than 10 minutes from `ordered_at`, late minutes are recorded and RM1 is added to payout.
- Booking and job both move to `completed`.
- `runner_payout` and `platform_commission` transactions are inserted as `pending`.

---

## Tech Stack

| Layer | Current choice | Notes |
|---|---|---|
| App | Flutter 3.x / Dart 3.14 | `package:material_ui` |
| Navigation | `go_router` 17.5.0 | Role redirects after login |
| State | Local `StatefulWidget` + `RoleCache` + `SessionController` | No Riverpod / Bloc yet |
| Backend client | `supabase_flutter` | Uses publishable / anon key from `.env` |
| Env | `flutter_dotenv` | `.env` is a Flutter asset and is gitignored |
| Auth | Supabase Auth email OTP | Local codes appear in Mailpit |
| Database | Supabase Postgres | RLS enabled |
| Server logic | RPCs + 3 Edge Functions | TypeScript / Deno |
| Payments | Stripe | Checkout on web, Payment Sheet on native |
| Maps | `google_maps_flutter` | Runner active job |
| Location | `geolocator` | Accept, check-in, 30s runner location pings |
| QR | `qr_flutter` + `mobile_scanner` | Show and scan handoff |
| Photos | `image_picker` | Gallery first, camera fallback |
| Browser checkout | `url_launcher` | Stripe Checkout redirect |
| Admin | None | Planned later |

**Not in the current app:** Riverpod, dio, retrofit, Billplz, Firebase Cloud Messaging, Next.js admin.

### Why this stack
- One Flutter app covers diner and runner.
- Supabase holds relational booking → job → transaction data.
- Edge Functions keep payment secrets off the client.
- A Node.js API can be added later if Edge Functions become too small. The data model can stay the same.

---

## UI / UX

The current UI is Grab-inspired:

- Green `#00B14F`, light gray background, white cards
- Login with diner / runner tiles
- Diner tabs: **Home**, **Activity**, **Account**
- Runner tabs: **Jobs**, **Account**
- Restaurant page with hero image, party size, quantity steppers, sticky checkout
- Booking page with GrabFood-style timeline and sticky pay button
- Runner jobs with prominent RM payout
- Active job with map, step list, and one bottom action
- Phone-width shell, max 480 px, for local web

Known UI limits:
- Queue time is a stored average, not a live estimate
- Restaurant cards use a shared stock photo
- Location header is hardcoded to **Klang Valley**
- Runner onboarding does not block job access
- Active job map on web depends on a Google Maps key and browser support

---

## Data Model

PostgreSQL via Supabase. Core tables:

```sql
users (
  id UUID PK → auth.users,
  phone TEXT UNIQUE,
  name TEXT,
  email TEXT,
  role TEXT CHECK (role IN ('diner','runner','admin')),
  created_at TIMESTAMPTZ
)

runner_profiles (
  user_id UUID PK → users,
  ic_number TEXT,
  ic_verified BOOLEAN DEFAULT FALSE,
  selfie_url TEXT,
  deposit_status TEXT CHECK (deposit_status IN ('none','held','refunded')),
  deposit_amount NUMERIC,
  rating_avg NUMERIC DEFAULT 0,
  jobs_completed INT DEFAULT 0,
  is_active BOOLEAN DEFAULT TRUE,
  last_lat NUMERIC,
  last_lng NUMERIC,
  last_location_at TIMESTAMPTZ
)

restaurants (
  id UUID PK,
  name TEXT,
  address TEXT,
  lat NUMERIC,
  lng NUMERIC,
  proxy_queuing_allowed BOOLEAN DEFAULT FALSE,
  consent_signed_at TIMESTAMPTZ,
  avg_queue_minutes INT,
  is_active BOOLEAN DEFAULT TRUE
)

menu_items (
  id UUID PK,
  restaurant_id UUID → restaurants,
  name TEXT,
  price NUMERIC,
  is_available BOOLEAN DEFAULT TRUE
)

bookings (
  id UUID PK,
  diner_id UUID → users,
  restaurant_id UUID → restaurants,
  slot_start TIMESTAMPTZ,
  slot_end TIMESTAMPTZ,
  party_size INT,
  preorder_items JSONB,          -- [{menu_item_id, qty}]
  convenience_fee NUMERIC,       -- currently 12
  booking_fee NUMERIC,           -- currently 2
  food_deposit NUMERIC,
  status TEXT CHECK (status IN (
    'pending_payment','paid','matching','runner_assigned',
    'runner_seated','handoff_pending','completed','cancelled','disputed'
  )),
  created_at TIMESTAMPTZ
)

jobs (
  id UUID PK,
  booking_id UUID → bookings,
  runner_id UUID → users,
  accepted_at TIMESTAMPTZ,
  checked_in_at TIMESTAMPTZ,
  seated_at TIMESTAMPTZ,
  ordered_at TIMESTAMPTZ,
  receipt_photo_url TEXT,
  handoff_token UUID,
  handoff_confirmed_at TIMESTAMPTZ,
  payout_amount NUMERIC,         -- currently 10
  commission_amount NUMERIC,     -- currently 4
  status TEXT CHECK (status IN (
    'available','accepted','checked_in','seated',
    'ordered','handoff_pending','completed','cancelled','disputed'
  ))
)

transactions (
  id UUID PK,
  job_id UUID → jobs,
  type TEXT CHECK (type IN (
    'diner_payment','escrow_hold','runner_payout',
    'platform_commission','deposit_hold','deposit_refund','refund'
  )),
  amount NUMERIC,
  status TEXT CHECK (status IN ('pending','succeeded','failed','refunded')),
  provider_ref TEXT,
  created_at TIMESTAMPTZ
)

ratings (
  id UUID PK,
  job_id UUID → jobs,
  from_user_id UUID → users,
  to_user_id UUID → users,
  score INT CHECK (score BETWEEN 1 AND 5),
  comment TEXT,
  created_at TIMESTAMPTZ
)
```

### Status mapping used by the app

| Moment | Booking status | Job status |
|---|---|---|
| Created | `pending_payment` | none |
| Stripe payment confirmed | `matching` | `available` |
| Runner accepts | `runner_assigned` | `accepted` |
| Runner checks in | `runner_assigned` | `checked_in` |
| Runner seated | `runner_assigned` | `seated` |
| Receipt uploaded / food ordered | `runner_seated` | `ordered` |
| Handoff confirmed | `completed` | `completed` |

`paid`, `handoff_pending`, `cancelled`, and `disputed` exist in the schema and are unused by the current client.

### Access rules that matter
- Diners read their own bookings.
- Runners can read bookings for `available` jobs and jobs assigned to them. This was added so job cards can show restaurant name, address, and party size.
- `mark_booking_paid` is service-role only. The Flutter app cannot call it directly.
- Receipts live in a private `receipts` bucket, path `{runner_id}/{job_id}.jpg`.

### Migrations
- `supabase/migrations/20261115103846_init_schema.sql` — tables, RLS, seed restaurants and menus
- `supabase/migrations/20261216020000_rpcs_and_phase1.sql` — email, runner location, handoff token, receipts bucket, RPCs
- `supabase/migrations/20261216120000_runner_booking_read.sql` — runners can read relevant bookings

---

## Backend: RPCs and Edge Functions

### RPCs used by the app
| RPC | Who | What it does |
|---|---|---|
| `create_booking` | Diner | Validates restaurant + menu, writes booking as `pending_payment` |
| `accept_job` | Runner | Assigns runner, sets booking `runner_assigned`, stores distance |
| `mark_checked_in` | Runner | Requires GPS within 250 m |
| `mark_seated` | Runner | `checked_in` → `seated` |
| `mark_food_ready` | Runner | Requires receipt path, `seated` → `ordered`, booking `runner_seated` |
| `confirm_handoff` | Diner or runner | Completes job, records late minutes, writes pending payout rows |
| `update_runner_location` | Runner | Saves last lat/lng |
| `mark_booking_paid` | Edge Functions only | Sets booking `matching`, creates available job, writes `diner_payment` |

### Edge Functions
| Function | Purpose |
|---|---|
| `create-payment` | Creates a Stripe PaymentIntent, or a Checkout Session when `checkout: true` |
| `confirm-payment` | Verifies PaymentIntent or Checkout Session, then calls `mark_booking_paid` |
| `stripe-webhook` | Handles `payment_intent.succeeded` when `STRIPE_WEBHOOK_SECRET` is set |

Web payment return URL shape:
`http://127.0.0.1:5173/#/diner/booking/{id}?session_id={CHECKOUT_SESSION_ID}`

Local functions must be served, not deployed:
```bash
supabase functions serve --env-file .env
```

---

## App Structure

```
q/
├── lib/
│   ├── main.dart
│   ├── app_router.dart
│   ├── supabase_config.dart
│   ├── core/
│   │   ├── theme.dart
│   │   ├── ui.dart
│   │   ├── session.dart
│   │   ├── role_cache.dart
│   │   ├── role_guard.dart
│   │   └── location_service.dart
│   └── features/
│       ├── auth/
│       │   ├── login_page.dart
│       │   └── role_select_page.dart
│       ├── diner/
│       │   ├── browse_page.dart
│       │   ├── activity_page.dart
│       │   ├── diner_shell.dart
│       │   ├── restaurant_page.dart
│       │   └── booking_page.dart
│       ├── runner/
│       │   ├── jobs_page.dart
│       │   ├── runner_shell.dart
│       │   └── runner_active_job_page.dart
│       └── shared/
│           └── rating_page.dart
├── supabase/
│   ├── migrations/
│   ├── functions/
│   │   ├── create-payment/
│   │   ├── confirm-payment/
│   │   └── stripe-webhook/
│   └── templates/magic_link.html
├── web/
├── macos/
├── android/
├── ios/
└── .env                  # local only, gitignored
```

**Role gating:** after login, `go_router` sends diners to `/diner/browse` and runners to `/runner/jobs`. A diner cannot open runner routes, and a runner cannot open diner routes.

**Current routes**
- `/login`
- `/role-select`
- `/diner/browse`
- `/diner/activity`
- `/diner/profile`
- `/diner/restaurant/:id`
- `/diner/booking/:id`
- `/runner/jobs`
- `/runner/profile`
- `/runner/active/:jobId`
- `/rate/:jobId`

---

## Payments

### Current flow
1. Diner creates a booking.
2. App calls `create-payment`.
3. Web opens Stripe Checkout. Native presents the Stripe Payment Sheet.
4. App calls `confirm-payment` with the Checkout Session or PaymentIntent.
5. Function verifies Stripe, then `mark_booking_paid` creates the runner job.

### What is charged today
`convenience_fee + booking_fee + food_deposit` in MYR.

### What is not built
- Billplz / FPX / DuitNow
- True escrow: food deposit is charged, not held separately
- Restaurant settlement
- Runner reimbursement for paying the restaurant
- Instant e-wallet payout
- Deposit collection or refund
- Refunds and cancellation

### Original MVP payment shortcut, still relevant
For the first live jobs, keep money movement simple:
- Diner pays the platform
- Runner pays the restaurant and uploads a receipt
- Platform pays the runner from a manual ledger
- `transactions` records every movement

---

## Trust & Safety

| Risk | Intended mitigation | Current app |
|---|---|---|
| Fake runners | IC + selfie + deposit | IC number can be saved. Selfie and real deposit are missing. Jobs are not gated. |
| Runner no-show | Deposit forfeiture, rating, reassignment | Not implemented |
| Diner late | 10-minute handoff window | Late minutes recorded. RM1 added to runner payout. Food deposit is not forfeited. |
| Table scalping | Written restaurant consent | Seed data sets `proxy_queuing_allowed = true`. No consent records. |
| Fake receipts | Photo + GPS + restaurant name | Photo required. No OCR or GPS stamp on the image. |
| Disputes | Photo + QR + GPS, then manual review | No dispute flow |
| Harassment | Report / block | Not implemented |

**Handoff rule to keep or change:** diner should arrive within 10 minutes of the runner ordering. The current code measures lateness from `ordered_at`, not from seated time.

---

## Restaurant Partnerships

This is still the make-or-break of the business. Do not launch without consent.

### Pitch
> We send you pre-paid, pre-ordered diners during peak hours. The kitchen can start when our runner sits. Faster turnover, guaranteed covers, fewer no-shows.

### What to get in writing
- Permission for proxy queuing
- Agreement that pre-orders from the app are accepted
- Handoff window, default 10 minutes
- Optional revenue share or featured placement

### Onboarding checklist per restaurant
- [ ] Consent form signed
- [ ] Menu and prices imported
- [ ] Queue baseline recorded
- [ ] Staff briefed on handoff
- [ ] Optional table-tent QR

Current seed restaurants are placeholders for local testing. They are not signed partners.

---

## Phase 1 Scope vs Built

**Goal:** prove the handoff works.

| Phase 1 item | Current state |
|---|---|
| Auth with diner + runner roles | Built with **email OTP** |
| Phone OTP | Not built |
| Restaurant list | Built with 3 seeded restaurants |
| Live queue estimate | Static average only |
| Slot picker | Not built. Booking is now + 1 hour. |
| Menu + pre-order | Built |
| Booking creation | Built |
| Payment | Built with **Stripe test**, not Billplz |
| Runner onboarding | Partial: IC number + deposit marked held |
| Job board + accept | Built |
| Nearby job matching | Location is captured. Jobs are not filtered by distance. |
| GPS check-in | Built, 250 m |
| Receipt photo | Built |
| QR handoff | Built, plus paste-code fallback for web |
| Ratings | Built |
| Manual payout ledger | Transaction rows only. No admin UI. Payouts stay pending. |
| Admin: disputes, payouts, restaurants | Not built |

### Still skipped on purpose
- Automated escrow
- In-app chat
- Push notifications
- Restaurant analytics dashboard
- Multi-city support

---

## Open Product Questions

Use these before the next build. The current app made temporary choices.

1. **When does the diner book?** Now-only, or real date/time slots?
2. **Is the product “skip the current queue” or “reserve a later table”?** The original idea included relay slots. The app currently books immediately.
3. **Who pays the restaurant?** Platform settlement, or runner pays and is reimbursed?
4. **What happens if the diner is late?** Extra runner payout, food deposit forfeit, both, or a grace window?
5. **Should runners be blocked until IC, selfie, and deposit are done?**
6. **Should jobs be limited to nearby runners?** Accept currently records distance and still allows the job.
7. **Is email OTP enough for Malaysia launch, or is phone OTP required?**
8. **Stripe, Billplz, or both at launch?**
9. **Should food be prepaid in full, or is a smaller deposit enough?**
10. **Does the runner stay until handoff, or can they leave after ordering?**
11. **What does the restaurant staff need to see?** Name, order, runner, diner arrival time?
12. **Manual MVP first, or keep improving this prototype?** The original plan was 20–50 WhatsApp jobs before relying on the app.
13. **Launch zone:** Mid Valley, Bangsar, PJ, or another cluster?
14. **Grab-like UI:** keep this direction, or simplify further for first field tests?

---

## Roadmap

### Phase 0 — Manual validation
- 20–50 real jobs in one zone
- 2–3 restaurant consent forms
- 10–15 runners
- Write down every friction point

### Phase 1 — Local MVP, current stage
- Flutter diner + runner app
- Supabase backend
- Stripe test payments
- Local web run
- Remaining Phase 1 work: phone OTP, Billplz, real runner verification, admin ledger, device GPS/camera/QR field test

### Phase 2 — Automation
- Escrow and payouts
- Push notifications
- Restaurant dashboard
- Dispute handling

### Phase 3 — Expansion
- Second zone
- Restaurant self-serve onboarding
- Featured placement
- Diner loyalty

---

## Launch Plan

### Zone criteria
- 3+ queue-heavy restaurants close together
- High foot traffic
- Public transport access
- At least one restaurant willing to sign consent

### Launch checklist
- [ ] 3 restaurant consent forms signed
- [ ] 10–15 runners verified and deposited
- [ ] Real menu data imported
- [ ] Payment flow tested end-to-end on a phone
- [ ] QR handoff tested in the restaurant
- [ ] Admin view for disputes and payouts
- [ ] WhatsApp support line
- [ ] Launch promo decided

### Phase 1 success criteria
- 200 completed jobs
- Dispute rate under 5%
- Runner no-show rate under 10%
- Average rating above 4.0 on both sides
- At least 1 restaurant renews for Phase 2

---

## Legal & Compliance (Malaysia)

> Not legal advice. Consult a Malaysian lawyer before launch.

- **Business registration:** SSM
- **Payments:** use a licensed provider. Do not hold customer funds at scale without review.
- **Runners:** independent contractors, with clear terms
- **PDPA:** IC numbers and selfies need consent, retention rules, and careful storage
- **Restaurant consent:** written agreement per venue
- **Food issues:** restaurant prepares the food; liability still needs to be clear
- **Consumer protection:** refund policy, dispute process, contact details

---

## Risks & Mitigations

| Risk | Severity | Mitigation |
|---|---|---|
| Restaurant revokes consent | High | Written consent; 3+ restaurants per zone |
| Runners no-show at peak | High | Deposit, rating penalty, backup pool |
| Diners late and food wasted | Medium | 10-minute window and a clear forfeit rule |
| Payment complexity | Medium | Manual ledger first |
| Regulatory payments issue | Medium | Licensed provider as merchant of record |
| Low density | High | One dense zone until 200 jobs |
| Prototype mistaken for launch product | High | Treat current app as a local proof of the handoff |

---

## Metrics to Track

**Liquidity**
- Jobs posted vs completed
- Time to match a runner
- Runner utilization

**Quality**
- Dispute rate
- Runner no-show rate
- Diner late rate
- Average rating both ways

**Unit economics**
- Revenue per job
- Runner payout per hour
- Payment fees per job
- Restaurant retention

**Growth**
- New diners / runners per week
- Repeat booking rate
- Restaurants onboarded

---

## Getting Started (Local Dev)

### Prerequisites
- Flutter SDK with Dart 3.14+
- Docker Desktop running
- Supabase CLI
- Stripe test keys
- Google Maps key if you want the runner map to render

### 1. Environment
Create `q/.env`. Do not commit it.

```
SUPABASE_URL=http://127.0.0.1:54321
SUPABASE_ANON_KEY=<local publishable or anon key>
GOOGLE_MAPS_API_KEY=<optional for local web>
STRIPE_SECRET_KEY=sk_test_...
STRIPE_PUBLISHABLE_KEY=pk_test_...
STRIPE_WEBHOOK_SECRET=whsec_...   # optional locally
```

Get local Supabase keys with:
```bash
cd /Users/karth1kkk/Documents/Q/q
supabase status -o env
```

Use `PUBLISHABLE_KEY` or `ANON_KEY` for `SUPABASE_ANON_KEY`.

### 2. Start backend
```bash
cd /Users/karth1kkk/Documents/Q/q
supabase start
supabase db reset
supabase functions serve --env-file .env
```

`supabase functions deploy` talks to a hosted project and needs `supabase login`. Local work uses `functions serve`.

### 3. Run the app locally
Work from the Flutter project folder:
```bash
cd /Users/karth1kkk/Documents/Q/q
flutter pub get
flutter run -d chrome --web-hostname=127.0.0.1 --web-port=5173
```

Open [http://127.0.0.1:5173](http://127.0.0.1:5173).

macOS is also available:
```bash
flutter run -d macos
```

### 4. Read the OTP email
Local Auth does not send real email. Open [http://127.0.0.1:54324](http://127.0.0.1:54324) and copy the 6-digit code.

### 5. Test payment
Use Stripe test card `4242 4242 4242 4242`, any future expiry, any CVC.

On web, Stripe Payment Sheet is unavailable. The app uses Checkout and returns to the booking page.

### 6. Useful URLs
| Service | URL |
|---|---|
| App | http://127.0.0.1:5173 |
| Supabase API | http://127.0.0.1:54321 |
| Studio | http://127.0.0.1:54323 |
| Mailpit | http://127.0.0.1:54324 |

### 7. Tests and checks
```bash
flutter analyze
flutter test
```

Current automated test: `RoleCache` stores and clears the active role.

### Local field-test notes
- Runner check-in needs GPS within 250 m of the seeded restaurant coordinates.
- Browser location permission must be allowed.
- Receipt upload uses the gallery picker on web.
- Handoff can be completed by pasting the runner code if QR scan is unavailable.
- Chrome Stripe initialization may log a plugin warning. Checkout still works.

---

## Manual MVP First

The original advice still stands if the idea is not yet proven in a real queue:

1. WhatsApp group for runners in one mall area
2. Google Form for diner booking and pre-order
3. DuitNow payment
4. Manual runner dispatch
5. Google Sheet for handoffs
6. Manual runner payout at end of day

That test answers queue times, no-shows, diner lateness, restaurant cooperation, and handoff friction. The current app can support those tests, and it does not replace them.

---

## Contributing / Next Work

This is a solo-founder project. Before adding more features:
1. Decide the open product questions above.
2. Keep Flutter + Supabase unless the idea changes.
3. Finish only the Phase 1 gaps that the chosen idea needs.
4. Test the handoff in one real restaurant cluster.

**Remember:** restaurant consent, runner reliability, and dense-zone liquidity matter more than extra screens.
