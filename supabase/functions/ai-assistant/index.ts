import "jsr:@supabase/functions-js/edge-runtime.d.ts";

// Assistants IA de la marketplace (OpenAI, clé dans les secrets Supabase).
//  - shopping           : « Awa », assistante d'achat des clients (trouve des produits,
//                         explique paiement, livraison, retours).
//  - seller_description : rédige titre + description d'un produit.
//  - seller_reply       : propose une réponse polie à la question d'un client.
//  - seller_coach       : conseils à partir du tableau de bord du vendeur.
//  - admin_summary      : résumé de la journée pour l'administrateur.
// Chaque appel passe par la session de l'utilisateur (droits et quota du jour
// vérifiés dans la base par ai_consume_quota). Aucune donnée n'est stockée
// chez OpenAI (store: false) et aucun numéro de téléphone n'est envoyé.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const openAiKey = Deno.env.get("OPENAI_API_KEY") ?? "";
const model = Deno.env.get("AI_ASSISTANT_MODEL") ?? "gpt-4o-mini";

const MODES = ["shopping", "seller_description", "seller_reply", "seller_coach", "admin_summary"] as const;
type Mode = typeof MODES[number];

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function clip(value: unknown, max: number): string {
  return String(value ?? "").replace(/\s+/g, " ").trim().slice(0, max);
}

// Retire les numéros de téléphone d'un texte avant de l'envoyer à l'IA.
function stripPhones(text: string): string {
  return text.replace(/(\+?\d[\d\s.-]{7,}\d)/g, "[numéro masqué]");
}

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

const COMMON = "Tu travailles pour « Marketplace Multiservices Burkina », une application de commerce au Burkina Faso " +
  "(produits, restaurants, services). Tu réponds toujours en français simple, poli et court, adapté à des utilisateurs " +
  "qui lisent sur téléphone. Montants en FCFA. Ne demande jamais et ne donne jamais de numéro de téléphone, de code " +
  "de livraison, de mot de passe ou de code personnel. N'invente pas de produits, de prix ni de règles.";

const SHOPPING_RULES = [
  "Paiement : Mobile Money (Orange Money, Moov Money, Wave via CinetPay) ou paiement à la livraison pour les petites commandes d'une seule boutique.",
  "Livraison : le client peut choisir « dès que possible » ou une heure précise (ex. vers 12 h au bureau). Un code de livraison est donné au livreur à la réception.",
  "Retours et remboursements : depuis « Mes commandes » → la commande → Retour, Remboursement ou Litige.",
  "Pour parler à une boutique : bouton « Service » sur la fiche produit ; tout passe par la messagerie de l'application.",
  "Achat groupé : prix plus bas en s'associant à d'autres acheteurs. Gros volumes : « Demande de devis ».",
  "Points : pointage quotidien dans « Moi », 100 points = bon de 500 FCFA.",
].join(" ");

function schemaFor(mode: Mode): Record<string, unknown> {
  const str = { type: "string" };
  const list = { type: "array", items: { type: "string" } };
  switch (mode) {
    case "shopping":
      return {
        type: "object", additionalProperties: false,
        properties: { reply: str, search_query: str, suggestions: list },
        required: ["reply", "search_query", "suggestions"],
      };
    case "seller_description":
      return {
        type: "object", additionalProperties: false,
        properties: { title: str, description: str, highlights: list, keywords: list },
        required: ["title", "description", "highlights", "keywords"],
      };
    default:
      return { type: "object", additionalProperties: false, properties: { reply: str }, required: ["reply"] };
  }
}

async function askOpenAi(mode: Mode, instructions: string, input: unknown[], maxTokens: number) {
  const response = await fetch("https://api.openai.com/v1/responses", {
    method: "POST",
    headers: { Authorization: "Bearer " + openAiKey, "Content-Type": "application/json" },
    body: JSON.stringify({
      model,
      temperature: mode === "shopping" ? 0.4 : 0.6,
      max_output_tokens: maxTokens,
      store: false,
      instructions,
      input,
      text: { format: { type: "json_schema", name: mode, strict: true, schema: schemaFor(mode) } },
    }),
  });
  if (!response.ok) {
    // Seul le code de statut est journalisé (pas le corps d'erreur du fournisseur).
    console.error("openai_error", response.status);
    throw new Error("ai_failed");
  }
  const data = await response.json();
  let text = typeof data?.output_text === "string" ? data.output_text : "";
  if (!text && Array.isArray(data?.output)) {
    for (const item of data.output) {
      for (const part of item?.content ?? []) {
        if (part?.type === "output_text" && typeof part.text === "string") text += part.text;
      }
    }
  }
  return JSON.parse(text || "{}");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  if (!openAiKey) return json(503, { error: "ai_not_configured", expected: "OPENAI_API_KEY" });

  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return json(401, { error: "authentication_required" });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return json(400, { error: "invalid_body" });
  }
  const mode = String(body.mode ?? "") as Mode;
  if (!MODES.includes(mode)) return json(400, { error: "invalid_mode" });
  const payload = (body.payload && typeof body.payload === "object") ? body.payload as Record<string, unknown> : {};

  // Droits + quota du jour, avec la session de l'utilisateur.
  const quota = await rpc(authorization, "ai_consume_quota", { p_mode: mode });
  if (!quota.ok) {
    const message = JSON.stringify(quota.data ?? "");
    if (message.includes("ai_quota_exceeded")) return json(429, { error: "ai_quota_exceeded" });
    if (message.includes("seller_required")) return json(403, { error: "seller_required" });
    if (message.includes("admin_required")) return json(403, { error: "admin_required" });
    return json(401, { error: "invalid_session" });
  }

  try {
    if (mode === "shopping") {
      const history = Array.isArray(body.messages) ? body.messages.slice(-8) : [];
      const input = history
        .filter((m: any) => m && (m.role === "user" || m.role === "assistant"))
        .map((m: any) => ({ role: m.role, content: stripPhones(clip(m.content, 600)) }));
      if (input.length === 0 || input[input.length - 1].role !== "user") return json(400, { error: "message_required" });
      const result = await askOpenAi(mode,
        COMMON + " Tu es Awa, l'assistante d'achat. " + SHOPPING_RULES +
        " Si le client cherche un produit, mets 1 à 4 mots-clés génériques dans search_query (ex. « riz 25 kg », « pagne wax »), " +
        "sinon search_query vide. Propose 2 ou 3 suggestions de questions courtes. reply : 1 à 4 phrases.",
        input, 400);
      let products: unknown[] = [];
      const query = clip(result.search_query, 60);
      if (query) {
        const found = await rpc(authorization, "search_products", { p_query: query, p_limit: 6, p_offset: 0 });
        if (found.ok && Array.isArray(found.data)) {
          products = (found.data as any[]).map((p) => ({
            id: p.id, name: p.name, price: p.price, compare_at_price: p.compare_at_price,
          }));
        }
      }
      return json(200, {
        reply: clip(result.reply, 1200), search_query: query, products,
        suggestions: Array.isArray(result.suggestions) ? result.suggestions.slice(0, 3).map((s: unknown) => clip(s, 80)) : [],
      });
    }

    if (mode === "seller_description") {
      const name = clip(payload.name, 120);
      if (name.length < 2) return json(400, { error: "name_required" });
      const result = await askOpenAi(mode,
        COMMON + " Tu aides un vendeur à présenter son produit. Titre : 80 caractères maximum, clair, sans majuscules partout. " +
        "Description : 3 à 6 phrases, avantages concrets, usage, conseils ; n'invente ni marque, ni garantie, ni certification. " +
        "3 à 5 points forts courts. 5 à 8 mots-clés de recherche.",
        [{ role: "user", content: stripPhones(`Produit : ${name}\nCatégorie : ${clip(payload.category, 60)}\nPrix : ${clip(payload.price, 20)} FCFA\nDétails du vendeur : ${clip(payload.details, 800)}`) }],
        700);
      return json(200, {
        title: clip(result.title, 100), description: clip(result.description, 1500),
        highlights: (result.highlights ?? []).slice(0, 5).map((s: unknown) => clip(s, 100)),
        keywords: (result.keywords ?? []).slice(0, 8).map((s: unknown) => clip(s, 40)),
      });
    }

    if (mode === "seller_reply") {
      const question = clip(payload.question, 600);
      if (question.length < 2) return json(400, { error: "question_required" });
      const result = await askOpenAi(mode,
        COMMON + " Tu proposes au vendeur une réponse courte (2 à 4 phrases), aimable et vraie, à la question d'un client. " +
        "Si une information manque (stock, délai, taille), écris la réponse avec un blanc entre crochets à compléter par le vendeur. " +
        "Rappelle que la commande et le paiement se font dans l'application.",
        [{ role: "user", content: stripPhones(`Produit : ${clip(payload.product_name, 120)}\nQuestion du client : ${question}`) }],
        300);
      return json(200, { reply: clip(result.reply, 800) });
    }

    if (mode === "seller_coach") {
      const dashboard = await rpc(authorization, "get_seller_dashboard");
      const result = await askOpenAi(mode,
        COMMON + " Tu es la coach des vendeurs. À partir des chiffres fournis, donne 3 à 5 conseils concrets et numérotés " +
        "(photos, prix, ventes flash, publicité, réponses aux questions, stock, avis). Pas de jargon.",
        [{ role: "user", content: stripPhones("Mon tableau de bord : " + JSON.stringify(dashboard.data ?? {}).slice(0, 4000)) }],
        600);
      return json(200, { reply: clip(result.reply, 2000) });
    }

    // admin_summary
    const [dashboard, counts] = await Promise.all([
      rpc(authorization, "get_admin_dashboard"),
      rpc(authorization, "admin_order_counts"),
    ]);
    const result = await askOpenAi(mode,
      COMMON + " Tu es l'assistante de l'administrateur. Fais un point de la journée en 5 à 8 lignes : commandes, " +
      "choses urgentes (litiges, commandes à préparer, colis sans livreur, vendeurs à valider), puis 2 actions conseillées.",
      [{ role: "user", content: stripPhones("Tableau de bord : " + JSON.stringify(dashboard.data ?? {}).slice(0, 4000) +
        "\nCompteurs commandes : " + JSON.stringify(counts.data ?? {})) }],
      600);
    return json(200, { reply: clip(result.reply, 2500) });
  } catch (error) {
    console.error("assistant_failed", mode, String(error).slice(0, 200));
    return json(502, { error: "ai_failed" });
  }
});
