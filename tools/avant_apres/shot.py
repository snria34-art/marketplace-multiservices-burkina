"""Captures « avant / après » des corrections, sur une base Supabase LOCALE de démonstration.

Usage : python shot.py API_URL ANON_KEY OUT_DIR PHASE
  PHASE = client   : panier + page de commande, commande payée à la livraison (détail),
                     puis prépare la commande à 2 boutiques (ids écrits dans OUT_DIR).
  PHASE = suivi    : suivi de la commande en route avec le livreur démo.
  PHASE = deux     : détail de la commande à 2 boutiques (une a refusé, l'autre a livré).
  PHASE = vendeur  : liste des articles du vendeur démo.
Aucune donnée réelle : comptes fictifs sur une base jetable. Le même script tourne
sur main (avant) et sur la branche des corrections (après) : il ne suppose pas
que les nouveaux boutons existent.
"""
import asyncio
import json
import os
import sys
import urllib.error
import urllib.request
import uuid

from playwright.async_api import async_playwright

API, KEY, OUT, PHASE = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
WEB = "http://localhost:8080"
PASSWORD = "DemoOnly-2026!"
CUSTOMER = "awa.demo@marketplace.test"
SELLER = "vendeur-demo@marketplace-burkina.invalid"
SELLER_CODE = "482917"  # code personnel fictif du vendeur de démonstration
P_SHOP1 = "de300000-0000-4000-8001-000000000002"  # Épicerie Démo (sans taille)
P_SHOP2 = "de300000-0000-4000-8001-000000000009"  # Mode & Artisanat Démo (sans taille)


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
        print(f"{method} {path} -> {e.code} {e.read().decode()[:400]}")
        return None


def rpc(name, params, token):
    return http("POST", f"/rest/v1/rpc/{name}", params, token)


def login(email):
    return http("POST", "/auth/v1/token?grant_type=password", {"email": email, "password": PASSWORD})


def save(name, value):
    open(f"{OUT}/{name}.txt", "w").write(value)


def load(name):
    return open(f"{OUT}/{name}.txt").read().strip()


async def new_page(p):
    b = await p.chromium.launch()
    ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                              is_mobile=True, has_touch=True, locale="fr-FR")
    return b, await ctx.new_page()


async def shot(page, name):
    await page.screenshot(path=f"{OUT}/{name}.png")
    print("capture", name)


async def scroll(page, n):
    await page.mouse.move(196, 500)
    for _ in range(n):
        await page.mouse.wheel(0, 300)
        await page.wait_for_timeout(300)
    await page.wait_for_timeout(2000)


async def open_as(page, tok, path, ms=10000):
    await page.goto(WEB + "/")
    await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
    await page.goto("about:blank")
    await page.goto(WEB + "/#" + path)
    await page.wait_for_timeout(ms)


async def tap_text(page, text, exact=False, wait=2500):
    try:
        await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder');
                                     if (p) p.click(); }""")
        await page.wait_for_timeout(1500)
    except Exception as e:  # noqa
        print("semantique", e)
    for loc in (page.get_by_role("button", name=text, exact=exact), page.get_by_text(text, exact=exact)):
        try:
            if await loc.count():
                await loc.first.click(timeout=5000)
                await page.wait_for_timeout(wait)
                return True
        except Exception as e:  # noqa
            print("clic", text, e)
    print("introuvable :", text)
    return False


def cart_id(access):
    carts = http("GET", "/rest/v1/carts?select=id&status=eq.ACTIVE&order=created_at.desc", token=access) or []
    return carts[0]["id"] if carts else None


def address(access):
    return (http("GET", "/rest/v1/delivery_addresses?select=id,latitude,longitude&limit=1", token=access) or [None])[0]


def checkout(access, products):
    for pid in products:
        rpc("add_to_cart", {"p_product_id": pid, "p_quantity": 1, "p_variant_id": None}, access)
    cid, addr = cart_id(access), address(access)
    quote = rpc("calculate_delivery_fee", {"p_cart_id": cid, "p_delivery_address": addr}, access)
    fee = quote.get("customer_fee", 0) if isinstance(quote, dict) else 0
    oid = rpc("checkout_cart", {"p_cart_id": cid, "p_delivery_address": {"id": addr["id"]},
                                "p_delivery_fee": fee, "p_coupon_code": None,
                                "p_idempotency_key": str(uuid.uuid4())}, access)
    return str(oid).strip('"')


async def phase_client(p):
    tok = login(CUSTOMER)
    access = tok["access_token"]

    # 1. Panier puis page de commande : le total à payer est-il affiché ?
    rpc("add_to_cart", {"p_product_id": P_SHOP1, "p_quantity": 1, "p_variant_id": None}, access)
    cid = cart_id(access)
    b, page = await new_page(p)
    await open_as(page, tok, "/cart")
    await shot(page, "1-panier")
    await open_as(page, tok, f"/checkout/{cid}", ms=12000)
    await scroll(page, 12)
    await shot(page, "2-commande-bas")
    await b.close()

    # 2. Commande payée à la livraison : le client peut-il l'annuler ?
    addr = address(access)
    quote = rpc("calculate_delivery_fee", {"p_cart_id": cid, "p_delivery_address": addr}, access)
    fee = quote.get("customer_fee", 0) if isinstance(quote, dict) else 0
    oid = rpc("checkout_cart", {"p_cart_id": cid, "p_delivery_address": {"id": addr["id"]},
                                "p_delivery_fee": fee, "p_coupon_code": None,
                                "p_idempotency_key": str(uuid.uuid4())}, access)
    oid = str(oid).strip('"')
    rpc("choose_cash_on_delivery", {"p_order_id": oid}, access)
    rpc("confirm_cod_order", {"p_order_id": oid}, access)
    save("order_cod", oid)
    b, page = await new_page(p)
    await open_as(page, tok, f"/orders/{oid}")
    for i, n in enumerate((0, 5, 10, 15)):
        if n:
            await scroll(page, 5)
        await shot(page, f"3-commande-a-la-livraison-{i}")
    await b.close()

    # 3. Commande à 2 boutiques (préparée ici, états posés ensuite en SQL).
    save("order_two", checkout(access, [P_SHOP1, P_SHOP2]))


async def phase_suivi(p):
    tok = login(CUSTOMER)
    oid = load("order_cod")
    b, page = await new_page(p)
    await open_as(page, tok, f"/delivery/{oid}", ms=14000)
    await shot(page, "4-suivi-livreur")
    await scroll(page, 6)
    await shot(page, "4-suivi-livreur-bas")
    await b.close()


async def phase_deux(p):
    tok = login(CUSTOMER)
    oid = load("order_two")
    b, page = await new_page(p)
    await open_as(page, tok, f"/orders/{oid}")
    await shot(page, "5-deux-boutiques")
    await open_as(page, tok, "/orders")
    await shot(page, "5-mes-commandes")
    await b.close()


async def phase_vendeur(p):
    tok = login(SELLER)
    if not tok:
        print("connexion vendeur impossible")
        return
    rpc("set_personal_code", {"p_new_code": SELLER_CODE, "p_current_code": None}, tok["access_token"])
    b, page = await new_page(p)
    await open_as(page, tok, "/seller/products", ms=8000)
    for digit in SELLER_CODE:  # les professionnels saisissent leur code à l'ouverture
        await tap_text(page, digit, exact=True, wait=400)
    await page.wait_for_timeout(6000)
    await shot(page, "6-vendeur-articles")
    if await tap_text(page, "Modifier (nom, prix, description)", wait=3000):
        await shot(page, "6-vendeur-modifier")
    await b.close()


async def main():
    os.makedirs(OUT, exist_ok=True)
    async with async_playwright() as p:
        await {"client": phase_client, "suivi": phase_suivi, "deux": phase_deux,
               "vendeur": phase_vendeur}[PHASE](p)


asyncio.run(main())
