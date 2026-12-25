"""Captures du présentoir des boutiques, sur une base Supabase LOCALE de démonstration.
Usage : python shot.py OUT_DIR PREFIXE PRODUCT_ID_BOUCHERIE
Aucune donnée réelle : boutiques fictives sur une base jetable."""
import asyncio
import sys

from playwright.async_api import async_playwright

OUT, PREFIX, MEAT = sys.argv[1], sys.argv[2], sys.argv[3]
WEB = "http://localhost:8080"
SHOPS = [
    ("1-fastfood", "dd100000-0000-4000-8000-000000000001"),
    ("2-pizzeria", "dd100000-0000-4000-8000-000000000002"),
    ("3-boucherie", "dd100000-0000-4000-8000-000000000003"),
]


async def scroll(page, steps):
    await page.mouse.move(195, 500)
    for _ in range(steps):
        await page.mouse.wheel(0, 300)
        await page.wait_for_timeout(250)
    await page.wait_for_timeout(2500)


async def main():
    async with async_playwright() as p:
        browser = await p.chromium.launch()
        ctx = await browser.new_context(viewport={"width": 390, "height": 844},
                                        device_scale_factor=2, locale="fr-FR")
        page = await ctx.new_page()
        for name, sid in SHOPS:
            await page.goto("about:blank")
            await page.goto(f"{WEB}/#/boutique/{sid}")
            await page.wait_for_timeout(12000)
            await page.screenshot(path=f"{OUT}/{PREFIX}-{name}-a.png")
            await scroll(page, 3)
            await page.screenshot(path=f"{OUT}/{PREFIX}-{name}-b.png")
            await scroll(page, 3)
            await page.screenshot(path=f"{OUT}/{PREFIX}-{name}-c.png")
            print("capture", name)
        await page.goto("about:blank")
        await page.goto(f"{WEB}/#/product/{MEAT}")
        await page.wait_for_timeout(12000)
        await scroll(page, 3)
        await page.screenshot(path=f"{OUT}/{PREFIX}-4-fiche-viande.png")
        print("capture fiche")
        await browser.close()


asyncio.run(main())
