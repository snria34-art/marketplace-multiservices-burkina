"""Captures du parcours client, sur une base Supabase LOCALE de démonstration.

Usage : python shot.py API_URL ANON_KEY OUT_DIR
Aucune donnée réelle : client fictif demo.customer@marketplace.test (seed local).
"""
import json, sys, time, uuid, urllib.request, urllib.error, asyncio
from playwright.async_api import async_playwright

API, KEY, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
WEB = "http://localhost:8080"
EMAIL, PASSWORD = "awa.demo@marketplace.test", "DemoOnly-2026!"
PRODUCT = "de300000-0000-4000-8001-000000000001"
PRODUCT2 = "de300000-0000-4000-8001-000000000002"
SHOP = "de300000-0000-4000-8000-000000000101"
log = []


def http(method, path, body=None, token=None):
    req = urllib.request.Request(API + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("apikey", KEY)
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", "Bearer " + (token or KEY))
    if method == "POST" and path.startswith("/rest/v1/") and "/rpc/" not in path:
        req.add_header("Prefer", "return=representation")
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read().decode() or "null"
            return json.loads(raw)
    except urllib.error.HTTPError as e:
        msg = f"{method} {path} -> {e.code} {e.read().decode()[:400]}"
        print(msg); log.append(msg)
        return None


def rpc(name, params, token):
    return http("POST", f"/rest/v1/rpc/{name}", params, token)


async def settle(page, ms=7000):
    await page.wait_for_timeout(ms)


async def shot(page, name):
    await page.screenshot(path=f"{OUT}/{name}.png")
    print("capture", name); log.append("capture " + name)


async def go(page, path, name, scroll=0, ms=7000):
    # Rechargement complet à chaque écran (sinon seul le # change et la session déposée n'est pas relue).
    await page.goto("about:blank")
    await page.goto(WEB + "/#" + path)
    await settle(page, ms)
    if scroll:
        await page.mouse.move(196, 500)
        for _ in range(scroll):
            await page.mouse.wheel(0, 300)
            await page.wait_for_timeout(350)
        await page.wait_for_timeout(2500)
    await shot(page, name)


async def semantics(page):
    try:
        await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder');
                                     if (p) p.click(); }""")
        await page.wait_for_timeout(1500)
    except Exception as e:  # noqa
        print("semantique", e)


async def tap(page, text, exact=False):
    await semantics(page)
    for loc in (page.get_by_role("button", name=text, exact=exact),
                page.get_by_text(text, exact=exact)):
        try:
            if await loc.count():
                await loc.first.click(timeout=5000)
                await page.wait_for_timeout(3000)
                return True
        except Exception as e:  # noqa
            print("clic", text, e)
    print("introuvable :", text); log.append("introuvable : " + text)
    return False


async def main():
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                  is_mobile=True, has_touch=True, locale="fr-FR")
        page = await ctx.new_page()

        # ---------- Visiteur non connecté
        await go(page, "/", "01-accueil", ms=10000)
        await go(page, "/", "02-accueil-suite", scroll=6)
        await go(page, "/auth", "03-connexion")
        if await tap(page, "Créer un nouveau compte"):
            await shot(page, "04-inscription")
        await go(page, "/recherche?q=riz", "05-recherche")
        await go(page, "/product/" + PRODUCT, "06-fiche-article")
        await go(page, "/product/" + PRODUCT, "07-fiche-article-suite", scroll=9)
        await go(page, "/product/" + PRODUCT, "08-fiche-article-bas", scroll=24)
        await go(page, "/boutique/" + SHOP, "09-boutique")

        # ---------- Connexion du client de démonstration (session déposée comme l'app le fait)
        tok = http("POST", "/auth/v1/token?grant_type=password", {"email": EMAIL, "password": PASSWORD})
        if not tok:
            print("connexion démo impossible"); await b.close(); return
        access = tok["access_token"]
        await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
        await go(page, "/moi", "10-moi-connecte", ms=9000)

        # ---------- Panier
        rpc("add_to_cart", {"p_product_id": PRODUCT2, "p_quantity": 1, "p_variant_id": None}, access)
        await go(page, "/cart", "11-panier")
        carts = http("GET", "/rest/v1/carts?select=id&status=eq.ACTIVE", token=access) or []
        cart_id = carts[0]["id"] if carts else None
        print("panier", cart_id)

        # ---------- Validation de la commande (paiement à la livraison)
        order_id = None
        if cart_id:
            await go(page, f"/checkout/{cart_id}", "12-commande-adresse", ms=9000)
            await go(page, f"/checkout/{cart_id}", "13-commande-suite", scroll=8)
            # Choix « Payer à la livraison » (clic à l'endroit du bouton radio, écran défilé)
            await page.mouse.click(40, 738)
            await page.wait_for_timeout(2000)
            await shot(page, "13b-commande-paiement-a-la-livraison")
            addr = (http("GET", "/rest/v1/delivery_addresses?select=id,latitude,longitude&limit=1", token=access) or [None])[0]
            if addr:
                quote = rpc("calculate_delivery_fee", {"p_cart_id": cart_id, "p_delivery_address": addr}, access)
                print("devis", quote)
                fee = (quote or {}).get("customer_fee", 0) if isinstance(quote, dict) else 0
                rpc("set_cart_delivery_time", {"p_at": None}, access)
                oid = rpc("checkout_cart", {"p_cart_id": cart_id, "p_delivery_address": {"id": addr["id"]},
                                            "p_delivery_fee": fee, "p_coupon_code": None,
                                            "p_idempotency_key": str(uuid.uuid4())}, access)
                if oid:
                    order_id = str(oid).strip('"')
                    rpc("choose_cash_on_delivery", {"p_order_id": order_id}, access)
        print("commande", order_id)

        # ---------- Suivi
        if order_id:
            await go(page, f"/orders/{order_id}", "14-commande-confirmee", ms=9000)
            await go(page, f"/orders/{order_id}", "15-commande-detail-suite", scroll=8)
        await go(page, "/orders", "16-mes-commandes")
        if order_id:
            await go(page, f"/delivery/{order_id}", "17-suivi-livraison", ms=9000)
        open(f"{OUT}/order_id.txt", "w").write(order_id or "")
        await b.close()


async def after_delivery():
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": EMAIL, "password": PASSWORD})
    order_id = open(f"{OUT}/order_id.txt").read().strip()
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                  is_mobile=True, has_touch=True, locale="fr-FR")
        page = await ctx.new_page()
        await page.goto(WEB + "/")
        await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
        if order_id:
            await go(page, f"/orders/{order_id}", "18-commande-livree", ms=9000)
            # Ouvre la liste des articles : clic sur le sous-titre « Livrée • … » du
            # bloc boutique (le titre, lui, ouvre la page de la boutique).
            await page.mouse.click(80, 582)
            await page.wait_for_timeout(2500)
            await page.mouse.move(196, 500)
            for _ in range(4):
                await page.mouse.wheel(0, 300)
                await page.wait_for_timeout(350)
            await page.wait_for_timeout(1500)
            await shot(page, "19-articles-recus-a-noter")
            if await tap(page, "Noter", exact=True):
                await shot(page, "20-donner-son-avis")
        for path, name in [("/discussions", "21-discussions-boutiques"), ("/notifications", "22-notifications"),
                           ("/mes-adresses", "23-mes-adresses"), ("/mes-coupons", "24-mes-coupons"),
                           ("/avantages", "25-avantages"), ("/group-buy", "26-achats-groupes"),
                           ("/restaurants", "27-restaurants"), ("/aide", "28-aide"),
                           ("/parametres", "29-parametres")]:
            await go(page, path, name)
        await b.close()


# Écrans client supplémentaires (tous les menus de l'app), dans l'ordre d'un client qui explore.
CLIENT_PLUS = [
    ("/modules", "c01-tous-les-modules"), ("/services", "c02-services"),
    ("/promotions", "c03-promotions"), ("/top-ventes", "c04-top-ventes"),
    ("/vus-recemment", "c05-vus-recemment"), ("/follows", "c06-favoris-et-boutiques-suivies"),
    ("/expiry", "c07-bientot-perimes"), ("/devis", "c08-mes-demandes-de-devis"),
    ("/mes-echantillons", "c09-mes-echantillons"), ("/parrainage", "c10-parrainage"),
    ("/portefeuille", "c11-portefeuille"), ("/profil", "c12-mon-profil"),
    ("/villes", "c13-villes-et-secteurs"), ("/messages", "c14-messages"),
    ("/notifications/preferences", "c15-reglages-notifications"),
    ("/confidentialite", "c16-confidentialite-du-compte"), ("/assistante", "c17-assistante-achats"),
    ("/partenaire", "c18-devenir-fournisseur"), ("/revendeur", "c19-revendeur"),
    ("/transport", "c20-transport"), ("/mechanics", "c21-mecaniciens"),
    ("/rides", "c22-taxi"), ("/rentals", "c23-location"), ("/real-estate", "c24-immobilier"),
    ("/accommodations", "c25-hebergement"), ("/events", "c26-evenements"), ("/jobs", "c27-emplois"),
    ("/professionals", "c28-professionnels"), ("/agriculture", "c29-agriculture"),
    ("/freight", "c30-fret"), ("/health", "c31-sante"), ("/beauty", "c32-beaute"),
    ("/home-services", "c33-services-a-domicile"), ("/digital", "c34-numerique"),
    ("/training", "c35-formations"), ("/creative", "c36-creatifs"), ("/parcels", "c37-colis"),
    ("/legal/cgu", "c38-conditions-generales"), ("/legal/reglement", "c39-reglement"),
    ("/legal/confidentialite", "c40-politique-confidentialite"),
]

# Écrans de l'espace fournisseur.
FOURNISSEUR = [
    ("/seller", "f01-espace-vendeur"), ("/seller/dashboard", "f02-tableau-de-bord"),
    ("/seller/orders", "f03-commandes-recues"), ("/seller/products", "f04-mes-produits"),
    ("/seller/stock", "f05-stock"), ("/seller/shop", "f06-ma-boutique"),
    ("/seller/stats", "f07-statistiques"), ("/seller/finance", "f08-finances-et-paiements"),
    ("/seller/clients", "f09-mes-clients"), ("/seller/reviews", "f10-avis-recus"),
    ("/seller/questions", "f11-questions-des-clients"), ("/seller/coupons", "f12-coupons"),
    ("/seller/promotions", "f13-promotions"), ("/seller/ventes-flash", "f14-ventes-flash"),
    ("/seller/marketing", "f15-marketing"), ("/seller/publicite", "f16-publicite"),
    ("/seller/annonces", "f17-annonces"), ("/seller/devis", "f18-demandes-de-devis"),
    ("/seller/echantillons", "f19-echantillons"), ("/seller/forfait", "f20-forfait"),
    ("/seller/fiscal", "f21-infos-fiscales"), ("/seller/rapport-mensuel", "f22-rapport-mensuel"),
    ("/seller/vacances", "f23-mode-vacances"), ("/seller/agents", "f24-equipe"),
    ("/seller/assistante-ia", "f25-assistante-ia"), ("/seller/agents-ia", "f26-agents-ia"),
    ("/seller/restaurant", "f27-restaurant"), ("/seller/moderation", "f28-moderation"),
    ("/seller/settings", "f29-parametres-boutique"), ("/litiges", "f30-litiges"),
    ("/discussions", "f31-discussions-clients"), ("/caisse", "f32-caisse"),
]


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
    if not oid:
        return None
    oid = str(oid).strip('"')
    rpc("choose_cash_on_delivery", {"p_order_id": oid}, access)
    return oid


PIN = "472915"  # code personnel fictif du vendeur de démonstration (base locale uniquement)
# Centre des touches du pavé (écran 393 px), au cas où la sémantique ne les trouve pas.
PAD = {"1": (81, 282), "2": (196, 282), "3": (311, 282), "4": (81, 354), "5": (196, 354),
       "6": (311, 354), "7": (81, 426), "8": (196, 426), "9": (311, 426), "0": (196, 497)}


async def unlock(page):
    """Tape le code personnel si l'espace pro est verrouillé."""
    await semantics(page)
    locked = await page.get_by_text("code personnel").count() or await page.get_by_text("Entrez votre code").count()
    if not locked:
        return
    for d in PIN:
        box = None
        try:
            loc = page.get_by_role("button", name=d, exact=True)
            if await loc.count():
                box = await loc.first.bounding_box()
        except Exception:  # noqa
            box = None
        x, y = (box["x"] + box["width"] / 2, box["y"] + box["height"] / 2) if box else PAD[d]
        await page.mouse.click(x, y)
        await page.wait_for_timeout(250)
    await page.wait_for_timeout(6000)


async def browse_as(email, pages, pin=False):
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": email, "password": PASSWORD})
    if not tok:
        print("connexion impossible", email); return
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                  is_mobile=True, has_touch=True, locale="fr-FR")
        page = await ctx.new_page()
        await page.goto(WEB + "/")
        await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
        for path, name in pages:
            try:
                if pin:
                    await page.goto("about:blank")
                    await page.goto(WEB + "/#" + path)
                    await settle(page)
                    await unlock(page)
                    await shot(page, name)
                    continue
                await go(page, path, name)
            except Exception as e:  # noqa
                print("échec", path, e); log.append(f"échec {path}")
        await b.close()


async def client_plus():
    await browse_as(EMAIL, CLIENT_PLUS)


PDD = [("/follows", "n01-suivis", 0), ("/follows", "n02-suivis-suite", 5),
       ("/promotions", "n03-reductions", 0), ("/promotions", "n04-reductions-suite", 5),
       ("/promotions", "n05-reductions-fin", 10), ("/mes-suivis", "n06-mes-suivis", 0)]


async def pdd():
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": EMAIL, "password": PASSWORD})
    if not tok:
        print("connexion impossible", EMAIL); return
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
                                  is_mobile=True, has_touch=True, locale="fr-FR")
        page = await ctx.new_page()
        await page.goto(WEB + "/")
        await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
        for path, name, scroll in PDD:
            try:
                await go(page, path, name, scroll=scroll)
            except Exception as e:  # noqa
                print("échec", path, e); log.append(f"échec {path}")
        await b.close()


async def fournisseur():
    # Une commande à préparer pour que l'espace vendeur ait quelque chose à montrer.
    tok = http("POST", "/auth/v1/token?grant_type=password", {"email": EMAIL, "password": PASSWORD})
    if tok:
        print("commande à préparer", place_cod_order(tok["access_token"], "de300000-0000-4000-8001-000000000003"))
    vtok = http("POST", "/auth/v1/token?grant_type=password",
                {"email": "vendeur.demo@marketplace.test", "password": PASSWORD})
    if vtok:
        print("code personnel", rpc("set_personal_code", {"p_new_code": PIN, "p_current_code": None},
                                    vtok["access_token"]))
    await browse_as("vendeur.demo@marketplace.test", FOURNISSEUR, pin=True)


if __name__ == "__main__":
    step = sys.argv[4] if len(sys.argv) > 4 else "avant"
    asyncio.run({"avant": main, "apres": after_delivery, "plus": client_plus,
                 "fournisseur": fournisseur, "pdd": pdd}[step]())
    open(f"{OUT}/journal-{step}.txt", "w").write("\n".join(log))
