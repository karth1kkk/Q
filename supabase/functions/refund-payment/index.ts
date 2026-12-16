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

    const { bookingId } = await req.json();
    if (!bookingId) {
      return json({ error: "bookingId is required" }, 400);
    }

    const admin = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    const { data: booking, error: bookingError } = await admin
      .from("bookings")
      .select("id, diner_id, status, refund_status, convenience_fee, booking_fee, food_deposit")
      .eq("id", bookingId)
      .maybeSingle();
    if (bookingError || !booking) {
      return json({ error: "Booking not found" }, 404);
    }

    const { data: actor } = await admin.from("users").select("role").eq("id", userData.user.id).maybeSingle();
    if (booking.diner_id !== userData.user.id && actor?.role !== "admin") {
      return json({ error: "Forbidden" }, 403);
    }
    if (!["cancelled", "cannot_fulfil", "no_show"].includes(booking.status)) {
      return json({ error: "Refunds are available only after the booking is closed" }, 409);
    }
    if (booking.refund_status === "refunded") {
      return json({ booking_id: booking.id, refund_status: "refunded", duplicate: true });
    }
    if (booking.refund_status !== "pending") {
      return json({ error: "This booking has no pending refund" }, 409);
    }

    const { data: payment } = await admin
      .from("transactions")
      .select("provider_ref, amount, status")
      .eq("booking_id", bookingId)
      .eq("type", "diner_payment")
      .eq("status", "succeeded")
      .maybeSingle();

    if (!payment?.provider_ref) {
      await admin.rpc("mark_refund_result", {
        p_booking_id: bookingId,
        p_refund_status: "failed",
      });
      return json({ error: "No collected payment was found for this booking" }, 409);
    }

    const providerRef = payment.provider_ref as string;
    const refund = providerRef.startsWith("cs_")
      ? await (async () => {
          const session = await stripe.checkout.sessions.retrieve(providerRef);
          const intentId = typeof session.payment_intent === "string"
            ? session.payment_intent
            : session.payment_intent?.id;
          if (!intentId) {
            throw new Error("Checkout session has no payment intent");
          }
          return stripe.refunds.create({ payment_intent: intentId }, { idempotencyKey: `refund_${bookingId}` });
        })()
      : await stripe.refunds.create({
          payment_intent: providerRef,
        }, { idempotencyKey: `refund_${bookingId}` });

    const amount = Number(booking.convenience_fee) + Number(booking.booking_fee) + Number(booking.food_deposit);
    const { data, error } = await admin.rpc("mark_refund_result", {
      p_booking_id: bookingId,
      p_refund_status: refund.status === "succeeded" || refund.status === "pending" ? "refunded" : "failed",
      p_provider_ref: refund.id,
      p_amount: amount,
    });
    if (error) {
      return json({ error: error.message }, 500);
    }
    return json({ ...data, refund_id: refund.id, processor_status: refund.status });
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
