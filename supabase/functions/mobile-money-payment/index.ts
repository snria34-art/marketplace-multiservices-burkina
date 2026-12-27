// Paiement mobile depuis l'App : Orange Money, Moov Money, Wave.
//
// Une seule porte d'entrée pour l'App :
//   { action: "options" }                                  -> moyens ouverts
//   { action: "start", order_id, operator, phone, otp? }   -> lance une tentative
//   { action: "status", order_id }                         -> où en est le paiement
//   { action: "cancel", order_id }                         -> arrête la tentative
//
// Le branchement réel (CinetPay pour Orange et Moov, Wave Checkout pour Wave)
// reprend les fonctions déjà en place ; leurs clés restent dans les secrets
// Supabase. Le MODE TEST (secret MOBILE_MONEY_SIMULATION=on) simule les
// opérateurs sans aucun argent ; il est refusé sur le projet en ligne.
//
// Le client ne voit jamais de clé, ni le numéro complet enregistré.

// deno-lint-ignore no-import-prefix no-unversioned-import
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";
import {
  type AttemptOutcome,
  flowFor,
  type Flow,
  type Gateway,
  gatewayFor,
  MAX_FAILED_ATTEMPTS,
  normalizeBurkinaPhone,
  normalizeOtp,
  type Operator,
  OPERATORS,
  parseOperator,
  phoneHint,
  simulationEnabled,
  simulationOutcome,
  simulationStartError,
  waitMessage,
} from "./logic.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "content-type": "application/json", "cache-control": "no-store" },
  });
}

function publishableKey(): string {
  const raw = Deno.env.get("SUPABASE_PUBLISHABLE_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed.default) return parsed.default;
    } catch (_) {
      // Configuration facultative mal formée : on prend la clé de repli.
    }
  }
  return Deno.env.get("SUPABASE_ANON_KEY") ?? "";
}

function secretKey(): string {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed.default) return parsed.default;
    } catch (_) {
      // idem
    }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

type Payment = {
  id: string;
  order_id: string;
  provider: string;
  provider_reference: string | null;
  amount: number;
  currency: string;
  status: string;
  metadata: Record<string, unknown>;
};

type Ctx = {
  url: string;
  auth: string;
  anonKey: string;
  user: SupabaseClient; // droits du client (contrôles de propriété)
  admin: SupabaseClient; // droits serveur (lecture et événements)
};

// ------------------------------------------------------------------ Lecture

async function ownedPayment(ctx: Ctx, orderId: string): Promise<Payment | null> {
  // get_customer_payment_status ne renvoie rien si la commande n'est pas au client.
  const { data, error } = await ctx.user.rpc("get_customer_payment_status", { p_order_id: orderId });
  if (error) throw new Error("payment_lookup_failed");
  if (!Array.isArray(data) || data.length === 0) return null;
  const id = String((data[0] as Record<string, unknown>).payment_id);
  const row = await ctx.admin
    .from("payments")
    .select("id,order_id,provider,provider_reference,amount,currency,status,metadata")
    .eq("id", id)
    .maybeSingle();
  if (row.error || !row.data) return null;
  const p = row.data as Payment;
  return { ...p, amount: Number(p.amount), metadata: (p.metadata ?? {}) as Record<string, unknown> };
}

async function ownedOrder(ctx: Ctx, orderId: string): Promise<{ status: string; total: number } | null> {
  const { data: who } = await ctx.user.auth.getUser();
  const userId = who?.user?.id;
  if (!userId) return null;
  const row = await ctx.admin
    .from("orders")
    .select("status,total,customer_id")
    .eq("id", orderId)
    .maybeSingle();
  if (row.error || !row.data || row.data.customer_id !== userId) return null;
  return { status: String(row.data.status), total: Number(row.data.total) };
}

function operatorOf(p: Payment | null): Operator | null {
  if (!p) return null;
  return parseOperator(p.metadata.operator) ?? parseOperator(p.provider);
}

async function state(ctx: Ctx, orderId: string) {
  const order = await ownedOrder(ctx, orderId);
  if (!order) return null;
  const p = await ownedPayment(ctx, orderId);
  const m = p?.metadata ?? {};
  return {
    order_id: orderId,
    order_status: order.status,
    amount: p?.amount ?? order.total,
    currency: "XOF",
    payment_id: p?.id ?? null,
    status: p?.status ?? "NONE",
    operator: operatorOf(p),
    flow: (m.flow as Flow | undefined) ?? null,
    next_action: p?.status === "PROCESSING" ? (m.next_action ?? null) : null,
    phone_hint: typeof m.phone_hint === "string" ? m.phone_hint : null,
    last_error: p?.status === "PENDING" || p?.status === "FAILED" ? (m.last_error ?? null) : null,
    failed_attempts: Number(m.failed_attempts ?? 0),
    test_mode: m.gateway === "SIMULATION",
  };
}

// -------------------------------------------------------------- Événements

async function settle(ctx: Ctx, p: Payment, outcome: AttemptOutcome): Promise<void> {
  const ref = p.provider_reference ?? "";
  if (outcome.state === "PENDING" || !ref) return;
  if (outcome.state === "SUCCEEDED") {
    const { error } = await ctx.admin.rpc("process_payment_event", {
      p_payment_id: p.id,
      p_event_type: "MOBILE_MONEY_SUCCEEDED",
      p_status: "SUCCEEDED",
      p_provider_reference: ref,
      p_amount: p.amount,
      p_provider_event_id: ref + ":succeeded",
      p_payload: { operator: operatorOf(p), gateway: p.metadata.gateway ?? null },
    });
    if (error) throw new Error("payment_settle_failed");
    return;
  }
  // Échec chez l'opérateur : la commande reste à payer, le client peut réessayer.
  const { error } = await ctx.admin.rpc("mobile_money_reset_attempt", {
    p_payment_id: p.id,
    p_reference: ref,
    p_reason: outcome.reason,
  });
  if (error) throw new Error("payment_reset_failed");
}

// ---------------------------------------------------------------- Adaptateurs

type StartInput = { orderId: string; operator: Operator; phone: string; otp: string | null };
type Started = { reference: string; nextAction: Record<string, unknown> };

/** Mode test : aucun appel externe, aucun argent. */
async function startSimulation(ctx: Ctx, input: StartInput): Promise<Started | Response> {
  const refusal = simulationStartError(input.operator, input.otp);
  if (refusal === "otp_required") return json({ error: "otp_required" }, 422);
  if (refusal) return json({ error: "declined", reason: refusal }, 402);
  const reference = "SIM-" + crypto.randomUUID().replaceAll("-", "").slice(0, 20).toUpperCase();
  return {
    reference,
    nextAction: { type: "WAIT", message: waitMessage(input.operator, flowFor(input.operator, "SIMULATION")!) },
  };
}

/**
 * Page de paiement hébergée (CinetPay pour Orange/Moov, Wave Checkout pour
 * Wave) : on reprend la fonction existante, avec les droits du client, qui
 * crée elle-même l'intention et la référence. Le webhook confirme ensuite.
 */
async function startHosted(
  ctx: Ctx,
  gateway: Gateway,
  input: StartInput,
): Promise<Response> {
  const fn = gateway === "WAVE_HOSTED"
    ? "create-wave-payment-session-v3"
    : "create-cinetpay-payment-session-v3";
  const body = gateway === "WAVE_HOSTED"
    ? { order_id: input.orderId }
    : { order_id: input.orderId, provider: "CINETPAY" };
  const res = await fetch(`${ctx.url}/functions/v1/${fn}`, {
    method: "POST",
    headers: { Authorization: ctx.auth, apikey: ctx.anonKey, "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  const data = await res.json().catch(() => null) as Record<string, unknown> | null;
  const checkoutUrl = String(data?.checkout_url ?? "").trim();
  let safe = false;
  try {
    const u = new URL(checkoutUrl);
    safe = u.protocol === "https:" && !u.username && !u.password;
  } catch (_) {
    safe = false;
  }
  if (!res.ok || !safe) {
    return json({ error: String(data?.error ?? "gateway_unavailable") }, res.status === 503 ? 503 : 502);
  }
  // Mémorise l'opérateur choisi et l'action à faire, pour l'écran d'attente.
  const paymentId = String(data?.payment_id ?? "");
  if (paymentId) {
    const row = await ctx.admin.from("payments").select("metadata").eq("id", paymentId).maybeSingle();
    const metadata = { ...(row.data?.metadata ?? {}) } as Record<string, unknown>;
    await ctx.admin.from("payments").update({
      metadata: {
        ...metadata,
        operator: input.operator,
        flow: "REDIRECT",
        phone_hint: phoneHint(input.phone),
        next_action: { type: "REDIRECT", url: checkoutUrl, message: waitMessage(input.operator, "REDIRECT") },
      },
    }).eq("id", paymentId).eq("status", "PROCESSING");
  }
  return json({ ...(await state(ctx, input.orderId)), next_action: { type: "REDIRECT", url: checkoutUrl } });
}

/** Résultat actuel d'une tentative en cours, demandé au prestataire. */
function pollOutcome(p: Payment): AttemptOutcome {
  if (p.metadata.gateway === "SIMULATION") {
    const started = new Date(String(p.metadata.started_at ?? ""));
    const phone = String(p.metadata.sim_phone ?? "");
    if (Number.isNaN(started.getTime()) || !phone) return { state: "FAILED", reason: "operator_error" };
    return simulationOutcome(phone, started, new Date());
  }
  // Pages hébergées : c'est le webhook signé du prestataire qui confirme.
  return { state: "PENDING" };
}

// ------------------------------------------------------------------ Actions

function options() {
  const env = { get: (n: string) => Deno.env.get(n) };
  const testMode = simulationEnabled(env);
  return json({
    test_mode: testMode,
    operators: OPERATORS.map((code) => {
      const gateway = gatewayFor(code, env);
      return { code, available: gateway !== "NONE", flow: flowFor(code, gateway) };
    }),
  });
}

async function start(ctx: Ctx, body: Record<string, unknown>): Promise<Response> {
  const orderId = String(body.order_id ?? "").trim();
  const operator = parseOperator(body.operator);
  const phone = normalizeBurkinaPhone(body.phone);
  const otp = body.otp == null || body.otp === "" ? null : normalizeOtp(body.otp);
  if (!orderId) return json({ error: "order_required" }, 400);
  if (!operator) return json({ error: "operator_invalid" }, 400);
  if (!phone) return json({ error: "phone_invalid" }, 400);
  if (body.otp != null && body.otp !== "" && !otp) return json({ error: "otp_format_invalid" }, 400);

  const env = { get: (n: string) => Deno.env.get(n) };
  const gateway = gatewayFor(operator, env);
  if (gateway === "NONE") return json({ error: "operator_not_configured" }, 503);

  const order = await ownedOrder(ctx, orderId);
  if (!order) return json({ error: "order_not_owned" }, 404);
  if (order.status !== "PENDING_PAYMENT") return json({ error: "order_not_payable", order_status: order.status }, 409);

  const current = await ownedPayment(ctx, orderId);
  if (current?.status === "PROCESSING") {
    // Une tentative est déjà en cours : on ne relance pas, pour ne jamais payer deux fois.
    return json({ ...(await state(ctx, orderId)), already_running: true });
  }
  if (Number(current?.metadata.failed_attempts ?? 0) >= MAX_FAILED_ATTEMPTS) {
    return json({ error: "too_many_attempts" }, 429);
  }

  if (gateway === "CINETPAY_HOSTED" || gateway === "WAVE_HOSTED") {
    return await startHosted(ctx, gateway, { orderId, operator, phone, otp });
  }

  const intent = await ctx.user.rpc("create_payment_intent", { p_order_id: orderId, p_provider: operator });
  if (intent.error) return json({ error: "payment_operation_failed" }, 409);
  const paymentId = String(intent.data);

  const started = await startSimulation(ctx, { orderId, operator, phone, otp });
  if (started instanceof Response) return started;

  const prepare = await ctx.user.rpc("prepare_payment_processing", {
    p_payment_id: paymentId,
    p_provider_reference: started.reference,
    p_metadata: {
      gateway,
      operator,
      flow: flowFor(operator, gateway),
      phone_hint: phoneHint(phone),
      // Le numéro complet n'est gardé qu'en mode test (pour choisir le scénario).
      sim_phone: phone,
      started_at: new Date().toISOString(),
      next_action: started.nextAction,
    },
  });
  if (prepare.error) return json({ error: "payment_processing_failed" }, 409);
  return json(await state(ctx, orderId));
}

async function status(ctx: Ctx, body: Record<string, unknown>): Promise<Response> {
  const orderId = String(body.order_id ?? "").trim();
  if (!orderId) return json({ error: "order_required" }, 400);
  const p = await ownedPayment(ctx, orderId);
  if (p?.status === "PROCESSING") await settle(ctx, p, pollOutcome(p));
  const s = await state(ctx, orderId);
  return s ? json(s) : json({ error: "order_not_owned" }, 404);
}

async function cancel(ctx: Ctx, body: Record<string, unknown>): Promise<Response> {
  const orderId = String(body.order_id ?? "").trim();
  if (!orderId) return json({ error: "order_required" }, 400);
  const p = await ownedPayment(ctx, orderId);
  if (!p) return json({ error: "order_not_owned" }, 404);
  if (p.status === "PROCESSING") {
    if (p.metadata.gateway !== "SIMULATION") {
      // Sur une page hébergée, l'argent peut encore partir : on n'efface rien.
      return json({ error: "cannot_cancel_hosted_payment" }, 409);
    }
    // Dernier contrôle : si l'opérateur a déjà validé, le paiement est gardé.
    const outcome = pollOutcome(p);
    await settle(ctx, p, outcome.state === "PENDING" ? { state: "FAILED", reason: "cancelled_by_customer" } : outcome);
  }
  return json(await state(ctx, orderId));
}

// ------------------------------------------------------------------- Entrée

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const auth = req.headers.get("Authorization") ?? "";
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const anonKey = publishableKey();
  const service = secretKey();
  if (!auth.startsWith("Bearer ")) return json({ error: "authentication_required" }, 401);
  if (!url || !anonKey || !service) return json({ error: "supabase_not_configured" }, 503);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return json({ error: "invalid_json" }, 400);
  }

  const action = String(body.action ?? "").trim();
  if (action === "options") return options();

  const ctx: Ctx = {
    url,
    auth,
    anonKey,
    user: createClient(url, anonKey, {
      global: { headers: { Authorization: auth } },
      auth: { persistSession: false, autoRefreshToken: false },
    }),
    admin: createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } }),
  };

  try {
    if (action === "start") return await start(ctx, body);
    if (action === "status") return await status(ctx, body);
    if (action === "cancel") return await cancel(ctx, body);
    return json({ error: "action_invalid" }, 400);
  } catch (error) {
    // Message court, sans détail technique ni secret.
    const code = error instanceof Error ? error.message : "payment_error";
    return json({ error: /^[a-z_]{3,40}$/.test(code) ? code : "payment_error" }, 500);
  }
});
