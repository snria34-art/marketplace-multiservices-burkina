"""Captures des écrans principaux (client, vendeur, admin) sur la base LOCALE de démo.

Usage : python shot.py API_URL ANON_KEY WEB_URL OUT_DIR DATA_JSON
Comptes fictifs : awa (cliente), fatou (vendeuse), admin (administratrice).
"""
import asyncio
import json
import sys
import urllib.error
import urllib.request

from playwright.async_api import async_playwright

API, KEY, WEB, OUT, DATA = sys.argv[1:6]
DATA = json.load(open(DATA))
PASSWORD = "DemoOnly-2026!"
PRODUCT = "de300000-0000-4000-8001-000000000001"
SHOP = "de300000-0000-4000-8000-000000000101"
log = []


def token(email):
    req = urllib.request.Request(API + "/auth/v1/token?grant_type=password", method="POST",
                                 data=json.dumps({"email": email, "password": PASSWORD}).encode())
    req.add_header("apikey", KEY)
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req) as r:
            return json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        print("connexion", email, e.code, e.read().decode()[:200])
        return None


async def shot(page, name):
    await page.screenshot(path=f"{OUT}/{name}.png")
    print("capture", name)
    log.append("capture " + name)


async def scroll(page, n):
    await page.mouse.move(196, 500)
    for _ in range(n):
        await page.mouse.wheel(0, 300)
        await page.wait_for_timeout(350)
    await page.wait_for_timeout(2500)


async def load(page, path, ms=8000):
    """Rechargement complet (la session déposée est relue)."""
    await page.goto("about:blank")
    await page.goto(WEB + "/#" + path)
    await page.wait_for_timeout(ms)


async def hop(page, path, ms=6000):
    """Navigation interne sans rechargement (le code personnel reste ouvert)."""
    await page.evaluate("p => { window.location.hash = p; }", "#" + path)
    await page.wait_for_timeout(ms)


async def semantics(page):
    try:
        await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder');
                                     if (p) p.click(); }""")
        await page.wait_for_timeout(1500)
    except Exception as e:  # noqa: BLE001
        print("semantique", e)


async def unlock(page, code):
    await semantics(page)
    for digit in code:
        key = page.get_by_role("button", name=digit, exact=True)
        try:
            await key.first.click(timeout=5000)
            await page.wait_for_timeout(300)
        except Exception as e:  # noqa: BLE001
            print("touche", digit, e)
            log.append("touche introuvable " + digit)
            return
    await page.wait_for_timeout(5000)


async def signed_in(page, email):
    tok = token(email)
    if not tok:
        return False
    await page.goto(WEB + "/")
    await page.wait_for_timeout(1500)
    await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
    return True


async def main():
    async with async_playwright() as p:
        browser = await p.chromium.launch()

        async def context():
            return await browser.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                             is_mobile=True, has_touch=True, locale="fr-FR")

        # ---------------- Cliente
        ctx = await context()
        page = await ctx.new_page()
        await load(page, "/", ms=11000)
        await shot(page, "01-accueil")
        await scroll(page, 6)
        await shot(page, "02-accueil-suite")
        await load(page, "/product/" + PRODUCT)
        await shot(page, "03-fiche-article")
        await scroll(page, 9)
        await shot(page, "04-fiche-article-suite")
        await load(page, "/boutique/" + SHOP)
        await shot(page, "05-boutique")
        if await signed_in(page, "awa.demo@marketplace.test"):
            await load(page, "/cart")
            await shot(page, "06-panier")
            await load(page, "/orders")
            await shot(page, "07-mes-commandes")
            if DATA.get("order_id"):
                await load(page, "/orders/" + DATA["order_id"], ms=9000)
                await shot(page, "08-commande-detail")
            await load(page, "/promotions")
            await shot(page, "09-reductions")
            await load(page, "/moi")
            await shot(page, "10-moi")
        await ctx.close()

        # ---------------- Vendeuse
        ctx = await context()
        page = await ctx.new_page()
        if await signed_in(page, "fatou.demo@marketplace.test"):
            await load(page, "/seller/dashboard", ms=9000)
            await shot(page, "11-code-personnel")
            await unlock(page, DATA["code"])
            await shot(page, "12-vendeur-tableau-de-bord")
            for path, name in [("/seller", "13-vendeur-outils"), ("/seller/products", "14-vendeur-articles"),
                               ("/seller/orders", "15-vendeur-commandes")]:
                await hop(page, path)
                await shot(page, name)
        await ctx.close()

        # ---------------- Administratrice
        ctx = await context()
        page = await ctx.new_page()
        if await signed_in(page, "admin.demo@marketplace.test"):
            await load(page, "/admin", ms=9000)
            await unlock(page, DATA["code"])
            await shot(page, "16-admin-tableau-de-bord")
            await scroll(page, 4)
            await shot(page, "17-admin-tableau-de-bord-suite")
            for path, name in [("/admin/commandes", "18-admin-commandes"), ("/admin/etat-app", "19-admin-etat-app")]:
                await hop(page, path)
                await shot(page, name)
        await ctx.close()
        await browser.close()


asyncio.run(main())
open(f"{OUT}/journal.txt", "w").write("\n".join(log))
