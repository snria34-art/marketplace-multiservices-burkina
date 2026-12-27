"""Captures du paiement mobile, sur une base Supabase LOCALE de démonstration.

Usage : python shot.py API_URL ANON_KEY OUT_DIR MODE
MODE : avant (App de main), ferme (branche, aucun opérateur ouvert = comme en
ligne aujourd'hui), test (branche, mode test simulé, aucun argent).
Cliente fictive awa.demo@marketplace.test. Jamais la base en ligne.
"""
import asyncio, json, os, sys, time, uuid, urllib.request, urllib.error
from playwright.async_api import async_playwright

API, KEY, OUT, MODE = sys.argv[1:5]
WEB = "http://localhost:8080"
EMAIL, PASSWORD = "awa.demo@marketplace.test", "DemoOnly-2026!"
PRODUCT = "de300000-0000-4000-8001-000000000002"


def http(method, path, body=None, token=None):
    req = urllib.request.Request(API + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("apikey", KEY)
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", "Bearer " + (token or KEY))
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read().decode() or "null")
    except urllib.error.HTTPError as e:
        msg = e.read().decode()[:400]
        print(f"{method} {path} -> {e.code} {msg}")
        try:
            return json.loads(msg)
        except Exception:  # noqa
            return None


def verify_identity(user_id):
    """Base LOCALE : pièce d'identité de la cliente fictive marquée vérifiée."""
    key = os.environ.get("SERVICE_ROLE_KEY", "")
    req = urllib.request.Request(API + "/rest/v1/kyc_submissions?on_conflict=user_id", method="POST",
                                 data=json.dumps({"user_id": user_id, "full_name": "Awa Démo", "id_type": "CNIB",
                                                  "id_number": "B0000001", "id_front_path": f"{user_id}/a.jpg",
                                                  "id_back_path": f"{user_id}/b.jpg", "selfie_path": f"{user_id}/c.jpg",
                                                  "status": "APPROVED"}).encode())
    for h, v in (("apikey", key), ("Authorization", "Bearer " + key), ("Content-Type", "application/json"),
                 ("Prefer", "resolution=merge-duplicates")):
        req.add_header(h, v)
    try:
        urllib.request.urlopen(req, timeout=30).read()
        print("identité vérifiée")
    except urllib.error.HTTPError as e:
        print("identité", e.code, e.read().decode()[:300])


def rpc(name, params, token):
    return http("POST", f"/rest/v1/rpc/{name}", params, token)


def pay(action, token, **kw):
    r = http("POST", "/functions/v1/mobile-money-payment", {"action": action, **kw}, token)
    print("paiement", action, kw, "->", json.dumps(r)[:300])
    return r


EXTRA = ["de300000-0000-4000-8001-000000000003", "de300000-0000-4000-8001-000000000016",
         "de300000-0000-4000-8001-000000000013", "de300000-0000-4000-8001-000000000017"]


def clear_cart(token):
    for row in http("GET", "/rest/v1/cart_items?select=id,carts!inner(status)&carts.status=eq.ACTIVE", token=token) or []:
        rpc("set_cart_item_quantity", {"p_cart_item_id": row["id"], "p_quantity": 0}, token)


def new_cart(token):
    rpc("add_to_cart", {"p_product_id": PRODUCT, "p_quantity": 1, "p_variant_id": None}, token)
    carts = http("GET", "/rest/v1/carts?select=id&status=eq.ACTIVE", token=token) or []
    return carts[0]["id"] if carts else None


def new_order(token):
    cart = new_cart(token)
    addr = (http("GET", "/rest/v1/delivery_addresses?select=id,latitude,longitude&limit=1", token=token) or [None])[0]
    if not cart or not addr:
        return None
    quote = rpc("calculate_delivery_fee", {"p_cart_id": cart, "p_delivery_address": addr}, token)
    fee = quote.get("customer_fee", 0) if isinstance(quote, dict) else 0
    rpc("set_cart_delivery_time", {"p_at": None}, token)
    oid = rpc("checkout_cart", {"p_cart_id": cart, "p_delivery_address": {"id": addr["id"]},
                                "p_delivery_fee": fee, "p_coupon_code": None,
                                "p_idempotency_key": str(uuid.uuid4())}, token)
    print("commande", oid)
    return str(oid).strip('"') if isinstance(oid, str) else None


def cancel(oid, token):
    """Libère la place : le serveur limite le nombre de commandes non payées."""
    if oid:
        rpc("cancel_unpaid_order", {"p_order_id": oid}, token)


async def shot(page, name):
    await page.screenshot(path=f"{OUT}/{name}.png")
    print("capture", name)


async def open_as(page, tok, path, ms=9000, scroll=0):
    await page.goto(WEB + "/")
    await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
    await page.goto("about:blank")
    await page.goto(WEB + "/#" + path)
    await page.wait_for_timeout(ms)
    if scroll:
        await page.mouse.move(196, 500)
        for _ in range(scroll):
            await page.mouse.wheel(0, 300)
            await page.wait_for_timeout(300)
        await page.wait_for_timeout(2000)


async def tap_text(page, text, exact=False, wait=2500):
    try:
        await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder');
                                     if (p) p.click(); }""")
        await page.wait_for_timeout(1500)
    except Exception as e:  # noqa
        print("semantique", e)
    for loc in (page.get_by_role("button", name=text, exact=exact),
                page.get_by_role("radio", name=text, exact=exact),
                page.get_by_text(text, exact=exact)):
        try:
            if await loc.count():
                await loc.first.click(timeout=5000)
                await page.wait_for_timeout(wait)
                return True
        except Exception as e:  # noqa
            print("clic", text, e)
    print("introuvable :", text)
    return False


async def main():
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": EMAIL, "password": PASSWORD})
    if not tok or "access_token" not in tok:
        print("connexion démo impossible", tok)
        return
    access = tok["access_token"]
    prefix = {"avant": "avant", "ferme": "apres", "test": "test"}[MODE]
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                  is_mobile=True, has_touch=True, locale="fr-FR")
        page = await ctx.new_page()

        # 0. Panier de plusieurs boutiques (prix barrés) puis page de commande.
        cart = new_cart(access)
        for pid in EXTRA:
            rpc("add_to_cart", {"p_product_id": pid, "p_quantity": 1, "p_variant_id": None}, access)
        if cart:
            await open_as(page, tok, "/cart", ms=9000)
            await shot(page, f"{prefix}-0a-panier")
            await open_as(page, tok, "/cart", ms=9000, scroll=4)
            await shot(page, f"{prefix}-0b-panier-suite")
            if MODE != "avant":
                await page.mouse.click(70, 812)
                await page.wait_for_timeout(2500)
                await shot(page, f"{prefix}-0c-detail-du-prix")
            for n, sc in (("a", 0), ("b", 5), ("c", 10)):
                await open_as(page, tok, f"/checkout/{cart}", ms=10000, scroll=sc)
                await shot(page, f"{prefix}-1{n}-commande")
            if MODE != "avant":
                await open_as(page, tok, f"/checkout/{cart}", ms=10000, scroll=6)
                if await tap_text(page, "Choisir") or await tap_text(page, "Changer"):
                    await shot(page, f"{prefix}-1d-choix-paiement")
                    if MODE == "test" and await tap_text(page, "Orange Money"):
                        await open_as(page, tok, f"/checkout/{cart}", ms=10000, scroll=10)
                        await shot(page, f"{prefix}-1e-orange-choisi")
        clear_cart(access)

        # 2. Commande à payer (détail) et écran de paiement.
        o1 = new_order(access)
        if o1:
            await open_as(page, tok, f"/orders/{o1}")
            await shot(page, f"{prefix}-2-commande-a-payer")
            if MODE != "avant":
                await open_as(page, tok, f"/orders/{o1}/payer?op=ORANGE_MONEY&tel=70123456")
                await shot(page, f"{prefix}-3-ecran-paiement-orange")
                await open_as(page, tok, f"/orders/{o1}/payer?op=MOOV_MONEY&tel=70123456")
                await shot(page, f"{prefix}-3b-ecran-paiement-moov")

        cancel(o1, access)
        if MODE == "ferme":
            # Paiement à la livraison sans pièce vérifiée : refusé, puis vérifiée.
            cart2 = new_cart(access)
            if cart2:
                await open_as(page, tok, f"/checkout/{cart2}", ms=10000, scroll=9)
                await shot(page, "apres-1f-identite-demandee")
                if await tap_text(page, "Choisir") or await tap_text(page, "Changer"):
                    await shot(page, "apres-1g-livraison-sans-identite")
            clear_cart(access)
            verify_identity(tok["user"]["id"])
            cart3 = new_cart(access)
            if cart3:
                await open_as(page, tok, f"/checkout/{cart3}", ms=10000, scroll=9)
                await shot(page, "apres-1h-identite-verifiee")
            clear_cart(access)
            oc = new_order(access)
            if oc:
                rpc("choose_cash_on_delivery", {"p_order_id": oc}, access)
                await open_as(page, tok, f"/orders/{oc}/merci")
                await shot(page, "apres-4-commande-passee")
        if MODE != "test":
            await b.close()
            return

        # 3. Orange Money : attente (numéro …03 = l'opérateur tarde à répondre).
        o2 = new_order(access)
        if o2:
            pay("start", access, order_id=o2, operator="ORANGE_MONEY", phone="70123403", otp="123456")
            await open_as(page, tok, f"/orders/{o2}/payer", ms=5000)
            await shot(page, "test-4-orange-attente")
            cancel(o2, access)

        # 4. Orange Money : paiement reçu.
        o3 = new_order(access)
        if o3:
            pay("start", access, order_id=o3, operator="ORANGE_MONEY", phone="70123456", otp="123456")
            time.sleep(7)
            await open_as(page, tok, f"/orders/{o3}/payer")
            await shot(page, "test-5-paiement-recu")
            await open_as(page, tok, f"/orders/{o3}/merci")
            await shot(page, "test-5b-commande-passee")

        # 5. Mauvais code Orange : refus immédiat, rien n'est lancé.
        o4 = new_order(access)
        if o4:
            pay("start", access, order_id=o4, operator="ORANGE_MONEY", phone="70123456", otp="000000")
            # 6. Moov Money, solde insuffisant (…01) : la commande reste à payer.
            pay("start", access, order_id=o4, operator="MOOV_MONEY", phone="70123401")
            time.sleep(7)
            pay("status", access, order_id=o4)
            await open_as(page, tok, f"/orders/{o4}/payer")
            await shot(page, "test-6-moov-solde-insuffisant")
            cancel(o4, access)

        # 7. Wave : attente puis « Arrêter ce paiement ».
        o5 = new_order(access)
        if o5:
            pay("start", access, order_id=o5, operator="WAVE", phone="70123403")
            await open_as(page, tok, f"/orders/{o5}/payer", ms=6000)
            await shot(page, "test-7-wave-attente")
            if await tap_text(page, "Arrêter ce paiement", wait=5000):
                await shot(page, "test-8-paiement-arrete")
            cancel(o5, access)

        # 8. Saisie réelle à l'écran : code Orange tapé puis « Payer ».
        o6 = new_order(access)
        if o6:
            await open_as(page, tok, f"/orders/{o6}/payer?op=ORANGE_MONEY&tel=70123456")
            try:
                await tap_text(page, "Code reçu par SMS", wait=800)
                await page.keyboard.type("123456")
                await page.wait_for_timeout(800)
                await shot(page, "test-9a-code-tape")
                if await tap_text(page, "Payer 1", wait=1500) or await tap_text(page, "Payer", wait=1500):
                    await shot(page, "test-9b-apres-payer")
                    await page.wait_for_timeout(9000)
                    await shot(page, "test-9c-quelques-secondes-apres")
            except Exception as e:  # noqa
                print("saisie", e)

        await b.close()
    print(json.dumps(http("GET", "/rest/v1/orders?select=id,status&order=created_at", token=access)))


asyncio.run(main())
