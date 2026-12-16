import { createClient } from "npm:@supabase/supabase-js@2";

function isLocalRequest() {
  const url = `${Deno.env.get("SUPABASE_URL") ?? ""} ${Deno.env.get("SUPABASE_DB_URL") ?? ""}`;
  return /127\.0\.0\.1|localhost|kong|host\.docker\.internal/.test(url);
}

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
    if (!isLocalRequest()) {
      return json({ error: "Restaurant confirmation skip is local-only" }, 403);
    }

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

    const { data: booking, error: bookingError } = await userClient
      .from("bookings")
      .select("id, diner_id, status")
      .eq("id", bookingId)
      .maybeSingle();
    if (bookingError || !booking) {
      return json({ error: "Booking not found" }, 404);
    }
    if (booking.diner_id !== userData.user.id) {
      return json({ error: "Forbidden" }, 403);
    }

    const admin = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );
    const { data, error } = await admin.rpc("skip_restaurant_confirmation", {
      p_booking_id: bookingId,
    });
    if (error) {
      return json({ error: error.message }, 500);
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
