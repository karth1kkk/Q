import Stripe from "npm:stripe";
import { createClient } from "npm:@supabase/supabase-js@2";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY")!);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      },
    });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return json({ error: "Missing authorization" }, 401);
    }

    const userClient = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      { global: { headers: { Authorization: authHeader } } },
    );
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) {
      return json({ error: "Unauthorized" }, 401);
    }

    const { bookingId, paymentIntentId, sessionId, skipRestaurantConfirmation } = await req.json();
    if (!bookingId || (!paymentIntentId && !sessionId)) {
      return json({ error: "bookingId and paymentIntentId or sessionId are required" }, 400);
    }

    const { data: booking, error: bookingError } = await userClient
      .from("bookings")
      .select("id, diner_id, convenience_fee, booking_fee, food_deposit, status")
      .eq("id", bookingId)
      .maybeSingle();
    if (bookingError || !booking) {
      return json({ error: "Booking not found" }, 404);
    }
    if (booking.diner_id !== userData.user.id) {
      return json({ error: "Forbidden" }, 403);
    }

    const expectedAmount = Math.round(
      (Number(booking.convenience_fee) + Number(booking.booking_fee) + Number(booking.food_deposit)) * 100,
    );

    let intentId = paymentIntentId as string | undefined;
    if (!intentId && sessionId) {
      const session = await stripe.checkout.sessions.retrieve(sessionId);
      if (session.metadata?.booking_id !== bookingId || session.metadata?.diner_id !== userData.user.id) {
        return json({ error: "Checkout session does not match this booking" }, 403);
      }
      if (session.payment_status !== "paid") {
        return json({ error: "Payment is not complete" }, 409);
      }
      if (session.amount_total !== expectedAmount || session.currency !== "myr") {
        return json({ error: "Paid amount does not match this booking" }, 409);
      }
      intentId = typeof session.payment_intent === "string"
        ? session.payment_intent
        : session.payment_intent?.id;
    }

    if (!intentId) {
      return json({ error: "Payment intent not found" }, 404);
    }

    const intent = await stripe.paymentIntents.retrieve(intentId);
    if (intent.status !== "succeeded") {
      return json({ error: "Payment is not complete" }, 409);
    }
    if (intent.metadata?.booking_id !== bookingId || intent.metadata?.diner_id !== userData.user.id) {
      return json({ error: "Payment does not match this booking" }, 403);
    }
    if (intent.amount !== expectedAmount || intent.currency !== "myr") {
      return json({ error: "Paid amount does not match this booking" }, 409);
    }

    const admin = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );
    const { data, error } = await admin.rpc("mark_booking_paid", {
      p_booking_id: bookingId,
      p_provider_ref: intent.id,
      p_amount_sen: intent.amount,
    });
    if (error) {
      return json({ error: error.message }, 500);
    }

    const supabaseUrl = `${Deno.env.get("SUPABASE_URL") ?? ""} ${Deno.env.get("SUPABASE_DB_URL") ?? ""}`;
    const local = /127\.0\.0\.1|localhost|kong|host\.docker\.internal/.test(supabaseUrl);
    if (skipRestaurantConfirmation === true && local && data?.status === "awaiting_restaurant") {
      const { data: skipped, error: skipError } = await admin.rpc("skip_restaurant_confirmation", {
        p_booking_id: bookingId,
      });
      if (skipError) {
        return json({ error: skipError.message }, 500);
      }
      return json(skipped);
    }
    return json(data);
  } catch (error) {
    return json({ error: String(error) }, 500);
  }
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Access-Control-Allow-Origin": "*",
    },
  });
}
