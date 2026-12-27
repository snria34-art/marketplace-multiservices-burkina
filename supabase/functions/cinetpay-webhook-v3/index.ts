// deno-lint-ignore no-import-prefix no-unversioned-import
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });

async function hmacHex(message: string, secret: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const buf = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(message),
  );
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function secretKey(): string {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed.default) return parsed.default;
    } catch (_) {
      // Ignore malformed optional key configuration and use the fallback.
    }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

Deno.serve(async (req: Request) => {
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const adminKey = secretKey();
  const apiKey = Deno.env.get("CINETPAY_API_KEY") ?? "";
  const siteId = Deno.env.get("CINETPAY_SITE_ID") ?? "";
  const secret = Deno.env.get("CINETPAY_SECRET_KEY") ?? "";
  if (!url || !adminKey || !apiKey || !siteId || !secret) {
    return json({ error: "cinetpay_not_configured" }, 503);
  }

  if (req.method === "GET") return new Response("ok", { status: 200 });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const raw = await req.text();
  const form = new URLSearchParams(raw);
  const site = form.get("cpm_site_id") ?? "";
  const transactionId = form.get("cpm_trans_id") ?? "";
  if (!site || !transactionId || site !== siteId) {
    return json({ error: "invalid_notification" }, 400);
  }

  const received = req.headers.get("x-token") ?? "";
  const ordered = [
    "cpm_site_id",
    "cpm_trans_id",
    "cpm_trans_date",
    "cpm_amount",
    "cpm_currency",
    "signature",
    "payment_method",
    "cel_phone_num",
    "cpm_phone_prefixe",
    "cpm_language",
    "cpm_version",
    "cpm_payment_config",
    "cpm_page_action",
    "cpm_custom",
    "cpm_designation",
    "cpm_error_message",
  ].map((name) => form.get(name) ?? "").join("");
  const expected = await hmacHex(ordered, secret);
  if (!received || !constantTimeEqual(expected, received)) {
    return json({ error: "invalid_signature" }, 401);
  }

  const supabase = createClient(url, adminKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let lookup = await supabase
    .from("payments")
    .select("id,amount,currency,provider,status")
    .eq("provider", "CINETPAY")
    .eq("provider_reference", transactionId)
    .limit(1)
    .maybeSingle();

  // Tentative déjà refusée puis relancée : chaque référence refusée est notée
  // dans payment_events (ATTEMPT_FAILED). Une confirmation tardive d'une de
  // ces tentatives est ainsi encore comptée, même si le client a changé
  // d'opérateur depuis.
  let staleAttempt = false;
  if (!lookup.error && !lookup.data) {
    const { data: events } = await supabase
      .from("payment_events")
      .select("payment_id")
      .eq("event_type", "ATTEMPT_FAILED")
      .eq("provider_reference", transactionId)
      .limit(1);
    const stalePaymentId = events?.[0]?.payment_id;
    if (stalePaymentId) {
      staleAttempt = true;
      lookup = await supabase
        .from("payments")
        .select("id,amount,currency,provider,status")
        .eq("id", stalePaymentId)
        .limit(1)
        .maybeSingle();
    }
  }

  if (lookup.error || !lookup.data) {
    return json({ error: "payment_not_found" }, 404);
  }
  const payment = lookup.data as Record<string, unknown>;
  if (!staleAttempt && String(payment.provider) !== "CINETPAY") {
    return json({ error: "provider_invalid" }, 409);
  }

  const verify = await fetch(
    "https://api-checkout.cinetpay.com/v2/payment/check",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "User-Agent": "Marketplace-Multiservices-Burkina/1.0",
      },
      body: JSON.stringify({
        apikey: apiKey,
        site_id: siteId,
        transaction_id: transactionId,
      }),
    },
  );
  const checked = await verify.json().catch(() => null);
  if (!verify.ok || !checked) {
    return json({ error: "cinetpay_verification_failed" }, 502);
  }

  const data = (checked.data ?? {}) as Record<string, unknown>;
  const providerAmount = Number(data.amount);
  const providerCurrency = String(data.currency ?? "");
  if (
    !Number.isFinite(providerAmount) ||
    providerAmount !== Number(payment.amount) ||
    providerCurrency !== "XOF"
  ) {
    return json({ error: "payment_amount_mismatch" }, 409);
  }

  const providerStatus = String(data.status ?? "").toUpperCase();
  let internalStatus: "SUCCEEDED" | "FAILED" | "PROCESSING";
  let eventType: string;
  if (String(checked.code ?? "") === "00" && providerStatus === "ACCEPTED") {
    internalStatus = "SUCCEEDED";
    eventType = "cinetpay.accepted";
  } else if (providerStatus === "WAITING_FOR_CUSTOMER") {
    internalStatus = "PROCESSING";
    eventType = "cinetpay.waiting_for_customer";
  } else if (providerStatus === "REFUSED") {
    internalStatus = "FAILED";
    eventType = "cinetpay.refused";
  } else {
    internalStatus = "PROCESSING";
    eventType = "cinetpay." + (providerStatus || "pending").toLowerCase();
  }

  const providerReference = transactionId;

  // Ancienne tentative déjà refusée : seule une confirmation de paiement compte.
  // Un « en attente » ou un refus tardif ne doit pas toucher la tentative en
  // cours ni la commande.
  if (staleAttempt && internalStatus !== "SUCCEEDED") {
    return json({ ok: true, status: "IGNORED" }, 200);
  }

  // Paiement refusé (code faux, solde insuffisant, client qui refuse) : la
  // commande reste à payer, le client peut réessayer ou changer de moyen.
  // L'annulation automatique se fait seulement à la fin du délai de paiement.
  if (internalStatus === "FAILED") {
    const { data: reset, error: resetError } = await supabase.rpc(
      "mobile_money_reset_attempt",
      {
        p_payment_id: payment.id,
        p_reference: providerReference,
        p_reason: "operator_refused",
      },
    );
    if (resetError) return json({ error: "payment_event_processing_failed" }, 409);
    // Refus déjà traité, ou d'une ancienne tentative alors qu'une autre est en
    // cours, ou commande déjà annulée : rien à faire, surtout pas d'annulation.
    return json({ ok: true, status: reset === true ? "RETRYABLE" : "IGNORED" }, 200);
  }

  const { error } = await supabase.rpc("process_payment_event", {
    p_payment_id: payment.id,
    p_event_type: eventType,
    p_status: internalStatus,
    p_provider_reference: providerReference,
    p_amount: providerAmount,
    p_payload: data,
  });
  if (error) return json({ error: "payment_event_processing_failed" }, 409);

  return json({ ok: true, status: internalStatus }, 200);
});
