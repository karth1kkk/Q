import Stripe from "npm:stripe";
import { createClient } from "npm:@supabase/supabase-js@2";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY")!);

Deno.serve(async (req) => {
  const signature = req.headers.get("stripe-signature");
  const webhookSecret = Deno.env.get("STRIPE_WEBHOOK_SECRET");
  if (!signature || !webhookSecret) {
    return new Response("Missing webhook signature", { status: 400 });
  }

  const body = await req.text();
  let event: Stripe.Event;
  try {
    event = await stripe.webhooks.constructEventAsync(body, signature, webhookSecret);
  } catch (error) {
    return new Response(`Invalid signature: ${error}`, { status: 400 });
  }

  const admin = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  if (event.type === "payment_intent.succeeded") {
    const intent = event.data.object as Stripe.PaymentIntent;
    const bookingId = intent.metadata?.booking_id;
    const { data: firstTime, error: eventError } = await admin.rpc("record_stripe_event", {
      p_event_id: event.id,
      p_event_type: event.type,
      p_booking_id: bookingId ?? null,
    });
    if (eventError) {
      return new Response(eventError.message, { status: 500 });
    }
    if (firstTime === false) {
      return new Response(JSON.stringify({ received: true, duplicate: true }), {
        headers: { "Content-Type": "application/json" },
      });
    }

    if (bookingId) {
      const { data: booking, error: bookingError } = await admin
        .from("bookings")
        .select("id, convenience_fee, booking_fee, food_deposit")
        .eq("id", bookingId)
        .maybeSingle();
      if (bookingError || !booking) {
        return new Response("Booking not found", { status: 500 });
      }
      const expectedAmount = Math.round(
        (Number(booking.convenience_fee) + Number(booking.booking_fee) + Number(booking.food_deposit)) * 100,
      );
      if (intent.amount !== expectedAmount || intent.currency !== "myr") {
        return new Response("Paid amount does not match booking", { status: 409 });
      }

      const { error } = await admin.rpc("mark_booking_paid", {
        p_booking_id: bookingId,
        p_provider_ref: intent.id,
        p_amount_sen: intent.amount,
      });
      if (error) {
        return new Response(error.message, { status: 500 });
      }
    }
  }

  return new Response(JSON.stringify({ received: true }), {
    headers: { "Content-Type": "application/json" },
  });
});
