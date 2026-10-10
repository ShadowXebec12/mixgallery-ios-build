#!/usr/bin/env python3
"""Mock of the gallery server (response shapes copied from the live 8899 server) for simulator UI tests.

Serves synthetic data on 127.0.0.1:8899. Every POST is recorded and readable at /_log so the UI
tests can assert that the app really sent a rating, favorite, tag, etc.
"""
import colorsys
import json
import struct
import sys
import threading
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8899

ALBUMS = [("frontal pinup", "fro", 450), ("ass pinup", "ass", 450), ("prone bone sex", "pro", 450)]
V3_ALBUMS = [("v3 solo", "v3s", 120), ("v3 pair", "v3p", 120)]
POSE_LABELS = ["oral", "average", "best riz style"]
META_LABELS = ["added to collection", "0 immich favorites"]
ALL_LABELS = POSE_LABELS + META_LABELS + ["V5", "shoota"]
CHARS = ["doll (one piece)", "yae miko", "tsukumo yuki"]
MIXES = [
    ("U0UGJK", 900, "scia riz aroma nyan mix best", "chunk"),
    ("U1VCHS", 800, "scia fella riz mix", "chunk"),
    ("U04J5R", 700, "artist collaboration, fujimoto_tatsuki_(style), sciamano240 +6", "v5"),
    ("U045Q8", 600, "artist collaboration, fellatrix, aroma sensei +2", "v5"),
    ("U09XXC", 500, "blushyspicy, ydorangemaru, cutesexyrobutts +4", "v45"),
    ("U054W0", 400, "sciamano240, fellatrix, riz +3", "v45"),
    ("U0V3AA", 300, "v3 mix a", "v3"),
]

LOG = []
LOCK = threading.Lock()
STARS = {}
FAVS = {"images": {}, "images_v3": {}}


def rows_for(slug, n, v3=False):
    out = []
    for i in range(n):
        labs = [POSE_LABELS[i % 3]]
        if i % 2 == 0:
            labs.append("added to collection")
        out.append({
            "p": "/mock/%s/%s%03d.png" % (slug, slug, i),
            "n": "%s%03d.png" % (slug, i),
            "s": str(1000 + i),
            "h": "hash%s%03d" % (slug, i),
            "d": 1760000000 + i * 60,
            "pid": "P%05d" % i,
            "mid": MIXES[i % 4][0],
            "stars": 0,
            "labels": labs,
            "chars": [CHARS[i % 3]],
        })
    return out


def all_rows(v3=False):
    src = V3_ALBUMS if v3 else ALBUMS
    rows = {}
    for name, slug, n in src:
        rows[name] = rows_for(slug, n, v3)
    return rows


V45 = all_rows(False)
V3 = all_rows(True)


def apply_filters(rows, q):
    inc = [x for x in q.get("label", []) if x]
    exc = [x for x in q.get("exclude", []) if x]
    chars = [x for x in q.get("char", []) if x]
    mixes = [x for x in q.get("mix", []) if x]
    fav = (q.get("fav", [""])[0] or "") in ("1", "true")
    out = []
    for r in rows:
        labs = set(r["labels"])
        if inc and not all(x in labs for x in inc):
            continue
        if exc and any(x in labs for x in exc):
            continue
        if chars and not any(c in r.get("chars", []) for c in chars):
            continue
        if mixes and r["mid"] not in mixes:
            continue
        if fav and r["p"] not in FAVS["images"]:
            continue
        out.append(r)
    spec = (q.get("sort", [""])[0] or "")
    if spec.startswith("date"):
        out = sorted(out, key=lambda r: r["d"], reverse=spec.endswith("desc"))
    return out


def png(w, h, hue):
    """Tiny solid-color PNG with a lighter band so thumbnails are visually distinct."""
    r, g, b = [int(255 * c) for c in colorsys.hsv_to_rgb(hue, 0.55, 0.9)]
    rows = bytearray()
    for y in range(h):
        rows.append(0)
        band = (y * 6 // h) % 2 == 0
        px = bytes((r, g, b)) if band else bytes((max(r - 50, 0), max(g - 50, 0), max(b - 50, 0)))
        rows += px * w

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b""))


def index_of(path):
    try:
        return int(path.rsplit("/", 1)[1][3:6] if path.rsplit("/", 1)[1].startswith("v3") is False else path.rsplit("/", 1)[1][3:6])
    except Exception:
        return 0


def facets(rows):
    def count(key_fn):
        d = {}
        for r in rows:
            for k in key_fn(r):
                d[k] = d.get(k, 0) + 1
        return d
    return {
        "total": len(rows),
        "labels": count(lambda r: r["labels"]),
        "chars": count(lambda r: r.get("chars", [])),
        "mixes": count(lambda r: [r["mid"]]),
        "chunks": count(lambda r: ["milf,aged up"] if int(r["n"][3:6] or 0) % 2 == 0 else ["official style"]),
        "styles": count(lambda r: ["best riz style"] if "best riz style" in r["labels"] else []),
        "series": {"one piece": len(rows) // 3, "genshin impact": len(rows) // 3},
    }


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json"):
        if not isinstance(body, (bytes, bytearray)):
            body = json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        route = u.path
        v3 = route.startswith("/v3")

        if route == "/_log":
            with LOCK:
                return self._send(200, LOG)
        if route == "/_reset":
            with LOCK:
                LOG.clear()
                STARS.clear()
                FAVS["images"].clear()
                FAVS["images_v3"].clear()
            return self._send(200, {"ok": True})

        if route in ("/poses", "/v3poses"):
            src = V3_ALBUMS if v3 else ALBUMS
            return self._send(200, [{"pose": n, "slug": s, "count": c, "sample": "/mock/%s/%s000.png" % (s, s)}
                                    for n, s, c in src])

        if route in ("/pose", "/v3pose"):
            data = (V3 if v3 else V45).get(q.get("name", [""])[0])
            if data is None:
                return self._send(404, {"error": "unknown pose"})
            rows = apply_filters(data, q)
            page = int(q.get("page", ["0"])[0] or 0)
            per = int(q.get("per", ["200"])[0] or 200)
            out = [dict(r, stars=STARS.get(r["p"], 0)) for r in rows[page * per:(page + 1) * per]]
            return self._send(200, {"pose": q["name"][0], "total": len(rows), "page": page, "per": per,
                                    "labels": [], "exclude": [], "sort": "", "rows": out})

        if route == "/labelfilter":
            label = q.get("label", [""])[0]
            pose = q.get("pose", [""])[0]
            if label not in ALL_LABELS:
                return self._send(404, {"error": "unknown label: " + label})
            src = V45
            pool = src[pose] if pose else [r for rs in src.values() for r in rs]
            q2 = dict(q)
            q2["label"] = [label] + [x for x in q.get("label", [])[1:] if x]
            rows = apply_filters(pool, q2)
            page = int(q.get("page", ["0"])[0] or 0)
            per = int(q.get("per", ["200"])[0] or 200)
            return self._send(200, {"label": label, "pose": pose, "total": len(rows), "page": page, "per": per,
                                    "rows": rows[page * per:(page + 1) * per]})

        if route in ("/labels", "/v3labels"):
            pool = [r for rs in (V3 if v3 else V45).values() for r in rs]
            counts = {}
            for r in pool:
                for l in r["labels"]:
                    counts[l] = counts.get(l, 0) + 1
            names = ALL_LABELS if not v3 else ["oral", "added to collection"]
            return self._send(200, {"all": names, "meta": [m.lower() for m in META_LABELS],
                                    "counts": counts if q.get("counts") else {}})

        if route in ("/facets", "/v3facets"):
            name = q.get("name", [""])[0]
            src = V3 if v3 else V45
            if name:
                rows = apply_filters(src.get(name, []), q)
            else:
                label = q.get("label", [""])[0]
                pool = [r for rs in src.values() for r in rs]
                q2 = dict(q)
                q2["label"] = [label] + [x for x in q.get("label", [])[1:] if x]
                rows = apply_filters(pool, q2)
            return self._send(200, facets(rows))

        if route == "/styles":
            return self._send(200, {"styles": {"best riz style": 150}})

        if route == "/genmixes":
            if q.get("names"):
                return self._send(200, {"all": [{"id": i, "count": c, "name": n, "group": g} for i, c, n, g in MIXES]})
            return self._send(200, {"all": [{"id": i, "count": c} for i, c, _, _ in MIXES]})

        if route == "/idsearch":
            qs = q.get("q", [""])[0]
            rows = V45["frontal pinup"][:20]
            return self._send(200, {"q": qs, "kind": "mix", "id": qs.split(":")[-1], "total": len(rows), "rows": rows})

        if route in ("/prompt", "/v3prompt"):
            return self._send(200, {
                "prompt": "nsfw, 1girl, 1.5::doll (one piece)::, 0.7::artist:nyantcha::",
                "seed": "2463427800", "model": "", "request_type": "PromptGenerateRequest",
                "signed_hash": "abc", "mix_id": "U0UGJK", "character": "doll (one piece)",
                "prompt_id": "PHXXC0", "prompt_id_t1": "C4ZFNK", "prompt_id_t3": "Q7SCN4",
                "sections": {
                    "main": "nsfw, 1girl",
                    "artist_mix": {"sequence": ["nyantcha", "afrobull", "riz"],
                                   "text": "0.7::artist:nyantcha::, 0.6::afrobull::, 0.6::riz::"},
                    "body": "steam rising\n\n1.25::motion lines::",
                    "pose": "cowboy shot, arched back",
                    "face": "sexy and beautiful face",
                    "clothes": "2::sexy and skimpy bikini::",
                    "char_boxes": [{"text": "girl, nude matte lips, extreme smoky eye", "gender": "female"}],
                    "negative": "lowres, bad anatomy",
                    "chunks_used": [{"label": "milf", "group": "faces", "id": "x"}],
                    "params": {"sampler": "k_euler_ancestral", "steps": 26},
                },
            })

        if route == "/fav":
            return self._send(200, {"images": FAVS["images"], "mixes": {}, "images_v3": FAVS["images_v3"],
                                    "mixes_v3": {}, "stars": STARS})

        if route == "/immich_albums_phone":
            return self._send(200, {"all": ["+ New album", "Immich Favorites", "test styles"]})
        if route == "/crefs":
            return self._send(200, {"chars": [{"name": "yae miko", "mode": None, "count": 1},
                                              {"name": "tsukumo yuki", "mode": "character&style", "count": 1}]})
        if route == "/genchars":
            return self._send(200, {"all": ["Custom char (type name)", "doll (one piece)", "yae miko"]})
        if route == "/cref_thumb":
            return self._send(200, png(120, 180, 0.6), "image/png")

        if route in ("/thumb", "/img"):
            p = q.get("p", [""])[0]
            name = p.rsplit("/", 1)[-1]
            try:
                i = int(name[3:6] if not name.startswith("v3") else name[3:6])
            except ValueError:
                i = 0
            landscape = (i % 5 == 0)
            if route == "/thumb":
                w, h = (180, 120) if landscape else (120, 180)
            else:
                w, h = (600, 400) if landscape else (400, 600)
            return self._send(200, png(w, h, (i % 36) / 36.0), "image/png")

        return self._send(404, {"error": "not found: " + route})

    def do_POST(self):
        u = urlparse(self.path)
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            body = json.loads(raw.decode("utf-8")) if raw and raw[:1] in (b"{", b"[") else None
        except Exception:
            body = None
        with LOCK:
            LOG.append({"method": "POST", "path": u.path, "query": parse_qs(u.query),
                        "json": body, "bytes": len(raw)})
            if u.path == "/rate" and isinstance(body, dict):
                if body.get("value"):
                    STARS[body["path"]] = body["value"]
                else:
                    STARS.pop(body["path"], None)
            if u.path == "/fav" and isinstance(body, dict):
                kind = body.get("kind", "images")
                if body.get("on"):
                    FAVS.setdefault(kind, {})[body["key"]] = True
                else:
                    FAVS.setdefault(kind, {}).pop(body["key"], None)
        return self._send(200, {"ok": True})


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    print("mock gallery on", PORT, flush=True)
    srv.serve_forever()
