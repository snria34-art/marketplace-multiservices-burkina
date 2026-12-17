import "jsr:@supabase/functions-js/edge-runtime.d.ts";

// Recherche par photo : l'App envoie une photo réduite (JPEG en base64),
// la fonction renvoie quelques mots-clés en français à chercher dans le
// catalogue. Aucune photo n'est stockée. Réservé aux comptes connectés.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const openAiKey = Deno.env.get("OPENAI_API_KEY") ?? "";
const model = Deno.env.get("OPENAI_VISION_MODEL") ?? "gpt-4o-mini";
const MAX_BASE64 = 1_500_000; // ~1,1 Mo d'image

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// Appel RPC avec la session de l'utilisateur (droits et quota vérifiés en base).
async function rpc(authorization: string, name: string, body: Record<string, unknown> = {}) {
  const response = await fetch(`${supabaseUrl}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: anonKey, Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const text = await response.text();
  let data: unknown = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch (_) {
    data = text;
  }
  return { ok: response.ok, status: response.status, data };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  if (!openAiKey) {
    return json(503, { error: "image_search_not_configured" });
  }

  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return json(401, { error: "authentication_required" });
  const authResponse = await fetch(supabaseUrl + "/auth/v1/user", {
    headers: { apikey: anonKey, Authorization: authorization },
  });
  if (!authResponse.ok) return json(401, { error: "invalid_session" });

  let image = "";
  try {
    const input = await req.json();
    image = String(input?.image_base64 ?? "");
  } catch (_) {
    return json(400, { error: "invalid_body" });
  }
  if (!image || image.length > MAX_BASE64 || !/^[A-Za-z0-9+/=]+$/.test(image)) {
    return json(400, { error: "invalid_image" });
  }

  // Droits + quota du jour (même compteur que l'assistant IA), vérifiés avant
  // tout appel payant à OpenAI. Une photo invalide ne consomme pas le quota.
  const quota = await rpc(authorization, "ai_consume_quota", { p_mode: "image_search" });
  if (!quota.ok) {
    const message = JSON.stringify(quota.data ?? "");
    if (message.includes("ai_quota_exceeded")) return json(429, { error: "ai_quota_exceeded" });
    return json(403, { error: "access_denied" });
  }

  // API « Responses » (/v1/responses) : autorisée par une clé « Restricted »
  // avec Model capabilities → Responses = Write.
  const aiResponse = await fetch("https://api.openai.com/v1/responses", {
    method: "POST",
    headers: { Authorization: "Bearer " + openAiKey, "Content-Type": "application/json" },
    body: JSON.stringify({
      model,
      temperature: 0,
      max_output_tokens: 80,
      store: false,
      instructions: "Tu aides un client d'une marketplace au Burkina Faso à retrouver un produit à partir d'une photo. " +
        "Réponds avec 1 à 4 mots-clés simples en français (nom générique du produit, ex. « sac de riz », « pagne wax », « ventilateur »), sans marque inventée. " +
        "Si la photo ne montre pas de produit identifiable, found=false et query vide.",
      input: [
        {
          role: "user",
          content: [
            { type: "input_text", text: "Quel produit est sur cette photo ?" },
            { type: "input_image", image_url: "data:image/jpeg;base64," + image, detail: "low" },
          ],
        },
      ],
      text: {
        format: {
          type: "json_schema",
          name: "image_search_query",
          strict: true,
          schema: {
            type: "object",
            additionalProperties: false,
            properties: {
              query: { type: "string" },
              found: { type: "boolean" },
            },
            required: ["query", "found"],
          },
        },
      },
    }),
  });
  if (!aiResponse.ok) {
    // Seul le code de statut est journalisé : le corps d'erreur du fournisseur
    // peut contenir des fragments de configuration.
    console.error("openai_error", aiResponse.status);
    return json(502, { error: "vision_failed", upstream_status: aiResponse.status });
  }
  try {
    const data = await aiResponse.json();
    let text = typeof data?.output_text === "string" ? data.output_text : "";
    if (!text && Array.isArray(data?.output)) {
      for (const item of data.output) {
        for (const part of item?.content ?? []) {
          if (part?.type === "output_text" && typeof part.text === "string") text += part.text;
        }
      }
    }
    const parsed = JSON.parse(text || "{}");
    const query = String(parsed.query ?? "").trim().slice(0, 60);
    return json(200, { query: parsed.found ? query : "", found: Boolean(parsed.found) && query.length > 0 });
  } catch (_) {
    return json(502, { error: "vision_parse_failed" });
  }
});
