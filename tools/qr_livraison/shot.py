"""Captures du code QR de livraison, sur une base Supabase LOCALE de démonstration.

Usage : python shot.py API_URL ANON_KEY OUT_DIR PHASE
  PHASE = commande : la cliente fictive passe une commande (paiement à la livraison)
  PHASE = qr       : colis en route -> code QR client, scan par le livreur, nouvel essai,
                     caméra absente, commande livrée.
Aucune donnée réelle : comptes fictifs @marketplace.test sur une base jetable.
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
COURIER = "livreur.demo@marketplace.test"
PRODUCT = "de300000-0000-4000-8001-000000000002"
VIDEO = "/tmp/qr-client.y4m"
STAFF_CODE = "482917"  # code personnel fictif du livreur de démonstration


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


async def hash_go(page, path, ms=6000):
    """Change d'écran sans recharger l'App (le code personnel reste saisi)."""
    await page.evaluate("p => { window.location.hash = '#' + p; }", path)
    await page.wait_for_timeout(ms)


async def unlock(page):
    """Les professionnels saisissent leur code personnel à chaque ouverture de l'App."""
    for digit in STAFF_CODE:
        await tap_text(page, digit, exact=True, wait=400)
    await page.wait_for_timeout(4000)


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


def write_qr_video(payload):
    """Vidéo de caméra factice (format Y4M) qui montre le code QR du client."""
    import qrcode
    from PIL import Image

    w, h = 640, 480
    qr = qrcode.make(payload, box_size=6, border=4).convert("L")
    side = min(420, qr.size[0])
    qr = qr.resize((side, side), Image.NEAREST)
    frame = Image.new("L", (w, h), 255)
    frame.paste(qr, ((w - side) // 2, (h - side) // 2))
    y = frame.tobytes()
    uv = bytes([128]) * ((w // 2) * (h // 2))
    with open(VIDEO, "wb") as f:
        f.write(f"YUV4MPEG2 W{w} H{h} F10:1 Ip A1:1 C420jpeg\n".encode())
        for _ in range(30):
            f.write(b"FRAME\n" + y + uv + uv)


def order_id():
    return open(f"{OUT}/order_id.txt").read().strip()


async def phase_commande(p):
    tok = login(CUSTOMER)
    access = tok["access_token"]
    rpc("add_to_cart", {"p_product_id": PRODUCT, "p_quantity": 1, "p_variant_id": None}, access)
    carts = http("GET", "/rest/v1/carts?select=id&status=eq.ACTIVE", token=access) or []
    addr = (http("GET", "/rest/v1/delivery_addresses?select=id,latitude,longitude&limit=1", token=access) or [None])[0]
    cart_id = carts[0]["id"]
    quote = rpc("calculate_delivery_fee", {"p_cart_id": cart_id, "p_delivery_address": addr}, access)
    fee = quote.get("customer_fee", 0) if isinstance(quote, dict) else 0
    oid = rpc("checkout_cart", {"p_cart_id": cart_id, "p_delivery_address": {"id": addr["id"]},
                                "p_delivery_fee": fee, "p_coupon_code": None,
                                "p_idempotency_key": str(uuid.uuid4())}, access)
    oid = str(oid).strip('"')
    rpc("choose_cash_on_delivery", {"p_order_id": oid}, access)
    rpc("confirm_cod_order", {"p_order_id": oid}, access)
    open(f"{OUT}/order_id.txt", "w").write(oid)
    print("commande", oid)

    b = await p.chromium.launch()
    ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                              is_mobile=True, has_touch=True, locale="fr-FR")
    page = await ctx.new_page()
    for n in (0, 4, 8):
        await open_as(page, tok, f"/orders/{oid}", scroll=n)
        await shot(page, f"01-client-avant-livreur-{n}")
    await b.close()


async def phase_qr(p):
    oid = order_id()
    cust = login(CUSTOMER)
    cour = login(COURIER)
    rpc("set_personal_code", {"p_new_code": STAFF_CODE, "p_current_code": None}, cour["access_token"])

    # 1. La cliente voit son code QR (aucun chiffre affiché).
    b = await p.chromium.launch()
    ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                              is_mobile=True, has_touch=True, locale="fr-FR")
    page = await ctx.new_page()
    for n in (0, 4, 8):
        await open_as(page, cust, f"/orders/{oid}", scroll=n)
        await shot(page, f"02-client-code-qr-{n}")
    if await tap_text(page, "Le livreur ne peut pas scanner ?"):
        await shot(page, "03-client-code-de-secours")
    await b.close()

    # 2. Code QR de la cliente (cela remplace celui de l'écran, comme une actualisation).
    res = rpc("my_delivery_qr", {"p_order_id": oid}, cust["access_token"]) or {}
    pkgs = res.get("packages") or []
    if not pkgs:
        print("aucun code QR renvoyé", res)
        return
    payload, pkg = pkgs[0]["qr"], pkgs[0]["package_id"]
    print("colis", pkg, "code QR de", len(payload), "caractères")
    write_qr_video(payload)

    # 3. Le livreur scanne le code QR avec la caméra (caméra factice qui filme le code).
    args = ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream",
            f"--use-file-for-fake-video-capture={VIDEO}"]
    b = await p.chromium.launch(args=args)
    ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                              is_mobile=True, has_touch=True, locale="fr-FR", permissions=["camera"])
    page = await ctx.new_page()
    await open_as(page, cour, "/courier", ms=6000)
    await unlock(page)
    await shot(page, "04-livreur-espace")
    await hash_go(page, f"/courier/livraison/{pkg}", ms=500)
    for i in range(10):
        await shot(page, f"04-livreur-scan-{i:02d}")
        await page.wait_for_timeout(1500)
    status = http("GET", f"/rest/v1/order_packages?select=status&id=eq.{pkg}", token=cour["access_token"])
    print("colis après le scan :", status)

    # 4. Le même code QR une seconde fois : refusé.
    await hash_go(page, "/courier", ms=3000)
    await hash_go(page, f"/courier/livraison/{pkg}", ms=500)
    for i in range(6):
        await shot(page, f"05-livreur-meme-code-{i:02d}")
        await page.wait_for_timeout(1500)
    await b.close()

    # 5. Sans caméra : le livreur peut saisir le code de secours.
    b = await p.chromium.launch()
    ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                              is_mobile=True, has_touch=True, locale="fr-FR")
    page = await ctx.new_page()
    await open_as(page, cour, "/courier", ms=6000)
    await unlock(page)
    await hash_go(page, f"/courier/livraison/{pkg}", ms=8000)
    await shot(page, "06-livreur-sans-camera")
    if await tap_text(page, "Saisir le code de secours"):
        await shot(page, "06b-livreur-saisie-code-de-secours")

    # 6. La cliente après la livraison : plus de code QR.
    await open_as(page, cust, f"/orders/{oid}", scroll=4)
    await shot(page, "07-client-apres-livraison")
    await b.close()


async def main():
    os.makedirs(OUT, exist_ok=True)
    async with async_playwright() as p:
        if PHASE == "commande":
            await phase_commande(p)
        else:
            await phase_qr(p)


asyncio.run(main())
