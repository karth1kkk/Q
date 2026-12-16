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

    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      { global: { headers: { Authorization: authHeader } } },
    );

    const { data: userData, error: userError } = await supabase.auth.getUser();
    if (userError || !userData.user) {
      return json({ error: "Unauthorized" }, 401);
    }

    const { bookingId, checkout, successUrl, cancelUrl } = await req.json();
    if (!bookingId) {
      return json({ error: "bookingId is required" }, 400);
    }

    const { data: booking, error: bookingError } = await supabase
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
    if (booking.status !== "pending_payment") {
      return json({ error: "Booking is not awaiting payment" }, 409);
    }

    const amount = Math.round(
      (Number(booking.convenience_fee) + Number(booking.booking_fee) + Number(booking.food_deposit)) * 100,
    );

    if (checkout) {
      if (!successUrl || !cancelUrl) {
        return json({ error: "successUrl and cancelUrl are required for checkout" }, 400);
      }
      const session = await stripe.checkout.sessions.create({
        mode: "payment",
        success_url: successUrl,
        cancel_url: cancelUrl,
        metadata: { booking_id: booking.id, diner_id: booking.diner_id },
        payment_intent_data: {
          metadata: { booking_id: booking.id, diner_id: booking.diner_id },
        },
        line_items: [
          {
            quantity: 1,
            price_data: {
              currency: "myr",
              unit_amount: amount,
              product_data: { name: "Table Relay booking" },
            },
          },
        ],
      });
      return json({ checkoutUrl: session.url, sessionId: session.id, amount });
    }

    const paymentIntent = await stripe.paymentIntents.create({
      amount,
      currency: "myr",
      automatic_payment_methods: { enabled: true },
      metadata: { booking_id: booking.id, diner_id: booking.diner_id },
    });

    return json({
      clientSecret: paymentIntent.client_secret,
      paymentIntentId: paymentIntent.id,
      amount,
    });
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
