"""Captures avant/après de l'écran « Moi », sur une base Supabase LOCALE de démo.

Usage : python shot_moi.py API_URL ANON_KEY OUT_DIR
Web « avant » (main) sur le port 8080, « après » (branche) sur 8081.
Aucune donnée réelle : cliente fictive awa.demo@marketplace.test (base locale).
"""
import json, sys, uuid, urllib.request, urllib.error, asyncio
from playwright.async_api import async_playwright

API, KEY, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
EMAIL, PASSWORD = "awa.demo@marketplace.test", "DemoOnly-2026!"
PRODUCTS = ["de300000-0000-4000-8001-000000000001", "de300000-0000-4000-8001-000000000002"]
SHOP = "de300000-0000-4000-8000-000000000101"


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


def rpc(name, params, token):
    return http("POST", f"/rest/v1/rpc/{name}", params, token)


def place_cod_order(access, product_id):
    rpc("add_to_cart", {"p_product_id": product_id, "p_quantity": 1, "p_variant_id": None}, access)
    carts = http("GET", "/rest/v1/carts?select=id&status=eq.ACTIVE", token=access) or []
    addr = (http("GET", "/rest/v1/delivery_addresses?select=id,latitude,longitude&limit=1", token=access) or [None])[0]
    if not carts or not addr:
        return None
    cart_id = carts[0]["id"]
    quote = rpc("calculate_delivery_fee", {"p_cart_id": cart_id, "p_delivery_address": addr}, access)
    fee = quote.get("customer_fee", 0) if isinstance(quote, dict) else 0
    oid = rpc("checkout_cart", {"p_cart_id": cart_id, "p_delivery_address": {"id": addr["id"]},
                                "p_delivery_fee": fee, "p_coupon_code": None,
                                "p_idempotency_key": str(uuid.uuid4())}, access)
    if oid:
        rpc("choose_cash_on_delivery", {"p_order_id": str(oid).strip('"')}, access)
    return oid


async def shoot(page, web, tok, prefix):
    await page.goto(web + "/")
    await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
    for i, scroll in enumerate([0, 5], start=1):
        await page.goto("about:blank")
        await page.goto(web + "/#/moi")
        await page.wait_for_timeout(9000)
        if scroll:
            await page.mouse.move(196, 500)
            for _ in range(scroll):
                await page.mouse.wheel(0, 300)
                await page.wait_for_timeout(350)
            await page.wait_for_timeout(2500)
        await page.screenshot(path=f"{OUT}/{prefix}-{i}.png")
        print("capture", prefix, i)
    if prefix == "apres":
        try:
            await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder'); if (p) p.click(); }""")
            await page.wait_for_timeout(1500)
            await page.get_by_text("Plus de services").first.click(timeout=5000)
            await page.wait_for_timeout(2000)
            await page.screenshot(path=f"{OUT}/apres-3-deplie.png")
            print("capture apres déplié")
        except Exception as e:  # noqa
            print("dépliage", e)


async def main():
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": EMAIL, "password": PASSWORD})
    if not tok:
        print("connexion démo impossible"); return
    access = tok["access_token"]
    # Un peu de vie : une commande à payer, des favoris, une boutique suivie.
    print("commande", place_cod_order(access, PRODUCTS[1]))
    for pid in PRODUCTS:
        rpc("toggle_product_favorite", {"p_product_id": pid}, access)
    rpc("toggle_shop_follow", {"p_shop_id": SHOP}, access)
    async with async_playwright() as p:
        b = await p.chromium.launch()
        for web, prefix in [("http://localhost:8080", "avant"), ("http://localhost:8081", "apres")]:
            ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                      is_mobile=True, has_touch=True, locale="fr-FR")
            page = await ctx.new_page()
            try:
                await shoot(page, web, tok, prefix)
            except Exception as e:  # noqa
                print("échec", prefix, e)
            await ctx.close()
        await b.close()


if __name__ == "__main__":
    asyncio.run(main())
