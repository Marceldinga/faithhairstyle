import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function ownerAuthorized(jwt: any): boolean {
  const role =
    jwt?.app_metadata?.role?.toString().toLowerCase();
  const roles = jwt?.app_metadata?.roles;
  return role === "owner" ||
    role === "admin" ||
    (Array.isArray(roles) &&
      roles.some((value: unknown) =>
        ["owner", "admin"].includes(
          value?.toString().toLowerCase() ?? "",
        ),
      ));
}

function firstName(name?: string): string {
  const cleaned = (name ?? "").trim();
  return cleaned ? cleaned.split(/\s+/)[0] : "there";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return new Response(
      JSON.stringify({ error: "Method not allowed" }),
      { status: 405, headers: corsHeaders },
    );
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey =
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !serviceRoleKey) {
    return new Response(
      JSON.stringify({ error: "Server configuration missing" }),
      { status: 500, headers: corsHeaders },
    );
  }

  const authorization = req.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return new Response(
      JSON.stringify({ error: "Authentication required" }),
      { status: 401, headers: corsHeaders },
    );
  }

  const supabase = createClient(
    supabaseUrl,
    serviceRoleKey,
    {
      auth: {
        persistSession: false,
        autoRefreshToken: false,
      },
    },
  );

  const token = authorization.replace("Bearer ", "").trim();
  const {
    data: { user },
    error: authError,
  } = await supabase.auth.getUser(token);

  if (authError || !user || !ownerAuthorized(user)) {
    return new Response(
      JSON.stringify({ error: "Owner authorization required" }),
      { status: 403, headers: corsHeaders },
    );
  }

  try {
    const { data: scheduledCount, error: scheduleError } =
      await supabase.rpc("schedule_customer_followups");
    if (scheduleError) throw scheduleError;

    const now = new Date();
    const hour = now.getHours();

    const { data: settings } = await supabase
      .from("followup_settings")
      .select("*")
      .eq("id", true)
      .maybeSingle();

    const providerEnabled =
      Deno.env.get("FOLLOWUP_LIVE_MESSAGING_ENABLED") === "true";

    let prepared = 0;

    if (settings?.enabled === true &&
      hour >= (settings.start_hour ?? 9) &&
      hour <= (settings.end_hour ?? 19)) {
      const { data: messages } = await supabase
        .from("followup_messages")
        .select(`
          *,
          customer_preferences(*),
          bookings(*)
        `)
        .eq("status", "scheduled")
        .lte("scheduled_at", now.toISOString())
        .limit(100);

      for (const message of messages ?? []) {
        const customer = message.customer_preferences;
        const booking = message.bookings;
        const name = firstName(customer?.customer_name);
        let service = "your previous salon service";

        if (booking?.service_id) {
          const { data: serviceRow } = await supabase
            .from("services")
            .select("name")
            .eq("id", booking.service_id)
            .maybeSingle();
          service = serviceRow?.name?.trim() || service;
        }

        const text =
          `Hi ${name}! It has been three weeks since ${service}. ` +
          `How is your hairstyle holding up? Would you like to ` +
          `refresh or renew it this week? Reply READY, NOT NOW, or STOP.`;

        await supabase
          .from("followup_messages")
          .update({
            message: text,
            status: providerEnabled ? "sending" : "scheduled",
            updated_at: now.toISOString(),
          })
          .eq("id", message.id);

        prepared += 1;

        if (!providerEnabled) {
          continue;
        }

        // Paid provider integrations are intentionally not activated.
        // Configure SMS, WhatsApp, email, or push separately after
        // the owner approves a provider and credentials.
        await supabase
          .from("followup_messages")
          .update({
            status: "paused",
            failure_reason:
              "Live messaging is disabled until a provider is configured.",
            updated_at: new Date().toISOString(),
          })
          .eq("id", message.id);
      }
    }

    return new Response(
      JSON.stringify({
        scheduled: scheduledCount ?? 0,
        prepared,
        liveMessagingEnabled: providerEnabled,
      }),
      {
        status: 200,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
        },
      },
    );
  } catch (error) {
    console.error("FOLLOWUP PROCESSOR ERROR:", error);
    return new Response(
      JSON.stringify({ error: "Could not process follow-ups" }),
      {
        status: 500,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
        },
      },
    );
  }
});
