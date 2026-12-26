"""Captures du choix de famille (base Supabase LOCALE de démonstration).

Usage : python shot.py API_URL ANON_KEY OUT_DIR avant|apres
Compte fictif demo.seller@marketplace.test, jamais la base en ligne.
"""
import asyncio
import json
import sys
import urllib.error
import urllib.request

from playwright.async_api import async_playwright

API, KEY, OUT, PHASE = sys.argv[1:5]
WEB = "http://localhost:8080"
SELLER = "vendeuse.demo@marketplace.test"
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
                await loc.first.click(timeout=5000)
                await page.wait_for_timeout(wait)
                return True
        except Exception as e:  # noqa
            print("clic", text, e)
    print("introuvable :", text)
    return False


async def scroll(page, n, x=196, y=560):
    await page.mouse.move(x, y)
    for _ in range(abs(n)):
        await page.mouse.wheel(0, 300 if n > 0 else -300)
        await page.wait_for_timeout(250)
    await page.wait_for_timeout(1500)


async def search(page, text):
    await semantics(page)
    box = page.get_by_role("textbox")
    try:
        await box.first.click(timeout=5000)
        await page.keyboard.type(text, delay=60)
        await page.wait_for_timeout(2000)
    except Exception as e:  # noqa
        print("recherche", e)


async def unlock_if_needed(page):
    await semantics(page)
    if await page.get_by_text("code personnel", exact=False).count():
        for d in CODE:
            await tap(page, d, exact=True, wait=400)
        await page.wait_for_timeout(4000)


async def main():
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": SELLER, "password": PASSWORD})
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
        await page.goto(WEB + "/#/seller/shop")
        await page.wait_for_timeout(10000)
        await unlock_if_needed(page)
        await page.wait_for_timeout(3000)
        await scroll(page, 3)
        await shot(page, "1-ma-boutique")

        if PHASE == "avant":
            await tap(page, "Catégories", wait=4000)
            await shot(page, "2-choix")
            await scroll(page, 6)
            await shot(page, "3-choix-suite")
            await search(page, "Beauté")
            await tap(page, "Beauté, hygiène et soins", wait=2500)
            await shot(page, "4-catalogue")
        else:
            await tap(page, "Famille de produits", wait=4000)
            await shot(page, "2-choix")
            await scroll(page, 6)
            await shot(page, "3-choix-suite")
            await search(page, "Beauté")
            await tap(page, "Beauté, hygiène et soins", wait=2500)
            await tap(page, "Rasage", wait=1200)
            await tap(page, "Ongles et manucure", wait=1200)
            await shot(page, "4-catalogue")
            await scroll(page, 4)
            await shot(page, "4b-catalogue-suite")
            await tap(page, "Changer de famille", exact=True, wait=2500)
            await search(page, "Mode femme")
            await tap(page, "Mode femme", wait=2500)
            await shot(page, "5-mode-femme")
            await scroll(page, 4)
            await tap(page, "Parfums", wait=1500) if False else None
            await tap(page, "Mode homme", wait=2000)
            await shot(page, "6-mode-femme-et-homme")
            await tap(page, "Enregistrer", wait=5000)
            await shot(page, "7-ma-boutique-apres")
        await b.close()


asyncio.run(main())
