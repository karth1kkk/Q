# Table Relay pilot SOPs

These procedures are for a small Klang Valley pilot. They do not change pricing, and they do not treat sample venues as partners.

Current local sample venues:

- Oriental Kopi (Mid Valley)
- Village Park Restaurant
- Nasi Kandar Pelita

All three are labelled samples. None has written consent recorded. A live pilot starts only after one restaurant signs a written procedure.

Local ops sign-in: `ops.e2e@example.com`. Do not promote a personal diner or runner account to admin.

## Before the first live request

1. Choose one restaurant that has agreed in writing.
2. Record the approved Queue Relay and/or Pre-order Relay procedure in Operations → Restaurants → Edit handoff procedure.
3. Confirm runner permission, confirmation requirement, and party-size limit with the restaurant.
4. Record written consent in Operations only after the signed copy is on file.
5. Keep every other venue paused or labelled as a sample.
6. Verify each runner IC before the first live job. Deactivate a runner who should not take work.
7. Keep Stripe in test mode until a separate go-live decision.

## Operations SOP

1. Sign in at `/ops`.
2. Queue: call or message the restaurant, then Confirm or Cannot fulfil. A diner payment waits here when confirmation is required.
3. Bookings: watch live relays. Do not share a handoff code. Diners and assigned runners see their own codes.
4. If the restaurant cannot take the request, mark Cannot fulfil and process the refund from Money.
5. Refunds: process pending refunds the same day. If Stripe rejects a test reference, mark the outcome and tell the diner.
6. Disputes: read the diner and runner notes. Refund diner only when the relay failed. Uphold runner only when the handoff completed under the restaurant procedure.
7. Payouts: after a completed or payable job, mark the runner payout reconciled. This updates the internal ledger. It does not send a bank transfer.
8. Pause a restaurant immediately if staff withdraw consent, refuse runners, or the procedure changes.

## Runner SOP

1. Complete profile details and wait for IC verification.
2. Accept only jobs you can reach. Arrive inside the quoted window.
3. Follow the restaurant procedure. Do not jump a queue, argue with staff, or promise a table the restaurant has not approved.
4. Check in at the restaurant, then follow Queue Relay or Pre-order Relay steps on the job card.
5. Upload the receipt when the procedure requires proof of order or payment.
6. Show the handoff code only to the booked diner.
7. If the restaurant refuses, report it from the job. Do not invent a substitute venue.
8. If the diner does not arrive, wait the no-show window, then mark no-show.
9. Release a job only before check-in, and only if you cannot continue.

## Diner support SOP

1. Quote the service fee as RM14 plus any prepaid food. Do not offer a different price.
2. Explain that payment waits for restaurant confirmation when the venue requires it.
3. Tell the diner to arrive when the app says the handoff is ready, and to follow the restaurant procedure.
4. Cancellation before runner check-in can start a refund. After check-in, use dispute or restaurant-refusal flow.
5. Never send a handoff code over chat. The diner confirms arrival in the app.

## Device check before a pilot day

- Web: diner browse, restaurant, booking, activity; runner jobs; ops queue.
- Phone-sized width: login, browse, booking timeline, runner job card.
- Location permission denied: runner list still loads; accept asks for location.
- Camera denied: diner can still type the handoff code.
- Offline: the app shows a retry message instead of a raw exception.

## What this pilot does not include

- Grab or other marketplace integrations
- Live bank payouts
- Collected runner deposits
- Unapproved restaurants
- Production deploy
