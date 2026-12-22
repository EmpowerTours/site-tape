#!/usr/bin/env python3
"""Reads kitchen and laundry appliances with their published sizes from
liverpool.com.mx into Sources/Catalog/liverpool-guerrero.json, in the same
shape as tools/hd_catalog.py writes.

    python3 tools/liverpool_catalog.py            # every kind
    python3 tools/liverpool_catalog.py stove hood # only these kinds

The site publishes one national price and no per-store stock, so both Guerrero
stores carry the same price and an unknown stock: call before travelling.
Only products sold by Liverpool itself are kept (no marketplace sellers).
"""
from __future__ import annotations

import json
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

SITE = "https://www.liverpool.com.mx"
OUT = Path(__file__).resolve().parent.parent / "Sources" / "Catalog" / "liverpool-guerrero.json"
AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"
PAUSE = 0.4
PER_KIND = 60

# Phones are left empty on purpose: none was confirmed from Liverpool's own pages.
STORES = [
    dict(id="lp-chilpancingo", name="Liverpool Chilpancingo", address="Galerías Chilpancingo, Chilpancingo, Gro.", phone="", hours=""),
    dict(id="lp-acapulco", name="Liverpool Acapulco", address="Galerías Acapulco, Acapulco, Gro.", phone="", hours=""),
]

# Planner kind -> (search words, a category the product must sit in, words its title must start with).
KINDS = {
    "stove": ("estufa", "Estufas", ("ESTUFA", "COMBO ESTUFA")),
    "cooktop": ("parrilla empotrable", "Parrillas", ("PARRILLA",)),
    "hood": ("campana de cocina", "Campanas", ("CAMPANA",)),
    "fridge": ("refrigerador", "Refrigeradores", ("REFRIGERADOR", "FRIGOBAR", "CONGELADOR")),
    "washer": ("lavadora", "Lavado", ("LAVADORA", "LAVASECADORA", "SECADORA", "CENTRO DE LAVADO")),
}
TITLE_NEVER = ("FILTRO", "REFACCI", "KIT ", "BASE PARA", "FUNDA", "MANGUERA", "PROTECTOR")


def page_data(url: str) -> str:
    """The data a page carries for its own scripts, joined into one text."""
    request = urllib.request.Request(url, headers={"User-Agent": AGENT, "Accept-Language": "es-MX"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=40) as response:
                html = response.read().decode("utf-8", "ignore")
            break
        except (urllib.error.URLError, OSError):
            if attempt == 2:
                return ""
            time.sleep(2 + attempt * 3)
    chunks = re.findall(r'self\.__next_f\.push\(\[1,"(.*?)"\]\)</script>', html, re.S)
    out = []
    for c in chunks:
        try:
            out.append(json.loads('"' + c + '"'))
        except ValueError:
            pass
    return "".join(out)


def records(text: str) -> list[dict]:
    """The product list inside a search page."""
    at = text.find('"records":[')
    if at < 0:
        return []
    try:
        found, _ = json.JSONDecoder().raw_decode(text, at + len('"records":'))
    except ValueError:
        return []
    return [r for r in found if isinstance(r, dict)]


def wanted(kind: str, r: dict) -> bool:
    _, category, starts = KINDS[kind]
    title = str(r.get("title", "")).upper()
    if (r.get("featureFlags") or {}).get("isMarketPlace"):
        return False
    if any(w in title for w in TITLE_NEVER) or not title.startswith(starts):
        return False
    return any(category.upper() in str(c).upper() for c in r.get("categories") or [])


def to_mm(raw: str | None) -> float | None:
    m = re.search(r"(\d+(?:[.,]\d+)?)\s*(cm|mm|m)\b", str(raw or "").lower())
    if not m:
        return None
    value = float(m.group(1).replace(",", "."))
    return round(value * {"cm": 10, "mm": 1, "m": 1000}[m.group(2)], 1)


def sizes(text: str) -> tuple[float | None, float | None, float | None, dict[str, str]]:
    """Width, depth and height from a product page's specification table."""
    published = {}
    for label in ("Ancho del producto", "Profundidad del producto", "Alto del producto", "Tipo de gas", "Capacidad", "Modelo"):
        m = re.search(r'\{"name":"' + re.escape(label) + r'","value":"([^"]*)"\}', text)
        if m:
            published[label] = m.group(1)
    w, d, h = (to_mm(published.get(k)) for k in ("Ancho del producto", "Profundidad del producto", "Alto del producto"))
    # A size no such appliance can have is a mistake on the page: leave it out.
    w = w if w and 200 <= w <= 2000 else None
    d = d if d and 100 <= d <= 1500 else None
    h = h if h and 50 <= h <= 2500 else None
    return w, d, h, published


def title_width(title: str) -> float | None:
    """Hood pages give no width in their table; many say it in the title ("Campana de pared 76 cm")."""
    m = re.search(r"\b(\d{2,3}(?:\.\d+)?)\s*cm\b", title.lower())
    width = float(m.group(1)) * 10 if m else None
    return width if width and 300 <= width <= 1500 else None


def main() -> int:
    kinds = [k for k in sys.argv[1:] if k in KINDS] or list(KINDS)
    items: dict[str, dict] = {}
    for kind in kinds:
        words = KINDS[kind][0].replace(" ", "+")
        kept = 0
        for page in range(1, 6):
            url = f"{SITE}/tienda?s={words}" if page == 1 else f"{SITE}/tienda/page-{page}?s={words}"
            rows = records(page_data(url))
            if not rows:
                break
            for r in rows:
                pid = str(r.get("productId") or "")
                price = (r.get("priceInfo") or {}).get("salePrice")
                if not pid or pid in items or kept >= PER_KIND or not wanted(kind, r) or not price:
                    continue
                gallery = ((r.get("variantsColor") or [{}])[0].get("galleryContent") or [{}])
                items[pid] = dict(id=pid, kind=kind, sku=pid, name=str(r["title"]).strip(), brand=str(r.get("brand") or "").strip(),
                                  url=f"{SITE}/tienda/pdp/x/{pid}", image=gallery[0].get("url") or f"https://sp634.liverpool.com.mx/i/{pid}.jpg",
                                  stores={s["id"]: dict(priceMXN=float(price), stock=None) for s in STORES})
                kept += 1
            time.sleep(PAUSE)
            if kept >= PER_KIND:
                break
        print(f"{kind}: {kept} kept", flush=True)

    for n, it in enumerate(items.values(), 1):
        w, d, h, published = sizes(page_data(it["url"]))
        it["model"] = published.get("Modelo")
        it["widthMM"], it["depthMM"], it["heightMM"] = w or title_width(it["name"]), d, h
        it["published"] = published
        if n % 25 == 0:
            print(f"details {n}/{len(items)}", flush=True)
        time.sleep(PAUSE)

    out = dict(
        source="Liverpool (liverpool.com.mx), public product pages",
        readAt=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%MZ"),
        note="Sizes are those published on each product page. The price is the site's national price when read; stock per store is not published. Call the store before travelling.",
        stores=STORES,
        items=sorted(items.values(), key=lambda i: (i["kind"], i["name"])),
    )
    OUT.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    sized = sum(1 for i in items.values() if i["widthMM"] and i["depthMM"])
    print(f"wrote {OUT}: {len(items)} products, {sized} with a published footprint")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
