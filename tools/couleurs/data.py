"""Données de démonstration pour les captures, sur la base Supabase LOCALE uniquement.

Usage : python data.py API_URL ANON_KEY OUT_JSON
- une commande de la cliente (paiement à la livraison) et un article dans son panier ;
- un code personnel pour la vendeuse et l'admin (comptes fictifs).
"""
import json
import sys
import urllib.error
import urllib.request
import uuid

API, KEY, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
PASSWORD = "DemoOnly-2026!"
CODE = "482913"
PRODUCT = "de300000-0000-4000-8001-000000000001"
PRODUCT2 = "de300000-0000-4000-8001-000000000002"


def http(method, path, body=None, token=None):
    req = urllib.request.Request(API + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("apikey", KEY)
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", "Bearer " + (token or KEY))
    try:
        with urllib.request.urlopen(req) as r:
            return json.loads(r.read().decode() or "null")
    except urllib.error.HTTPError as e:
        print(f"{method} {path} -> {e.code} {e.read().decode()[:300]}")
        return None


def login(email):
    return http("POST", "/auth/v1/token?grant_type=password", {"email": email, "password": PASSWORD})


def rpc(name, params, token):
    return http("POST", f"/rest/v1/rpc/{name}", params, token)


out = {"code": CODE}
cust = login("awa.demo@marketplace.test")
if cust:
    t = cust["access_token"]
    rpc("add_to_cart", {"p_product_id": PRODUCT2, "p_quantity": 1, "p_variant_id": None}, t)
    carts = http("GET", "/rest/v1/carts?select=id&status=eq.ACTIVE", token=t) or []
    addr = (http("GET", "/rest/v1/delivery_addresses?select=id,latitude,longitude&limit=1", token=t) or [None])[0]
    if carts and addr:
        cart_id = carts[0]["id"]
        quote = rpc("calculate_delivery_fee", {"p_cart_id": cart_id, "p_delivery_address": addr}, t)
        fee = quote.get("customer_fee", 0) if isinstance(quote, dict) else 0
        rpc("set_cart_delivery_time", {"p_at": None}, t)
        oid = rpc("checkout_cart", {"p_cart_id": cart_id, "p_delivery_address": {"id": addr["id"]},
                                    "p_delivery_fee": fee, "p_coupon_code": None,
                                    "p_idempotency_key": str(uuid.uuid4())}, t)
        if oid:
            out["order_id"] = str(oid).strip('"')
            rpc("choose_cash_on_delivery", {"p_order_id": out["order_id"]}, t)
    # Un article reste dans le panier pour la capture du panier.
    rpc("add_to_cart", {"p_product_id": PRODUCT2, "p_quantity": 1, "p_variant_id": None}, t)

for email in ("fatou.demo@marketplace.test", "admin.demo@marketplace.test"):
    tok = login(email)
    if tok:
        print(email, "code :", rpc("set_personal_code", {"p_new_code": CODE, "p_current_code": None},
                                   tok["access_token"]))

print("données", out)
json.dump(out, open(OUT, "w"))
