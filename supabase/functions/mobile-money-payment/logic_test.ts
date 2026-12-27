import { assertEquals } from "jsr:@std/assert@1";
import {
  flowFor,
  gatewayFor,
  normalizeBurkinaPhone,
  normalizeOtp,
  parseOperator,
  phoneHint,
  simulationEnabled,
  simulationOutcome,
  simulationStartError,
} from "./logic.ts";

const env = (values: Record<string, string>) => ({ get: (n: string) => values[n] });
const LOCAL = "http://127.0.0.1:54321";
const PROD = "https://piojnvhpqbyvaijzhatm.supabase.co";

Deno.test("numéros du Burkina", () => {
  assertEquals(normalizeBurkinaPhone("70 12 34 56"), "70123456");
  assertEquals(normalizeBurkinaPhone("+226 70-12-34-56"), "70123456");
  assertEquals(normalizeBurkinaPhone("0022607123456"), "07123456");
  assertEquals(normalizeBurkinaPhone("22670123456"), "70123456");
  assertEquals(normalizeBurkinaPhone("7012345"), null);
  assertEquals(normalizeBurkinaPhone("25301234"), null); // fixe
  assertEquals(normalizeBurkinaPhone("abc"), null);
  assertEquals(phoneHint("70123456"), "•• •• •• 56");
});

Deno.test("codes et opérateurs", () => {
  assertEquals(normalizeOtp(" 123 456 "), "123456");
  assertEquals(normalizeOtp("12"), null);
  assertEquals(parseOperator("orange_money"), "ORANGE_MONEY");
  assertEquals(parseOperator("CINETPAY"), null);
});

Deno.test("le mode test est refusé sur le projet en ligne", () => {
  assertEquals(simulationEnabled(env({ MOBILE_MONEY_SIMULATION: "on", SUPABASE_URL: LOCAL })), true);
  assertEquals(simulationEnabled(env({ MOBILE_MONEY_SIMULATION: "on", SUPABASE_URL: PROD })), false);
  assertEquals(simulationEnabled(env({ SUPABASE_URL: LOCAL })), false);
});

Deno.test("branchement par opérateur", () => {
  const none = env({ SUPABASE_URL: PROD });
  assertEquals(gatewayFor("ORANGE_MONEY", none), "NONE");
  assertEquals(gatewayFor("WAVE", none), "NONE");
  const cinet = env({ SUPABASE_URL: PROD, CINETPAY_API_KEY: "k", CINETPAY_SITE_ID: "s", CINETPAY_SECRET_KEY: "x" });
  assertEquals(gatewayFor("MOOV_MONEY", cinet), "CINETPAY_HOSTED");
  assertEquals(gatewayFor("WAVE", cinet), "NONE");
  assertEquals(flowFor("MOOV_MONEY", "CINETPAY_HOSTED"), "REDIRECT");
  const sim = env({ SUPABASE_URL: LOCAL, MOBILE_MONEY_SIMULATION: "on" });
  assertEquals(gatewayFor("WAVE", sim), "SIMULATION");
  assertEquals(flowFor("ORANGE_MONEY", "SIMULATION"), "OTP");
  assertEquals(flowFor("WAVE", "SIMULATION"), "PUSH");
});

Deno.test("scénarios du mode test", () => {
  const t0 = new Date("2026-12-27T10:00:00Z");
  const at = (s: number) => new Date(t0.getTime() + s * 1000);
  assertEquals(simulationStartError("ORANGE_MONEY", null), "otp_required");
  assertEquals(simulationStartError("ORANGE_MONEY", "000000"), "otp_invalid");
  assertEquals(simulationStartError("ORANGE_MONEY", "123456"), null);
  assertEquals(simulationStartError("MOOV_MONEY", null), null);
  assertEquals(simulationOutcome("70123456", t0, at(2)).state, "PENDING");
  assertEquals(simulationOutcome("70123456", t0, at(7)).state, "SUCCEEDED");
  assertEquals(simulationOutcome("70123401", t0, at(7)), { state: "FAILED", reason: "insufficient_funds" });
  assertEquals(simulationOutcome("70123402", t0, at(7)), { state: "FAILED", reason: "refused_by_customer" });
  assertEquals(simulationOutcome("70123403", t0, at(20)).state, "PENDING");
  assertEquals(simulationOutcome("70123403", t0, at(46)), { state: "FAILED", reason: "timeout" });
});
