#!/usr/bin/env python3
"""Builds Sources/Catalog/homedepot-acapulco.json: real bath and kitchen products sold by
The Home Depot México's two Acapulco stores, with their published sizes, price
and stock per store, and a link to each product page.

Reads the same public search API the store's own website uses. Sizes are what
the product page publishes; prices and stock are as of the run and change daily,
so the file records when it was read.

    python3 tools/hd_catalog.py            # all categories
    python3 tools/hd_catalog.py tub toilet # only these kinds
    python3 tools/hd_catalog.py --pair     # only re-pair toilet bowls with their tanks
"""
from __future__ import annotations

import json
import re
import sys
import time
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/126 Safari/537.36"
SITE = "https://www.homedepot.com.mx"
API = SITE + "/search/resources/api/v2/products"
BASE = dict(storeId="10351", langId="-5", contractId="4000000000000000003", currency="MXN", catalogId="10101")

# From the site's store locator (wcs/resources/store/10351/storelocator), read 2026-12-21.
STORES = [
    dict(id="8857", locId="12561", market="180", name="Acapulco Diamante",
         address="Blvd. de las Naciones Unidas #702, Acapulco, Guerrero", phone="(744) 435 6200",
         hours="Lunes a domingo 8:00am - 8:00pm"),
    dict(id="8736", locId="12519", market="180", name="Acapulco",
         address="Av. Cuauhtémoc #1303, Fracc. Hornos Insurgentes, Acapulco, Guerrero", phone="(744) 469 1600",
         hours="Lunes a domingo 8:00am - 8:00pm"),
]

# Planner kind -> the site's category id.
CATEGORIES = {
    "tub": "10523",
    "shower": "10550",
    "toilet": "10552",
    "vanity": "10522",
    "sink": "22508",
    "stove": "23511",
    "cooktop": "23510",
    "hood": "23512",
    "fridge": "21508",
    "washer": "23513",
    "other": "22512",   # cocinas integrales (whole kitchen sets)
}
PAGE = 60
PAUSE = 0.15

# The site's categories also hold accessories (toilet seats, drains, covers).
# A product is kept only when its name says it is the thing itself.
NAME_MUST = {
    "tub": ("TINA",),
    "shower": ("CANCEL", "BASE DE DUCHA", "CABINA"),
    "toilet": ("SANITARIO", "INODORO", "TAZA"),
    "vanity": ("MUEBLE", "GABINETE", "LAVABO"),
    "sink": ("TARJA",),
    "stove": ("ESTUFA",),
    "cooktop": ("PARRILLA",),
    "hood": ("CAMPANA",),
    "fridge": ("REFRIGERADOR", "CONGELADOR", "FRIGOBAR"),
    "washer": ("LAVADORA", "LAVASECADORA", "SECADORA", "CENTRO DE LAVADO"),
    "other": ("COCINA",),
}
NAME_NEVER = ("ASIENTO", "TANQUE PARA", "TAPA PARA", "REPUESTO", "REFACCI", "FILTRO", "KIT DE INSTALA", "MANGUERA", "TAPÓN", "CUBIERTA PARA")


def is_the_thing(kind: str, name: str) -> bool:
    n = name.upper()
    return any(w in n for w in NAME_MUST[kind]) and not any(w in n for w in NAME_NEVER)


def get(params: dict) -> dict:
    url = API + "?" + urllib.parse.urlencode({**BASE, **params}, doseq=True)
    last: Exception | None = None
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.loads(r.read().decode())
        except Exception as e:  # network hiccup: wait and try again, then give up loudly
            last = e
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"request failed 3 times: {last}")


def list_category(cat: str, store: dict) -> list[dict]:
    out: list[dict] = []
    offset = 0
    while True:
        d = get(dict(categoryId=cat, limit=str(PAGE), offset=str(offset),
                     profileName="HCL_V2_findProductsByCategoryWithPriceRangeSequenceTest",
                     physicalStoreId=store["id"], stLocId=store["locId"], marketId=store["market"]))
        batch = d.get("contents", [])
        out.extend(batch)
        # The site returns fewer rows than asked for (28 at a time), so step by what came back.
        offset += len(batch)
        if not batch or offset >= int(d.get("total", 0)):
            return out
        time.sleep(PAUSE)


_NUM = re.compile(r"(-?\d+(?:[.,]\d+)?)\s*(cm|mm|m|pulgadas|pulg|in|\"|”)?", re.I)


def to_mm(raw: str | None) -> float | None:
    """'81.28 cm' -> 812.8. A bare number is taken as cm, the site's usual unit."""
    if not raw:
        return None
    m = _NUM.search(str(raw))
    if not m:
        return None
    v = float(m.group(1).replace(",", "."))
    unit = (m.group(2) or "cm").lower()
    if unit == "mm":
        mm = v
    elif unit == "m":
        mm = v * 1000
    elif unit in ("pulgadas", "pulg", "in", '"', "”"):
        mm = v * 25.4
    else:
        mm = v * 10
    return round(mm, 1) if 10 <= mm <= 6000 else None


def attr_map(entry: dict) -> dict[str, str]:
    out: dict[str, str] = {}
    for a in entry.get("attributes", []):
        ident = str(a.get("identifier", ""))
        if "STORE" in ident or "MARKET" in ident or ident.startswith("PROMOICON"):
            continue
        vals = []
        for v in a.get("values", []):
            val = v.get("value")
            vals.extend(val if isinstance(val, list) else [val])
        vals = [str(v) for v in vals if v not in (None, "")]
        if vals:
            out[ident] = vals[0] if len(vals) == 1 else ", ".join(vals)
    return out


def footprint(kind: str, a: dict[str, str]) -> tuple[float | None, float | None, float | None]:
    """(width along the wall, depth out from it, height) in mm, or None where the page gives none."""
    ancho, largo, alto = to_mm(a.get("ANCHO")), to_mm(a.get("LARGO")), to_mm(a.get("ALTO"))
    fondo = to_mm(a.get("FONDO")) or to_mm(a.get("PROFUNDIDAD"))
    if kind == "shower" and largo and largo >= 1700:
        # A shower door: its "largo" is how tall the glass is. The depth is the
        # recess it closes, which the page cannot know.
        return ancho, fondo, max(largo, alto or 0)
    if kind == "tub":
        # A tub's "profundidad" is how deep the water is, not its footprint.
        pair = (largo, ancho)
    elif ancho and largo:
        pair = (ancho, largo)
    else:
        pair = (ancho or largo, fondo)
    w, d = pair
    if w and d:
        if kind == "toilet":
            w, d = min(w, d), max(w, d)        # narrow across, long out from the wall
        elif kind in ("tub", "vanity", "sink", "other", "shower"):
            w, d = max(w, d), min(w, d)        # long side along the wall
    # A size no such product can have is a mistake on the page: leave it out.
    if w and not 150 <= w <= 3000:
        w = None
    if d and not 100 <= d <= 3000:
        d = None
    if alto and not 50 <= alto <= 3000:
        alto = None
    return w, d, alto


# Some toilets are sold as a bowl ("taza") and a tank ("tanque") on separate
# pages. A bowl is paired with its tank so a design uses, prices and links both.
TANK_WORDS_COMMON = {"TANQUE", "PARA", "SANITARIO", "BLANCO", "BLANCA", "NEGRO", "DESCARGA", "SENCILLA", "CERÁMICA", "ECOLÓGICO"}
NEEDS_VALVE = "Para fluxómetro: necesita válvula de descarga (fluxómetro), no incluida."
NO_TANK = "Solo la taza: pregunta en la tienda qué tanque le corresponde."


def _own_words(name: str) -> set[str]:
    """The words of a tank's name that say which toilet it is for."""
    return {w for w in name.upper().split() if len(w) >= 5 and w.isalpha() and w not in TANK_WORDS_COMMON}


def _price(part: dict) -> float:
    prices = [o["priceMXN"] for o in part["stores"].values() if o.get("priceMXN")]
    return min(prices) if prices else float("inf")


def _stock(part: dict) -> int:
    return sum(o.get("stock") or 0 for o in part["stores"].values())


def pair_toilets(items: list[dict], tanks: list[dict]) -> int:
    """Gives each bowl-only toilet its tank as `parts`, or a `caution` when it has none.

    A tank belongs to a bowl of the same brand whose name or model carries one
    of the tank's own words (AGUAZUL, MAGNOLIA, AUSTRAL). A brand's tank with
    no such word is that brand's tank for bowls nothing else matched.
    """
    paired = 0
    for it in items:
        it.pop("parts", None)
        it.pop("caution", None)
        name = it["name"].upper()
        if it["kind"] != "toilet" or not name.startswith("TAZA"):
            continue
        if "FLUX" in name:
            it["caution"] = NEEDS_VALVE
            continue
        same = [t for t in tanks if t["brand"].upper() == it["brand"].upper()]
        mine = name + " " + str(it.get("model") or "").upper()
        fits = [t for t in same if any(w in mine for w in _own_words(t["name"]))]
        if not fits:
            fits = [t for t in same if not _own_words(t["name"])]
        if not fits:
            it["caution"] = NO_TANK
            continue
        best = sorted(fits, key=lambda t: (_stock(t) <= 0, _price(t), t["sku"]))[0]
        it["parts"] = [best]
        paired += 1
    return paired


def fetch_tanks() -> list[dict]:
    tanks: dict[str, dict] = {}
    for store in STORES:
        for r in list_category(CATEGORIES["toilet"], store):
            name = str(r.get("name", "")).strip()
            upper = name.upper()
            if not upper.startswith("TANQUE") or "OCULTO" in upper:
                continue
            sku = str(r.get("partNumber", ""))
            t = tanks.setdefault(sku, dict(sku=sku, name=name, brand=str(r.get("manufacturer", "")).strip(),
                                           url=SITE + str((r.get("seo") or {}).get("href", "")),
                                           image="https://cdn.homedepot.com.mx/productos/{0}/{0}-z.jpg".format(sku), stores={}))
            price = r.get(f"x_prices.{store['id']}.mxn")
            stock = r.get(f"inventories.{store['locId']}.quantity")
            t["stores"][store["id"]] = dict(
                priceMXN=float(price) if price not in (None, "") else None,
                stock=int(float(stock)) if stock not in (None, "") else None)
        time.sleep(PAUSE)
    return list(tanks.values())


def pair_file(path: Path) -> int:
    """Adds the tanks to a file already fetched."""
    data = json.loads(path.read_text(encoding="utf-8"))
    n = pair_toilets(data["items"], fetch_tanks())
    path.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"paired {n} bowls with a tank")
    return 0


def reclean(path: Path) -> int:
    """Re-applies the name filter and size rules to a file already fetched."""
    data = json.loads(path.read_text(encoding="utf-8"))
    kept = []
    for it in data["items"]:
        if not is_the_thing(it["kind"], it["name"]):
            continue
        it["widthMM"], it["depthMM"], it["heightMM"] = footprint(it["kind"], it.get("published", {}))
        kept.append(it)
    print(f"kept {len(kept)} of {len(data['items'])}")
    data["items"] = kept
    path.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    return 0


OUT = Path(__file__).resolve().parent.parent / "Sources" / "Catalog" / "homedepot-acapulco.json"


def main() -> int:
    if "--reclean" in sys.argv:
        return reclean(OUT)
    if "--pair" in sys.argv:
        return pair_file(OUT)
    wanted = [k for k in sys.argv[1:] if k in CATEGORIES] or list(CATEGORIES)
    items: dict[str, dict] = {}
    for kind in wanted:
        for store in STORES:
            rows = list_category(CATEGORIES[kind], store)
            for r in rows:
                if not is_the_thing(kind, str(r.get("name", ""))):
                    continue
                iid = str(r.get("id"))
                it = items.setdefault(iid, dict(id=iid, kind=kind, sku=str(r.get("partNumber", "")),
                                                name=str(r.get("name", "")).strip(), brand=str(r.get("manufacturer", "")).strip(),
                                                url=SITE + str((r.get("seo") or {}).get("href", "")),
                                                # The path the API gives 404s; this is where the product page loads its large photo from.
                                                image="https://cdn.homedepot.com.mx/productos/{0}/{0}-z.jpg".format(r.get("partNumber", "")), stores={}))
                price = r.get(f"x_prices.{store['id']}.mxn")
                stock = r.get(f"inventories.{store['locId']}.quantity")
                it["stores"][store["id"]] = dict(
                    priceMXN=float(price) if price not in (None, "") else None,
                    stock=int(float(stock)) if stock not in (None, "") else None)
            print(f"{kind}: {len(rows)} listed at {store['name']}", flush=True)
            time.sleep(PAUSE)

    ids = list(items)
    for n, iid in enumerate(ids, 1):
        d = get(dict(id=iid, profileName="HDM_V2_findProductByIds_IncludeZeroPrices",
                     physicalStoreId=STORES[0]["id"], stLocId=STORES[0]["locId"], marketId=STORES[0]["market"]))
        entry = (d.get("contents") or [{}])[0]
        a = attr_map(entry)
        it = items[iid]
        w, dp, h = footprint(it["kind"], a)
        it["model"] = a.get("MODELO")
        it["widthMM"], it["depthMM"], it["heightMM"] = w, dp, h
        it["published"] = {k: a[k] for k in ("ANCHO", "LARGO", "ALTO", "FONDO", "PROFUNDIDAD", "TAMAÑO", "MONTAJE", "TIPO", "FORMA", "MATERIAL", "COLOR") if k in a}
        if n % 50 == 0:
            print(f"details {n}/{len(ids)}", flush=True)
        time.sleep(PAUSE)

    if "toilet" in wanted:
        pair_toilets(list(items.values()), fetch_tanks())

    out = dict(
        source="The Home Depot México (homedepot.com.mx), public product search",
        readAt=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%MZ"),
        note="Sizes are those published on each product page. Price and stock are per store at the time read and change; call the store before travelling.",
        stores=[{k: s[k] for k in ("id", "name", "address", "phone", "hours")} for s in STORES],
        items=sorted(items.values(), key=lambda i: (i["kind"], i["name"])),
    )
    # Inside Sources so the app bundles it.
    path = OUT
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    sized = sum(1 for i in items.values() if i["widthMM"] and i["depthMM"])
    print(f"wrote {path}: {len(items)} products, {sized} with a published footprint")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
