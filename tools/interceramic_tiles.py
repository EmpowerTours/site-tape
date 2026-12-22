#!/usr/bin/env python3
"""Reads floor and wall tiles from interceramic.com into
Sources/Catalog/interceramic-tiles.json: each tile's size, how many square
metres a box covers, the maker's cutting-waste factor, and the price and
stock for the Chilpancingo and Acapulco areas.

    python3 tools/interceramic_tiles.py

The site prices by location, and only inside a browsing session: each area
gets its own session (cookie jar) in which the location is picked the way the
site's own picker does it. Without the session the site answers with no price
and a made-up stock figure.
"""
from __future__ import annotations

import http.cookiejar
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

SITE = "https://interceramic.com"
API = SITE + "/on/demandware.store/Sites-interceramic-Site/es_MX"
OUT = Path(__file__).resolve().parent.parent / "Sources" / "Catalog" / "interceramic-tiles.json"
AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"
PAUSE = 0.25
MAX_VARIANTS = 8        # colour and size combinations read per tile line

# The site's own names for the two areas; the Acapulco branch is the one in the phone book.
AREAS = [
    dict(id="ic-chilpancingo", name="Interceramic (zona Chilpancingo)", municipio="Chilpancingo De Los Bravo",
         address="Surtido desde la zona Iguala/Chilpancingo; confirma la sucursal al llamar.", phone="", hours=""),
    dict(id="ic-acapulco", name="Interceramic Acapulco", municipio="Acapulco De Juárez",
         address="Av. Cuauhtémoc 50, Hornos, Acapulco, Gro.", phone="(744) 483 5925", hours=""),
]


Session = urllib.request.OpenerDirector


def new_session() -> Session:
    """A visitor of its own: the site's session cookies are kept between requests."""
    return urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))


def fetch(url: str, session: Session) -> str:
    request = urllib.request.Request(url, headers={"User-Agent": AGENT, "Accept-Language": "es-MX"})
    for attempt in range(3):
        try:
            with session.open(request, timeout=40) as response:
                return response.read().decode("utf-8", "ignore")
        except (urllib.error.URLError, OSError):
            if attempt == 2:
                return ""
            time.sleep(2 + attempt * 3)
    return ""


def fetch_json(url: str, session: Session) -> dict:
    try:
        return json.loads(fetch(url, session) or "{}")
    except ValueError:
        return {}


def session_for(municipio: str) -> Session:
    """A session in which this municipality of Guerrero (state 12) has been picked."""
    session = new_session()
    fetch(SITE + "/", session)
    towns = fetch_json(f"{API}/Location-Municipios?estado=12", session).get("municipios") or []
    almacen = next((t["almacenId"] for t in towns if t["municipality"] == municipio), None)
    if not almacen:
        raise SystemExit(f"the site no longer lists {municipio}")
    query = urllib.parse.urlencode({"almacen": almacen, "estado": "Guerrero", "municipio": municipio})
    if not fetch_json(f"{API}/Location-Ubicacion?{query}", session).get("sucursal"):
        raise SystemExit(f"no branch for {municipio}")
    return session


def tile_lines(session: Session) -> list[str]:
    """Every tile line's id (LIN…) and page address, from the tile category."""
    found: dict[str, str] = {}
    for start in range(0, 2000, 96):
        html = fetch(f"{SITE}/productos/pisos/?start={start}&sz=96", session)
        links = re.findall(r'href="(/productos/[^"#?]*/(LIN\d+)\.html)', html)
        if not links:
            break
        for path, line in links:
            found.setdefault(line, path)
        time.sleep(PAUSE)
    return sorted(found)


def size_mm(text: str) -> tuple[float | None, float | None]:
    """'90 x 180 cm' -> (900, 1800): the short side first."""
    m = re.search(r"(\d+(?:\.\d+)?)\s*x\s*(\d+(?:\.\d+)?)", str(text).lower())
    if not m:
        return None, None
    a, b = sorted((float(m.group(1)) * 10, float(m.group(2)) * 10))
    if not (20 <= a <= 2000 and 20 <= b <= 4000):
        return None, None
    return a, b


def variant_urls(line: str, product: dict) -> list[str]:
    """One address per colour and size of a line, as the page's own selectors would ask for."""
    values: dict[str, list[str]] = {}
    for attribute in product.get("variationAttributes") or []:
        values[attribute.get("attributeId", "")] = [v.get("value") or v.get("displayValue") for v in attribute.get("values") or []
                                                    if v.get("selectable", True)]
    combos = [(c, f) for c in values.get("color") or [""] for f in values.get("formato") or [""]]
    out = []
    for colour, size in combos[:MAX_VARIANTS]:
        query = urllib.parse.urlencode({f"dwvar_{line}_color": colour, f"dwvar_{line}_formato": size, "pid": line, "quantity": 1})
        out.append(f"{API}/Product-Variation?{query}")
    return out


def offer(product: dict) -> dict:
    price = ((product.get("price") or {}).get("sales") or {}).get("value")
    stock = product.get("sinterExistencia") or {}
    boxes = stock.get("CANTIDAD")
    return dict(priceMXN=float(price) if price else None,
                stock=int(boxes) if isinstance(boxes, (int, float)) else None)


def attribute(product: dict, label: str) -> str:
    for group in product.get("attributes") or []:
        for a in group.get("attributes") or []:
            if a.get("label") == label:
                return ", ".join(str(v) for v in a.get("value") or [])
    return ""


def main() -> int:
    cookies = {a["id"]: session_for(a["municipio"]) for a in AREAS}
    home = AREAS[0]["id"]
    lines = tile_lines(cookies[home])
    if "--lines" in sys.argv:
        lines = lines[:int(sys.argv[sys.argv.index("--lines") + 1])]
    print(f"{len(lines)} tile lines", flush=True)
    tiles: dict[str, dict] = {}
    for n, line in enumerate(lines, 1):
        first = fetch_json(f"{API}/Product-Variation?pid={line}&quantity=1", cookies[home]).get("product") or {}
        for url in variant_urls(line, first):
            p = fetch_json(url, cookies[home]).get("product") or {}
            sku = str(p.get("id") or "")
            box = p.get("equivalenciaEstandarMetrosCuadrados")
            if not sku or sku == line or sku in tiles or p.get("productType") != "variant" or not box:
                continue
            fmt = next((v.get("displayValue") for a in p.get("variationAttributes") or [] if a.get("attributeId") == "formato"
                        for v in a.get("values") or [] if v.get("selected")), "") or p.get("productName", "")
            short, long = size_mm(fmt)
            if not short:
                short, long = size_mm(p.get("productName", ""))
            if not short:
                continue
            image = ((p.get("images") or {}).get("large") or [{}])[0].get("url") or ""
            tiles[sku] = dict(
                sku=sku, line=line, name=str(p.get("productName", "")).strip(), brand=str(p.get("brand") or "Interceramic"),
                url=SITE + str(p.get("selectedProductUrl") or ""), image=image,
                widthMM=short, lengthMM=long, boxM2=round(float(box), 4),
                # The maker's own allowance for cuts, as a fraction (0.05 = 5 %).
                waste=float(p.get("factorMermaxCorte") or 0) or None,
                use=str(p.get("usoDescripcion") or ""), look=attribute(p, "Apariencia"),
                finish=attribute(p, "Acabado Descripción"), body=attribute(p, "Tipo Cuerpo"),
                colour=str(p.get("colorGenerico") or ""), toOrder=bool(p.get("bajoPedido")),
                stores={home: offer(p)})
            for area in AREAS[1:]:
                other = fetch_json(url, cookies[area["id"]]).get("product") or {}
                tiles[sku]["stores"][area["id"]] = offer(other)
                time.sleep(PAUSE)
            time.sleep(PAUSE)
        if n % 20 == 0:
            print(f"lines {n}/{len(lines)}, {len(tiles)} tiles", flush=True)

    out = dict(
        source="Interceramic (interceramic.com), public product pages",
        readAt=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%MZ"),
        note="Box coverage, cutting allowance, price per box and boxes in stock are as the site published them for each area when read. Stock and price change: call before travelling.",
        stores=[{k: a[k] for k in ("id", "name", "address", "phone", "hours")} for a in AREAS],
        tiles=sorted(tiles.values(), key=lambda t: (t["name"])),
    )
    priced = sum(1 for t in tiles.values() if any(o["priceMXN"] for o in t["stores"].values()))
    if not priced:
        raise SystemExit("no tile came back with a price: the site's session or location step has changed. Nothing written.")
    OUT.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"wrote {OUT}: {len(tiles)} tiles, {priced} with a price")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
