"""Captures de la fiche article (base Supabase LOCALE de démonstration).
Usage : python shot.py OUT_DIR PREFIXE ID_PARFUM ID_GLACE"""
import asyncio, sys
from playwright.async_api import async_playwright

OUT, PREFIX, PERFUME, ICE = sys.argv[1:5]
WEB = "http://localhost:8080"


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
        shots = [
            ("1-parfum", f"/product/{PERFUME}", [2, 3]),
            ("2-glace", f"/product/{ICE}", [2, 3]),
            ("3-boutique-parfums", "/boutique/ee100000-0000-4000-8000-000000000001", [0, 4]),
        ]
        for name, path, steps in shots:
            await page.goto("about:blank")
            await page.goto(WEB + "/#" + path)
            await page.wait_for_timeout(12000)
            for i, n in enumerate(steps):
                if n:
                    await scroll(page, n)
                await page.screenshot(path=f"{OUT}/{PREFIX}-{name}-{'abc'[i]}.png")
            print("capture", name)
        await browser.close()


asyncio.run(main())
