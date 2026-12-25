"""Vérification réelle du parcours d'une commande, de l'article à la livraison.

BASE SUPABASE LOCALE DE TEST UNIQUEMENT (GitHub Actions), comptes fictifs @marketplace.test.
Chaque étape est faite dans l'App (version web) comme le ferait la personne,
puis vérifiée dans la base. Si l'écran ne permet pas l'étape, l'étape est notée
« ne marche pas » et le script la fait par le serveur pour pouvoir tester la suite.

Usage : python verif.py API_URL ANON_KEY OUT_DIR
Sortie : OUT_DIR/NN-*.png, OUT_DIR/resultats.json, OUT_DIR/resultats.md
"""
import asyncio
import json
import os
import re
import subprocess
import sys
import traceback
import urllib.error
import urllib.request
import uuid

from playwright.async_api import async_playwright

API, KEY, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
WEB = "http://localhost:8080"
DB = "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
PASSWORD = "DemoOnly-2026!"
AWA = "awa.demo@marketplace.test"
FATOU = "fatou.demo@marketplace.test"
SELLER = "vendeur.demo@marketplace.test"
COURIER = "livreur.demo@marketplace.test"
STAFF_CODE = "482917"  # code personnel fictif (vendeur et livreur de test)
PHOTO = "/tmp/photo-colis.jpg"
VIDEO = "/tmp/qr-client.y4m"
VIEW = dict(viewport={"width": 393, "height": 852}, device_scale_factor=2.75,
            is_mobile=True, has_touch=True, locale="fr-FR")
GEO = {"latitude": 12.3690, "longitude": -1.5230}

RESULTS = []
N = [0]


# ---------------------------------------------------------------- outils
def http(method, path, body=None, token=None):
    req = urllib.request.Request(API + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("apikey", KEY)
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", "Bearer " + (token or KEY))
    try:
        with urllib.request.urlopen(req) as r:
            return json.loads(r.read().decode() or "null"), None
    except urllib.error.HTTPError as e:
        return None, f"{e.code} {e.read().decode()[:300]}"


def rpc(name, params, tok):
    data, err = http("POST", f"/rest/v1/rpc/{name}", params, tok["access_token"])
    if err:
        print(f"rpc {name} -> {err}")
    return data, err


def login(email):
    data, err = http("POST", "/auth/v1/token?grant_type=password", {"email": email, "password": PASSWORD})
    if err:
        raise RuntimeError(f"connexion {email} : {err}")
    return data


def sql(q):
    r = subprocess.run(["psql", DB, "-At", "-F", "|", "-c", q], capture_output=True, text=True)
    if r.returncode:
        print("SQL", q[:120], r.stderr[:300])
    return r.stdout.strip()


def record(step, ok, detail, grave="moyen", shots=()):
    RESULTS.append({"etape": step, "ok": ok, "detail": detail, "gravite": None if ok else grave,
                    "captures": list(shots)})
    print(("OK   " if ok else "KO   ") + step + " : " + detail)


async def shot(page, name):
    N[0] += 1
    fname = f"{N[0]:02d}-{name}.png"
    try:
        await page.screenshot(path=f"{OUT}/{fname}")
    except Exception as e:  # noqa
        print("capture impossible", name, e)
    return fname


async def semantics(page):
    try:
        await page.evaluate("""() => { const p = document.querySelector('flt-semantics-placeholder');
                                     if (p) p.click(); }""")
        await page.wait_for_timeout(800)
    except Exception:  # noqa
        pass


async def tap(page, *labels, wait=2500, exact=False):
    """Touche le premier bouton ou texte trouvé parmi labels (texte ou regex)."""
    await semantics(page)
    for label in labels:
        name = re.compile(label, re.I) if isinstance(label, str) and not exact else label
        for loc in (page.get_by_role("button", name=name), page.get_by_role("radio", name=name),
                    page.get_by_role("checkbox", name=name), page.get_by_role("menuitem", name=name),
                    page.get_by_text(name)):
            try:
                if await loc.count():
                    await loc.last.click(timeout=4000)
                    await page.wait_for_timeout(wait)
                    return label
            except Exception as e:  # noqa
                print("clic", label, str(e)[:120])
    print("introuvable :", labels)
    return None


async def fill(page, label, text):
    await semantics(page)
    for loc in (page.get_by_role("textbox", name=re.compile(label, re.I)), page.get_by_role("textbox")):
        try:
            if await loc.count():
                await loc.last.click(timeout=3000)
                await loc.last.fill(text, timeout=3000)
                await page.wait_for_timeout(600)
                return True
        except Exception as e:  # noqa
            print("saisie", label, str(e)[:120])
    return False


async def visible_text(page):
    await semantics(page)
    try:
        return await page.evaluate("() => document.querySelector('flt-semantics-host, flutter-view')?.innerText || ''")
    except Exception:  # noqa
        return ""


async def scroll(page, n, step=320):
    await page.mouse.move(196, 500)
    for _ in range(n):
        await page.mouse.wheel(0, step)
        await page.wait_for_timeout(250)
    await page.wait_for_timeout(1500)


async def open_as(page, tok, path, ms=8000):
    await page.goto(WEB + "/")
    await page.evaluate("t => localStorage.setItem('sb-127-auth-token', t)", json.dumps(tok))
    await page.goto("about:blank")
    await page.goto(WEB + "/#" + path)
    await page.wait_for_timeout(ms)


async def go(page, path, ms=6000):
    """Change d'écran sans recharger l'App (le code personnel reste saisi)."""
    await page.evaluate("p => { window.location.hash = '#' + p; }", path)
    await page.wait_for_timeout(ms)


async def unlock(page):
    txt = await visible_text(page)
    if "code personnel" not in txt.lower():
        return
    for digit in STAFF_CODE:
        await tap(page, f"^{digit}$", wait=350)
    await page.wait_for_timeout(3500)


def make_photo():
    from PIL import Image, ImageDraw
    img = Image.new("RGB", (800, 600), (230, 200, 160))
    ImageDraw.Draw(img).rectangle([200, 150, 600, 450], fill=(160, 110, 60))
    img.save(PHOTO, "JPEG")


def write_qr_video(payload):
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


async def new_page(b, camera=False):
    perms = ["geolocation"] + (["camera"] if camera else [])
    ctx = await b.new_context(**VIEW, geolocation=GEO, permissions=perms)
    page = await ctx.new_page()
    # Photo du colis : le sélecteur de fichier reçoit une photo de test.
    page.on("filechooser", lambda fc: asyncio.ensure_future(fc.set_files(PHOTO)))
    page.on("dialog", lambda d: asyncio.ensure_future(d.dismiss()))
    page.on("console", lambda m: print("console", m.type, m.text[:300]) if m.type in ("error", "warning") else None)
    page.on("filechooser", lambda fc: print("selecteur de fichier ouvert"))
    return page


def cart_lines(user_email):
    return sql(f"""select ci.id, p.name, ci.quantity, ci.unit_price::text,
                         coalesce(ci.kitchen_note, '')
                    from public.cart_items ci join public.carts c on c.id = ci.cart_id
                    join public.products p on p.id = ci.product_id
                   where c.status = 'ACTIVE' and c.customer_id = (select id from auth.users where email='{user_email}')""")


def cart_lines_simple(user_email):
    return sql(f"""select p.name || ' x' || ci.quantity from public.cart_items ci join public.carts c on c.id = ci.cart_id
                    join public.products p on p.id = ci.product_id
                   where c.status = 'ACTIVE' and c.customer_id = (select id from auth.users where email='{user_email}')""")


def last_order(user_email):
    return sql(f"""select id from public.orders where customer_id = (select id from auth.users where email='{user_email}')
                   order by created_at desc limit 1""")


def order_state(oid):
    return sql(f"""select o.status || ' / ' ||
                          coalesce(string_agg(og.status::text || ':' || coalesce(op.status::text,'-'), ', '), '')
                     from public.orders o left join public.order_groups og on og.order_id = o.id
                     left join public.order_packages op on op.order_group_id = og.id
                    where o.id = '{oid}' group by o.id, o.status""")


def clear_cart(tok):
    for cid in filter(None, sql(f"""select ci.id from public.cart_items ci join public.carts c on c.id = ci.cart_id
               where c.status='ACTIVE' and c.customer_id='{tok['user']['id']}'""").splitlines()):
        sql(f"delete from public.cart_items where id = '{cid}'")


# ---------------------------------------------------------------- étapes
async def fiche_et_panier(b, cust, product_id, kind, menu_item_id=None, option_label=None):
    """Ajout au panier depuis la fiche article, dans l'App."""
    page = await new_page(b)
    await open_as(page, cust, f"/product/{product_id}")
    s1 = await shot(page, f"fiche-{kind}-haut")
    await scroll(page, 3)
    s2 = await shot(page, f"fiche-{kind}-suite")
    before = len(cart_lines(cust["user"]["email"]).splitlines())
    shots = [s1, s2]
    if kind == "plat":
        await open_as(page, cust, f"/product/{product_id}")
        hit = await tap(page, "Commander ce plat", "Ajouter", "Choisir")
        shots.append(await shot(page, "plat-choix-ingredients"))
        if option_label:
            await tap(page, option_label, wait=1200)
        await fill(page, "Note pour la cuisine", "Sans piment svp")
        shots.append(await shot(page, "plat-ingredients-choisis"))
        await tap(page, r"Ajouter.*panier|Ajouter ·|Ajouter \d|^Ajouter", wait=3500)
    elif kind == "boucherie":
        await open_as(page, cust, f"/product/{product_id}")
        await scroll(page, 1, 200)
        shots.append(await shot(page, "boucherie-prix-au-kg"))
        await tap(page, "^Plus$", wait=900)  # 1 kg -> 1,5 kg
        await tap(page, "^Plus$", wait=900)
        shots.append(await shot(page, "boucherie-quantite"))
        await tap(page, r"Ajouter ·", wait=3500)
    else:
        await open_as(page, cust, f"/product/{product_id}")
        await tap(page, r"^Ajouter", "au panier", wait=3500)
        # Choix d'un conditionnement si l'App le demande.
        txt = await visible_text(page)
        if "Choisir" in txt or "conditionnement" in txt.lower():
            await tap(page, "Choisir", wait=1500)
            await tap(page, r"Ajouter|Valider|Confirmer", wait=3000)
    shots.append(await shot(page, f"apres-ajout-{kind}"))
    after_lines = cart_lines(cust["user"]["email"]).splitlines()
    ok = len(after_lines) > before
    record(f"Fiche article ({kind}) → ajout au panier", ok,
           ("ligne ajoutée : " + after_lines[-1] if ok else "aucun article ajouté au panier depuis l'écran"),
           grave="grave", shots=shots)
    await page.context.close()
    return ok


async def panier_et_commande(b, cust, label, programmer=False, expect_ok=True):
    """Panier -> Finaliser la commande -> payer à la livraison -> confirmation."""
    page = await new_page(b)
    await open_as(page, cust, "/cart")
    shots = [await shot(page, f"panier-{label}")]
    txt = await visible_text(page)
    record(f"Panier ({label}) affiché", "Sous-total" in txt or "Choisir la livraison" in txt,
           "sous-total et bouton présents" if "Sous-total" in txt else "panier vide ou sans total à l'écran",
           grave="grave", shots=shots[-1:])
    await tap(page, "Choisir la livraison et payer", wait=7000)
    shots.append(await shot(page, f"commande-{label}-adresse"))
    txt = await visible_text(page)
    record(f"Adresse ({label}) proposée", "Secteur 15" in txt and "Aucune adresse" not in txt,
           "adresse enregistrée affichée" if "Aucune adresse" not in txt else "aucune adresse",
           grave="grave", shots=shots[-1:])
    if programmer:
        hit = await tap(page, "Programmer une heure", wait=2000)
        shots.append(await shot(page, f"commande-{label}-heure"))
        await tap(page, "Demain", wait=1500)
        # sélecteur d'heure : on valide l'heure proposée
        await tap(page, "^OK$", "^Valider$", "Confirmer", wait=2000)
        shots.append(await shot(page, f"commande-{label}-heure-choisie"))
    await scroll(page, 4)
    shots.append(await shot(page, f"commande-{label}-paiement"))
    await tap(page, "Payer à la livraison", wait=1500)
    await scroll(page, 6)
    shots.append(await shot(page, f"commande-{label}-total"))
    txt = await visible_text(page)
    total_shown = "Total à payer" in txt
    record(f"Total exact avant de commander ({label})", total_shown,
           "« Total à payer » affiché" if total_shown else "pas de total à payer affiché avant de commander",
           grave="grave", shots=shots[-1:])
    before = last_order(cust["user"]["email"])
    await tap(page, "Commander · payer à la livraison", "Créer la commande", wait=9000)
    shots.append(await shot(page, f"commande-{label}-resultat"))
    after = last_order(cust["user"]["email"])
    txt = await visible_text(page)
    created = after and after != before
    if expect_ok:
        record(f"Commande ({label}) passée à la livraison", bool(created),
               (f"commande créée : {order_state(after)}" if created else
                "aucune commande créée ; écran : " + " ".join(txt.split())[:220]),
               grave="grave", shots=shots[-2:])
    await page.context.close()
    return after if created else None, txt


async def confirmer_cod(b, cust, oid, label):
    page = await new_page(b)
    await open_as(page, cust, f"/orders/{oid}")
    shots = [await shot(page, f"commande-{label}-detail")]
    txt = await visible_text(page)
    need = sql(f"select private.cod_unconfirmed('{oid}')") == "t"
    if need:
        await tap(page, r"Je confirme|Confirmer (ma|la) commande|Confirmer", wait=4000)
        shots.append(await shot(page, f"commande-{label}-confirmee"))
        still = sql(f"select private.cod_unconfirmed('{oid}')") == "t"
        record(f"Confirmation du paiement à la livraison ({label})", not still,
               "confirmée depuis l'écran" if not still else "bouton de confirmation introuvable ou sans effet",
               grave="grave", shots=shots)
        if still:
            rpc("confirm_cod_order", {"p_order_id": oid}, cust)
    else:
        record(f"Confirmation du paiement à la livraison ({label})", True,
               "rien à confirmer (déjà confirmée)", shots=shots)
    await page.context.close()


async def vendeur_traite(b, seller, oid, label):
    """La boutique accepte, prépare, met « Prête » : code de retrait."""
    page = await new_page(b)
    await open_as(page, seller, "/seller/orders")
    await unlock(page)
    shots = [await shot(page, f"vendeur-{label}-commandes")]
    groups = sql(f"select id from public.order_groups where order_id = '{oid}'").splitlines()
    for step, (btn, want) in enumerate([("^Accepter$", "CONFIRMED"), ("^Préparer$", "PREPARING"),
                                        ("^Prête$", "READY_FOR_PICKUP")]):
        for g in groups:
            cur = sql(f"select status from public.order_groups where id='{g}'")
            if cur == want:
                continue
            await semantics(page)
            hit = await tap(page, btn, wait=4000)
            await unlock(page)
            await tap(page, r"^Confirmer$", "^Valider$", wait=2500)
            cur = sql(f"select status from public.order_groups where id='{g}'")
            shots.append(await shot(page, f"vendeur-{label}-{want.lower()}"))
            ok = cur == want
            record(f"Boutique : « {btn.strip('^$')} » ({label})", ok,
                   f"sous-commande {cur}" if ok else f"bouton sans effet (statut {cur})",
                   grave="grave", shots=shots[-1:])
            if not ok:
                _, err = rpc("transition_order_group_status",
                             {"p_order_group_id": g, "p_next_status": want, "p_note": None}, seller)
                if err:
                    record(f"Boutique : passage {want} par le serveur ({label})", False, err, grave="grave")
            await go(page, "/seller/orders", ms=5000)
    await go(page, "/seller", ms=6000)
    await scroll(page, 2)
    shots.append(await shot(page, f"vendeur-{label}-code-retrait"))
    codes, err = rpc("seller_ready_packages", {}, seller)
    mine = [r for r in (codes or []) if r.get("order_group_id") in groups]
    record(f"Code de retrait remis au vendeur ({label})", bool(mine) and all(r.get("pickup_code") for r in mine),
           f"{len(mine)} colis prêt(s) avec code" if mine else f"aucun colis prêt ({err or 'liste vide'})",
           grave="grave", shots=shots[-1:])
    await page.context.close()
    return {r["package_id"]: r.get("pickup_code") for r in mine}


async def livreur_prend(b, courier, packages, label):
    page = await new_page(b)
    await open_as(page, courier, "/courier")
    await unlock(page)
    await tap(page, "Autoriser le suivi", wait=2500)
    shots = [await shot(page, f"livreur-{label}-espace")]
    avail, err = rpc("courier_available_packages", {}, courier)
    seen = [r["package_id"] for r in (avail or []) if r["package_id"] in packages]
    record(f"Mission visible par le livreur ({label})", len(seen) == len(packages),
           f"{len(seen)}/{len(packages)} colis proposé(s)" + (f" ({err})" if err else ""), grave="grave")
    await tap(page, "Voir les missions disponibles", "missions", wait=4000)
    shots.append(await shot(page, f"livreur-{label}-missions"))
    for pkg in packages:
        await tap(page, "^Prendre$", wait=2000)
        await tap(page, "^Prendre$", wait=4000)  # confirmation
        st = sql(f"select status from public.delivery_assignments where package_id='{pkg}' and status <> 'CANCELLED'")
        ok = st in ("ACCEPTED", "ASSIGNED")
        record(f"Livreur prend la mission ({label})", ok, f"affectation {st}" if ok else "mission non prise depuis l'écran",
               grave="grave", shots=[await shot(page, f"livreur-{label}-mission-prise")])
        if not ok:
            _, e2 = rpc("courier_claim_package", {"p_package_id": pkg}, courier)
            if e2:
                record(f"Livreur prend la mission par le serveur ({label})", False, e2, grave="grave")
    await page.context.close()


async def livreur_retire(b, courier, packages, label):
    page = await new_page(b)
    await open_as(page, courier, "/courier")
    await unlock(page)
    await tap(page, "Autoriser le suivi", wait=2000)
    for pkg, code in packages.items():
        await tap(page, r"Photo \+ retrait", wait=2000)
        await tap(page, "^Confirmer$", wait=2000)       # itinéraire
        await tap(page, "^Continuer$", wait=4000)       # photo obligatoire -> photo de test
        await page.wait_for_timeout(4000)
        await shot(page, f"livreur-{label}-apres-photo")
        print("photos de retrait en base :", sql(f"select count(*) from public.delivery_evidence where package_id='{pkg}' and evidence_type='PICKUP'"))
        print("ecran :", " ".join((await visible_text(page)).split())[:300])
        await fill(page, "Code", code or "")
        sh = await shot(page, f"livreur-{label}-code-retrait")
        await tap(page, "^Confirmer$", wait=5000)
        st = sql(f"select status from public.order_packages where id='{pkg}'")
        ok = st == "PICKED_UP"
        record(f"Retrait à la boutique avec photo et code ({label})", ok,
               f"colis {st}", grave="grave", shots=[sh, await shot(page, f"livreur-{label}-retire")])
        if not ok:
            ass = sql(f"select id, courier_id from public.delivery_assignments where package_id='{pkg}' and status='ACCEPTED'")
            if ass:
                aid, cid = ass.split("|")
                sql(f"""insert into public.delivery_evidence(package_id, assignment_id, courier_id, evidence_type, media_type, storage_path)
                        values ('{pkg}','{aid}','{cid}','PICKUP','IMAGE','test/retrait-{pkg}.jpg')""")
                _, e2 = rpc("confirm_package_pickup", {"p_package_id": pkg, "p_pickup_code": code}, courier)
                if e2:
                    record(f"Retrait par le serveur ({label})", False, e2, grave="grave")
            await open_as(page, courier, "/courier")
            await unlock(page)
        await tap(page, "^Démarrer$", wait=2000)
        await tap(page, "^Confirmer$", wait=5000)
        st = sql(f"select status from public.order_packages where id='{pkg}'")
        ok = st == "IN_TRANSIT"
        record(f"Livreur démarre la livraison ({label})", ok, f"colis {st}", grave="grave",
               shots=[await shot(page, f"livreur-{label}-en-route")])
        if not ok:
            rpc("start_package_delivery", {"p_package_id": pkg}, courier)
    # quelques positions envoyées par l'App (suivi)
    await page.wait_for_timeout(8000)
    await page.context.close()


async def client_suit(b, cust, oid, label):
    page = await new_page(b)
    await open_as(page, cust, f"/delivery/{oid}", ms=10000)
    s = await shot(page, f"client-{label}-suivi")
    txt = await visible_text(page)
    data, err = rpc("my_order_delivery_tracking", {"p_order_id": oid}, cust)
    courier_seen = bool(data) and ("courier" in json.dumps(data).lower() or "livreur" in txt.lower())
    record(f"Client voit le suivi et son livreur ({label})", courier_seen,
           "livreur et suivi visibles" if courier_seen else f"suivi sans livreur ({err or 'aucune donnée'})",
           grave="grave", shots=[s])
    await open_as(page, cust, f"/orders/{oid}")
    shots = [await shot(page, f"client-{label}-commande-en-route")]
    await scroll(page, 4)
    shots.append(await shot(page, f"client-{label}-code-qr"))
    await page.context.close()
    return shots


async def livreur_scanne(p, courier, cust, oid, packages, label):
    res, err = rpc("my_delivery_qr", {"p_order_id": oid}, cust)
    pk = (res or {}).get("packages") or []
    record(f"Code QR de livraison donné au client ({label})", len(pk) == len(packages),
           f"{len(pk)} code(s) QR pour {len(packages)} colis" + (f" ({err})" if err else ""), grave="grave")
    for item in pk:
        pkg = item["package_id"]
        write_qr_video(item["qr"])
        args = ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream",
                f"--use-file-for-fake-video-capture={VIDEO}"]
        b = await p.chromium.launch(args=args)
        page = await new_page(b, camera=True)
        await open_as(page, courier, "/courier")
        await unlock(page)
        await tap(page, "Autoriser le suivi", wait=2000)
        await tap(page, "Livrer le colis", wait=2000)
        await tap(page, "^Confirmer$", wait=2000)
        await tap(page, "^Continuer$", wait=4000)
        await page.wait_for_timeout(3000)
        await tap(page, "Aucun visage visible", wait=5000)
        shots = []
        for i in range(8):
            st = sql(f"select status from public.order_packages where id='{pkg}'")
            if st == "DELIVERED":
                break
            if i in (0, 3):
                shots.append(await shot(page, f"livreur-{label}-scan"))
            await page.wait_for_timeout(1500)
        shots.append(await shot(page, f"livreur-{label}-apres-scan"))
        st = sql(f"select status from public.order_packages where id='{pkg}'")
        record(f"Scan du code QR → colis livré ({label})", st == "DELIVERED", f"colis {st}", grave="grave", shots=shots)
        await b.close()


async def apres_livraison(b, cust, courier, seller, oid, label):
    page = await new_page(b)
    await open_as(page, cust, f"/orders/{oid}")
    shots = [await shot(page, f"client-{label}-livree")]
    txt = await visible_text(page)
    st = order_state(oid)
    record(f"Commande « Livrée » côté client ({label})", st.startswith("DELIVERED") or st.startswith("COMPLETED"),
           st, grave="grave", shots=shots)
    record(f"Écran client affiche « Livrée » ({label})", "livr" in txt.lower(), " ".join(txt.split())[:160],
           grave="moyen", shots=shots)
    await open_as(page, cust, "/orders")
    await shot(page, f"client-{label}-mes-commandes")
    cash, _ = rpc("courier_my_cash", {}, courier)
    record(f"Argent encaissé noté pour le livreur ({label})", bool(cash),
           json.dumps(cash, ensure_ascii=False)[:200], grave="moyen")
    bal, _ = rpc("my_seller_balance", {}, seller)
    record(f"Solde vendeur après livraison ({label})", bool(bal), json.dumps(bal, ensure_ascii=False)[:200],
           grave="moyen")
    await page.context.close()


async def parcours(p, cust, seller, courier, label, add_steps, programmer=False):
    b = await p.chromium.launch()
    clear_cart(cust)
    for args in add_steps:
        ok = await fiche_et_panier(b, cust, *args)
        if not ok:
            # On ajoute par le serveur pour tester la suite.
            pid, kind = args[0], args[1]
            if kind == "plat" and args[2]:
                rpc("add_restaurant_menu_item_to_cart", {"p_menu_item_id": args[2], "p_quantity": 1,
                                                         "p_selections": {}}, cust)
            else:
                rpc("add_to_cart", {"p_product_id": pid, "p_quantity": 1, "p_variant_id": None}, cust)
    oid, txt = await panier_et_commande(b, cust, label, programmer=programmer)
    if not oid:
        await b.close()
        return
    await confirmer_cod(b, cust, oid, label)
    pkgs = await vendeur_traite(b, seller, oid, label)
    if not pkgs:
        await b.close()
        return
    await livreur_prend(b, courier, list(pkgs), label)
    await livreur_retire(b, courier, pkgs, label)
    await client_suit(b, cust, oid, label)
    await b.close()
    await livreur_scanne(p, courier, cust, oid, pkgs, label)
    b = await p.chromium.launch()
    await apres_livraison(b, cust, courier, seller, oid, label)
    await b.close()


async def main():
    os.makedirs(OUT, exist_ok=True)
    make_photo()
    awa, fatou, seller, courier = login(AWA), login(FATOU), login(SELLER), login(COURIER)
    for t in (seller, courier):
        rpc("set_personal_code", {"p_new_code": STAFF_CODE, "p_current_code": None}, t)

    plain = "de300000-0000-4000-8001-000000000002"
    burger = sql("select id from public.products where slug='presentoir-f03'")
    menu_item = sql(f"select id from public.restaurant_menu_items where product_id='{burger}' limit 1")
    meat = sql("select id from public.products where slug='presentoir-b01'")
    # Le vendeur ajoute un choix d'ingrédients au burger (écran vendeur « Restaurant »).
    _, err = rpc("save_restaurant_item_option_group", {
        "p_menu_item_id": menu_item, "p_name": "Oignons", "p_selection_type": "SINGLE",
        "p_min_selections": 1, "p_max_selections": 1,
        "p_options": [{"name": "Sans oignons", "price_delta": 0}, {"name": "Avec oignons", "price_delta": 0},
                      {"name": "Double fromage", "price_delta": 500}],
        "p_group_id": None}, seller)
    record("Vendeur ajoute des ingrédients au plat", err is None, err or "groupe « Oignons » créé", grave="moyen")
    print("produits", plain, burger, menu_item, meat)

    async with async_playwright() as p:
        steps = [
            ("A · restaurant", awa, [(burger, "plat", menu_item, "Double fromage")], False),
            ("B · boucherie", awa, [(meat, "boucherie")], True),
        ]
        for label, cust, adds, prog in steps:
            try:
                await parcours(p, cust, seller, courier, label, adds, programmer=prog)
            except Exception as e:  # noqa
                traceback.print_exc()
                record(f"Parcours {label} interrompu", False, f"erreur du test : {e}", grave="test")

        # C · panier de deux boutiques (épicerie + boucherie), paiement à la livraison seulement.
        try:
            b = await p.chromium.launch()
            clear_cart(fatou)
            await fiche_et_panier(b, fatou, plain, "epicerie")
            if not cart_lines(FATOU):
                rpc("add_to_cart", {"p_product_id": plain, "p_quantity": 1, "p_variant_id": None}, fatou)
            rpc("add_to_cart", {"p_product_id": meat, "p_quantity": 1, "p_variant_id": None}, fatou)
            oid, txt = await panier_et_commande(b, fatou, "C · deux boutiques", expect_ok=False)
            print("ecran C :", " ".join(txt.split()))
            record("Commande de deux boutiques (paiement à la livraison)", bool(oid),
                   order_state(oid) if oid else "refusée ; écran : " + " ".join(txt.split())[:240], grave="grave")
            await b.close()
        except Exception as e:  # noqa
            traceback.print_exc()
            record("Parcours C interrompu", False, f"erreur du test : {e}", grave="test")

    json.dump(RESULTS, open(f"{OUT}/resultats.json", "w"), ensure_ascii=False, indent=1)
    with open(f"{OUT}/resultats.md", "w") as f:
        for r in RESULTS:
            f.write(f"- {'OK' if r['ok'] else 'KO'} · {r['etape']} : {r['detail']} {r['captures']}\n")
    print(open(f"{OUT}/resultats.md").read())


asyncio.run(main())
