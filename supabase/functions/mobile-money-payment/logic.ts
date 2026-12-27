// Règles pures du paiement mobile : numéros, opérateurs, choix du branchement
// et scénarios du mode test. Aucun accès réseau ni base ici, pour pouvoir
// tout vérifier avec `deno test`.

export type Operator = "ORANGE_MONEY" | "MOOV_MONEY" | "WAVE";
export const OPERATORS: Operator[] = ["ORANGE_MONEY", "MOOV_MONEY", "WAVE"];

/**
 * Comment le client valide le paiement :
 * - OTP : il génère un code chez l'opérateur puis le tape dans l'App
 *   (Orange Money Burkina : *144*4*6*montant#) ;
 * - PUSH : il reçoit une demande sur son téléphone et la valide avec son code
 *   secret (Moov Money, Wave) ;
 * - REDIRECT : il paie sur la page sécurisée du prestataire (CinetPay, Wave
 *   Checkout), puis revient dans l'App.
 */
export type Flow = "OTP" | "PUSH" | "REDIRECT";

/** Branchement utilisé pour un opérateur. */
export type Gateway =
  | "SIMULATION"
  | "CINETPAY_HOSTED"
  | "WAVE_HOSTED"
  | "NONE";

export interface Env {
  get(name: string): string | undefined;
}

export function parseOperator(raw: unknown): Operator | null {
  const value = String(raw ?? "").trim().toUpperCase();
  return (OPERATORS as string[]).includes(value) ? value as Operator : null;
}

/**
 * Numéro burkinabè sur 8 chiffres (sans +226). Accepte les espaces, tirets,
 * points et les préfixes +226 / 00226 / 226. Null si le numéro n'a pas la
 * bonne forme.
 */
export function normalizeBurkinaPhone(raw: unknown): string | null {
  let digits = String(raw ?? "").replace(/[\s.\-()]/g, "");
  if (digits.startsWith("+")) digits = digits.slice(1);
  if (digits.startsWith("00")) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith("226")) digits = digits.slice(3);
  if (!/^[0-9]{8}$/.test(digits)) return null;
  // Les numéros mobiles du Burkina commencent par 0, 5, 6 ou 7.
  if (!/^[0567]/.test(digits)) return null;
  return digits;
}

/** « •• •• •• 45 » : seuls les 2 derniers chiffres sont gardés et affichés. */
export function phoneHint(phone: string): string {
  return "•• •• •• " + phone.slice(-2);
}

/** Code reçu de l'opérateur : 4 à 8 chiffres. */
export function normalizeOtp(raw: unknown): string | null {
  const code = String(raw ?? "").replace(/\s/g, "");
  return /^[0-9]{4,8}$/.test(code) ? code : null;
}

/** Le PROJET EN LIGNE ne doit jamais accepter de faux paiements. */
export const PRODUCTION_PROJECT_REF = "piojnvhpqbyvaijzhatm";

export function simulationEnabled(env: Env): boolean {
  const flag = (env.get("MOBILE_MONEY_SIMULATION") ?? "").trim().toLowerCase();
  const url = env.get("SUPABASE_URL") ?? "";
  return flag === "on" && !url.includes(PRODUCTION_PROJECT_REF);
}

function has(env: Env, ...names: string[]): boolean {
  return names.every((n) => Boolean(env.get(n)?.trim()));
}

export function cinetpayConfigured(env: Env): boolean {
  return has(env, "CINETPAY_API_KEY", "CINETPAY_SITE_ID", "CINETPAY_SECRET_KEY");
}

export function waveConfigured(env: Env): boolean {
  return has(env, "WAVE_API_KEY", "WAVE_WEBHOOK_SECRET");
}

/**
 * Branchement de chaque opérateur. Le mode test passe avant tout ; sinon
 * CinetPay sert Orange et Moov (CinetPay ne propose pas Wave au Burkina) et
 * Wave passe par son propre service.
 *
 * Pour ajouter un agrégateur qui permet de payer sans quitter l'App
 * (code OTP ou demande sur le téléphone), ajouter ici son nom et ses clés,
 * puis son adaptateur dans index.ts (fonctions start, poll et cancel).
 */
export function gatewayFor(operator: Operator, env: Env): Gateway {
  if (simulationEnabled(env)) return "SIMULATION";
  if (operator === "WAVE") return waveConfigured(env) ? "WAVE_HOSTED" : "NONE";
  return cinetpayConfigured(env) ? "CINETPAY_HOSTED" : "NONE";
}

export function flowFor(operator: Operator, gateway: Gateway): Flow | null {
  if (gateway === "NONE") return null;
  if (gateway === "SIMULATION") return operator === "ORANGE_MONEY" ? "OTP" : "PUSH";
  return "REDIRECT";
}

/** Nombre de tentatives refusées après lequel le client doit changer de moyen. */
export const MAX_FAILED_ATTEMPTS = 5;

// ---------------------------------------------------------------- Mode test
//
// Numéros de test (aucun argent ne bouge) :
//   se termine par 01 -> solde insuffisant
//   se termine par 02 -> le client refuse sur son téléphone
//   se termine par 03 -> pas de réponse (délai dépassé)
//   autre numéro      -> paiement réussi après quelques secondes
// Orange Money : le code de test est 123456 ; tout autre code est refusé.

export const SIMULATION_OTP = "123456";
export const SIMULATION_CONFIRM_MS = 6_000;
export const SIMULATION_TIMEOUT_MS = 45_000;

export type AttemptOutcome =
  | { state: "PENDING" }
  | { state: "SUCCEEDED" }
  | { state: "FAILED"; reason: FailureReason };

export type FailureReason =
  | "insufficient_funds"
  | "refused_by_customer"
  | "timeout"
  | "otp_invalid"
  | "cancelled_by_customer"
  | "operator_error";

/** Refus immédiat au lancement (rien n'est encore envoyé à l'opérateur). */
export function simulationStartError(
  operator: Operator,
  otp: string | null,
): FailureReason | "otp_required" | null {
  if (operator !== "ORANGE_MONEY") return null;
  if (!otp) return "otp_required";
  return otp === SIMULATION_OTP ? null : "otp_invalid";
}

export function simulationOutcome(
  phone: string,
  startedAt: Date,
  now: Date,
): AttemptOutcome {
  const elapsed = now.getTime() - startedAt.getTime();
  if (phone.endsWith("03")) {
    return elapsed >= SIMULATION_TIMEOUT_MS
      ? { state: "FAILED", reason: "timeout" }
      : { state: "PENDING" };
  }
  if (elapsed < SIMULATION_CONFIRM_MS) return { state: "PENDING" };
  if (phone.endsWith("01")) return { state: "FAILED", reason: "insufficient_funds" };
  if (phone.endsWith("02")) return { state: "FAILED", reason: "refused_by_customer" };
  return { state: "SUCCEEDED" };
}

/** Message affiché pendant l'attente, selon l'opérateur. */
export function waitMessage(operator: Operator, flow: Flow): string {
  if (flow === "REDIRECT") {
    return "Payez sur la page sécurisée qui vient de s'ouvrir, puis revenez ici.";
  }
  if (operator === "ORANGE_MONEY") {
    return "Code reçu : Orange Money valide votre paiement.";
  }
  if (operator === "MOOV_MONEY") {
    return "Vous allez recevoir un message Moov Money : tapez votre code secret pour valider.";
  }
  return "Ouvrez Wave sur votre téléphone et validez le paiement.";
}
