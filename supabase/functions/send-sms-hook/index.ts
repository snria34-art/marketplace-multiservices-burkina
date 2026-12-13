import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { Webhook } from "https://esm.sh/standardwebhooks@1.0.0";

// « Send SMS Hook » de Supabase Auth : envoie le code de connexion depuis
// VOTRE téléphone Android (carte SIM Orange/Moov/Telecel) grâce à l'appli
// gratuite et open source « SMS Gateway for Android » (sms-gate.app).
// Aucun fournisseur payant : seul le forfait SMS de la SIM est utilisé.
//
// Secrets (Supabase → Edge Functions → Secrets) :
//   SEND_SMS_HOOK_SECRET  : secret affiché quand on crée le hook (v1,whsec_…)
//   SMSGATE_USERNAME      : identifiant affiché dans l'appli (mode Cloud)
//   SMSGATE_PASSWORD      : mot de passe affiché dans l'appli (mode Cloud)
//   SMSGATE_DEVICE_ID     : (facultatif) téléphone à utiliser
//   SMSGATE_SIM_NUMBER    : (facultatif) 1 ou 2 si le téléphone a deux SIM
//   SMS_APP_NAME          : (facultatif) nom affiché dans le message
// Le code n'est jamais écrit dans les journaux.

type HookPayload = { user: { phone?: string }; sms: { otp: string } };

function fail(status: number, message: string) {
  return new Response(JSON.stringify({ error: { http_code: status, message } }), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

/// +226XXXXXXXX : Supabase transmet le numéro sans « + ».
export function normalizePhone(raw: string): string | null {
  const digits = raw.replace(/[^\d]/g, "");
  if (/^226\d{8}$/.test(digits)) return `+${digits}`;
  if (/^\d{8}$/.test(digits)) return `+226${digits}`;
  if (/^\d{10,15}$/.test(digits)) return `+${digits}`;
  return null;
}

export function otpText(otp: string, app = "Marketplace Burkina"): string {
  return `${app} : votre code est ${otp}. Ne le donnez à personne. Valable 10 minutes.`;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail(405, "Méthode non autorisée");

  const secret = Deno.env.get("SEND_SMS_HOOK_SECRET");
  const user = Deno.env.get("SMSGATE_USERNAME");
  const pass = Deno.env.get("SMSGATE_PASSWORD");
  if (!secret || !user || !pass) return fail(500, "Envoi de SMS non configuré");

  const body = await req.text();
  let payload: HookPayload;
  try {
    const wh = new Webhook(secret.replace("v1,whsec_", ""));
    payload = wh.verify(body, Object.fromEntries(req.headers)) as HookPayload;
  } catch {
    return fail(401, "Signature invalide");
  }

  const phone = normalizePhone(payload.user?.phone ?? "");
  const otp = `${payload.sms?.otp ?? ""}`;
  if (!phone || !/^\d{4,10}$/.test(otp)) return fail(400, "Numéro ou code invalide");

  const sim = Number(Deno.env.get("SMSGATE_SIM_NUMBER") ?? "");
  const message: Record<string, unknown> = {
    textMessage: { text: otpText(otp, Deno.env.get("SMS_APP_NAME") ?? undefined) },
    phoneNumbers: [phone],
    ttl: 600,
    priority: 100,
  };
  const device = Deno.env.get("SMSGATE_DEVICE_ID");
  if (device) message.deviceId = device;
  if (sim === 1 || sim === 2) message.simNumber = sim;

  try {
    const res = await fetch(
      "https://api.sms-gate.app/3rdparty/v1/messages?skipPhoneValidation=true&deviceActiveWithin=12",
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Basic ${btoa(`${user}:${pass}`)}`,
        },
        body: JSON.stringify(message),
      },
    );
    if (!res.ok) {
      console.error("sms-gate", res.status);
      return fail(502, "Le téléphone d'envoi n'a pas répondu. Réessayez.");
    }
  } catch {
    return fail(502, "Le téléphone d'envoi est injoignable. Réessayez.");
  }

  return new Response("{}", { status: 200, headers: { "Content-Type": "application/json" } });
});
