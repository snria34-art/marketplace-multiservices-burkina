// deno-lint-ignore no-import-prefix no-unversioned-import
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });

// Tolérance d'arrondi pour comparer deux montants en XOF (numeric 14,2).
const AMOUNT_TOLERANCE = 0.005;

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

function publishableKey(): string {
  const raw = Deno.env.get("SUPABASE_PUBLISHABLE_KEYS");
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed.default) return parsed.default;
    } catch (_) {
      // Ignore malformed optional configuration and use the fallback environment variable.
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
      // Ignore malformed optional configuration and use the fallback environment variable.
    }
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const auth = req.headers.get("Authorization");
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const key = publishableKey();
  const adminKey = secretKey();
  if (!auth || !url || !key || !adminKey) {
    return json({ error: "supabase_not_configured" }, 503);
  }

  let body: { refund_id?: string };
  try {
    body = await req.json();
  } catch (_) {
    return json({ error: "invalid_json" }, 400);
  }
  const refundId = body.refund_id?.trim();
  if (!refundId) return json({ error: "refund_required" }, 400);

  const userClient = createClient(url, key, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: refundRows, error: beginError } = await userClient.rpc(
    "admin_begin_refund",
    {
      p_refund_id: refundId,
    },
  );
  if (beginError) return json({ error: "refund_action_failed" }, 409);
  if (!Array.isArray(refundRows) || refundRows.length === 0) {
    return json({ error: "refund_not_found" }, 404);
  }

  const refund = refundRows[0] as Record<string, unknown>;
  const provider = String(refund.provider ?? "");
  const providerReference = String(refund.provider_reference ?? "").trim();
  const amount = Number(refund.amount);
  if (
    !provider || !providerReference || !Number.isFinite(amount) || amount <= 0
  ) {
    return json({ error: "refund_provider_data_invalid" }, 409);
  }

  const adminClient = createClient(url, adminKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // La RPC ne renvoie pas le motif : on le relit pour ne jamais l'écraser.
  const { data: currentRefund } = await adminClient
    .from("refunds")
    .select("reason")
    .eq("id", refundId)
    .maybeSingle();
  const previousReason = String(currentRefund?.reason ?? "").trim();
  const withNote = (note: string): string => {
    const separator = previousReason ? " | " : "";
    const room = 1000 - note.length - separator.length;
    return (previousReason.slice(0, Math.max(0, room)) + separator + note)
      .slice(0, 1000);
  };

  if (provider !== "WAVE") {
    await adminClient
      .from("refunds")
      .update({
        status: "APPROVED",
        reason: withNote(
          "Exécution automatique non disponible pour " + provider +
            " ; traitement fournisseur manuel requis.",
        ),
      })
      .eq("id", refundId);

    return json({
      ok: false,
      manual_required: true,
      provider,
      refund_id: refundId,
      message: "Remboursement fournisseur manuel requis.",
    }, 409);
  }

  // Wave rembourse toute la session de paiement et n'accepte aucun montant.
  // L'appel Wave n'est donc fait que si ce remboursement couvre la totalité du
  // paiement et qu'aucun autre remboursement n'est déjà terminé. Sinon :
  // échec fermé, traitement manuel.
  const paymentId = String(refund.payment_id ?? "").trim();
  let coversWholePayment = false;
  if (paymentId) {
    const { data: payment, error: paymentError } = await adminClient
      .from("payments")
      .select("amount")
      .eq("id", paymentId)
      .maybeSingle();
    const { count: otherCompleted, error: countError } = await adminClient
      .from("refunds")
      .select("id", { count: "exact", head: true })
      .eq("payment_id", paymentId)
      .eq("status", "COMPLETED")
      .neq("id", refundId);
    coversWholePayment = !paymentError && !countError && Boolean(payment) &&
      Math.abs(Number(payment?.amount) - amount) < AMOUNT_TOLERANCE &&
      (otherCompleted ?? 0) === 0;
  }

  if (!coversWholePayment) {
    await adminClient
      .from("refunds")
      .update({
        status: "APPROVED",
        reason: withNote(
          "Remboursement non automatisé : Wave rembourse toute la session, traitement manuel requis et à confirmer avec Wave.",
        ),
      })
      .eq("id", refundId);

    return json({
      ok: false,
      manual_required: true,
      provider,
      refund_id: refundId,
      reason: "wave_whole_payment_only",
      message: "Remboursement Wave non automatisé : traitement manuel requis.",
    }, 409);
  }

  const waveApiKey = Deno.env.get("WAVE_API_KEY");
  if (!waveApiKey) {
    await adminClient.from("refunds").update({ status: "APPROVED" }).eq(
      "id",
      refundId,
    );
    return json({ error: "wave_not_configured", refund_id: refundId }, 503);
  }

  // Même signature que la création de session : si la clé Wave exige des
  // requêtes signées, un remboursement non signé serait toujours refusé.
  const waveHeaders: Record<string, string> = {
    Authorization: "Bearer " + waveApiKey,
  };
  const waveSigningSecret = Deno.env.get("WAVE_SIGNING_SECRET") ?? "";
  if (waveSigningSecret) {
    const timestamp = Math.floor(Date.now() / 1000).toString();
    const signature = await hmacHex(timestamp, waveSigningSecret);
    waveHeaders["Wave-Signature"] = `t=${timestamp},v1=${signature}`;
  }

  const waveResponse = await fetch(
    "https://api.wave.com/v1/checkout/sessions/" +
      encodeURIComponent(providerReference) +
      "/refund",
    {
      method: "POST",
      headers: waveHeaders,
    },
  );

  const responseText = await waveResponse.text();
  if (!waveResponse.ok) {
    await adminClient
      .from("refunds")
      .update({
        status: "FAILED",
        reason: withNote(
          "Erreur Wave " + waveResponse.status + " : " +
            responseText.slice(0, 500),
        ),
      })
      .eq("id", refundId);

    return json({
      error: "wave_refund_failed",
      provider_status: waveResponse.status,
      refund_id: refundId,
    }, 502);
  }

  const { error: completeError } = await adminClient.rpc("complete_refund", {
    p_refund_id: refundId,
    p_provider_reference: "WAVE_REFUND:" + providerReference,
  });

  if (completeError) {
    return json({
      error: "refund_completion_failed",
      refund_provider_confirmed: true,
      refund_id: refundId,
    }, 409);
  }

  return json({
    ok: true,
    refund_id: refundId,
    provider: "WAVE",
    amount,
    status: "COMPLETED",
  });
});
