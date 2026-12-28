"""Captures de l'achat en une étape (base Supabase LOCALE de démonstration).

Usage : python shot.py API_URL ANON_KEY OUT_DIR avant|apres ID_PARFUM
Compte fictif cliente.demo@marketplace.test, jamais la base en ligne.
"""
import asyncio
import json
import sys
import urllib.error
import urllib.request

from playwright.async_api import async_playwright

API, KEY, OUT, PHASE, PERFUME = sys.argv[1:6]
WEB = "http://localhost:8080"
CLIENT = "cliente.demo@marketplace.test"
PASSWORD = "DemoOnly-2026!"
CODE = "482917"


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
        print(method, path, e.code, e.read().decode()[:400])
        return None
    except Exception as e:  # noqa
        print(method, path, e)
        return None


async def shot(page, name):
    await page.screenshot(path=f"{OUT}/{PHASE}-{name}.png")
    print("capture", PHASE, name)


async def semantics(page):
    try:
        await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder');
                                     if (p) p.click(); }""")
        await page.wait_for_timeout(1200)
    except Exception as e:  # noqa
        print("semantique", e)


async def tap(page, text, exact=False, wait=2500):
    await semantics(page)
    for loc in (page.get_by_role("button", name=text, exact=exact), page.get_by_text(text, exact=exact)):
        try:
            if await loc.count():
                await loc.last.click(timeout=5000)
                await page.wait_for_timeout(wait)
                return True
        except Exception as e:  # noqa
            print("clic", text, e)
    print("introuvable :", text)
    return False


async def unlock_if_needed(page):
    await semantics(page)
    if await page.get_by_text("code personnel", exact=False).count():
        for d in CODE:
            await tap(page, d, exact=True, wait=400)
        await page.wait_for_timeout(4000)


async def main():
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": CLIENT, "password": PASSWORD})
    access = tok["access_token"]
    http("POST", "/rest/v1/rpc/set_personal_code", {"p_new_code": CODE, "p_current_code": None}, access)
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                  is_mobile=True, has_touch=True, locale="fr-FR")
        page = await ctx.new_page()
        await page.goto(WEB + "/")
        await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
        await page.goto("about:blank")
        await page.goto(WEB + "/#/product/" + PERFUME)
        await page.wait_for_timeout(12000)
        await unlock_if_needed(page)
        await page.wait_for_timeout(2000)
        await shot(page, "1-fiche")

        await tap(page, "Acheter maintenant", wait=6000)
        await shot(page, "2-acheter-maintenant")

        if PHASE == "apres":
            await tap(page, "35 ml", wait=3000)
            await tap(page, "Plus", exact=True, wait=4000)
            await shot(page, "3-taille-et-quantite")
            await tap(page, "Paiement", wait=2500)
            await shot(page, "4-paiement")
            await tap(page, "Payer à la livraison", wait=3000)
            await tap(page, "Valider la commande", wait=9000)
            await shot(page, "5-commande-passee")
            await page.goto(WEB + "/#/cart")
            await page.wait_for_timeout(9000)
            await shot(page, "6-panier-intact")
        await b.close()


asyncio.run(main())
