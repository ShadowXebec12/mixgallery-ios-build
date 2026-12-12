#!/usr/bin/env python3
"""Mock of the gallery server (response shapes copied from the live 8899 server) for simulator UI tests.

Serves synthetic data on 127.0.0.1:8899. Every POST is recorded and readable at /_log so the UI
tests can assert that the app really sent a rating, favorite, tag, job command, etc.
"""
import colorsys
import json
import struct
import sys
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8899

ALBUMS = [("frontal pinup", "fro", 450), ("ass pinup", "ass", 450), ("prone bone sex", "pro", 450),
          ("zz untagged test", "unt", 12),      # 5 rows with no label, 7 with a real one
          ("big ass pinup", "big", 30000)]      # speed tests: as big as the real ass pinup album
# classifier-grouped images that are in no album and have no label yet
UNLABELED = {"paizuri": ["/mock/unl/unl%03d.png" % i for i in range(8)],
             "boobs": ["/mock/unl/unl%03d.png" % i for i in range(8, 12)]}
V3_ALBUMS = [("v3 solo", "v3s", 120), ("v3 pair", "v3p", 120)]
POSE_LABELS = ["oral", "average", "best riz style"]
META_LABELS = ["added to collection", "0 immich favorites"]
ALL_LABELS = POSE_LABELS + META_LABELS + ["V5", "shoota", "doggystyle", "cowgirl", "lower body", "close up", "from behind",
                                          # #87: label_groups.txt lists only the first two; the others go by name
                                          "impaint needed hands", "body thick", "impaint needed brand new", "body brand new"]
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
WIKI_SECTIONS = ["face", "clothes", "scene", "body", "pose", "sex_acts", "male"]
WIKI_TAGS = {
    "face": [("aged up", 15685), ("thick lips", 9204), ("lipstick", 7311), ("smug", 4120)],
    "clothes": [("skimpy clothes", 6805), ("gold bikini", 900)],
    "scene": [("blurry background", 28172)],
    "body": [("huge ass", 33101), ("wide hips", 12000)],
    "pose": [("standing", 23785), ("arched back", 8000)],
    "sex_acts": [("she's bimbofied", 930)],
    "male": [("interracial", 500)],
}

LOG = []
LOCK = threading.Lock()
STARS = {}
NOTES = {}      # #106: path -> set of notes
FAVS = {"images": {}, "images_v3": {}, "mixes": {}, "mixes_v3": {}}
LABEL_EDITS = {}      # path -> current labels (after /label edits)
QUICK = {}            # path -> set of quick-tag lists
POSELISTS = {}        # path -> set of pose list names
PAGEHITS = {}         # "route|name|page" -> times requested (catches a page fetched twice)
LASTPOSE = {}         # query of the latest /pose request (checks what the grid asked for)
APPDATA = {}          # (app, kind) -> {updatedAt, data}
# speed tests: latency like the real server over Wi-Fi (set by /_set, cleared by /_reset)
DELAY = {"thumbs": 0.0, "page": 0.0, "page0": 0.0, "fail502": 0.0,
         "drift": 0.0, "thumbfail": 0.0}   # drift: Unlabeled "Drift riz" (30k) loses an image every N s; thumbfail: some thumbs fail once
DRIFT = {"t0": 0.0, "n": 30000}
THUMBFAILED = set()   # fail502: next N /label_batch apply, then 502
POSEQ = []            # #87: every /pose page query (page 0 too)
THUMBHITS = [0]       # thumbnails served (POST /thumbs paths + GET /thumb)
LASTXALBUM = {}       # query of the latest /xalbum page request
SEARCHQ = []          # #89: every /search page query
NONPOSE = "not in pose dir"
PEDITS = {}           # round 107: edited prompts
PINS = {}             # round 107: view -> pinned paths


def rows_for(slug, n):
    out = []
    for i in range(n):
        labs = [POSE_LABELS[i % 3]]
        if i % 2 == 0:
            labs.append("added to collection")
        if slug == "unt":
            labs = [] if i < 5 else ["average"]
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
            "chars": [] if slug == "unt" else [CHARS[i % 3]],
        })
    return out


V45 = {name: rows_for(slug, n) for name, slug, n in ALBUMS}
V3 = {name: rows_for(slug, n) for name, slug, n in V3_ALBUMS}

# #84: label_groups.txt shape (GET /label_groups) and saved combos (GET/POST /label_combos)
LABEL_GROUPS = [
    {"name": "Pose", "labels": ["oral", "doggystyle", "cowgirl"]},
    {"name": "Framing", "labels": ["lower body", "close up"]},
    {"name": "Secondary pose", "labels": ["from behind"]},
    {"name": "Style", "labels": ["best riz style"]},
    {"name": "Body", "labels": ["body thick"]},
    {"name": "Inpaint", "labels": ["impaint needed hands"]},
    {"name": "Male", "labels": ["shoota", "ugly male"]},
    {"name": "Scene", "labels": ["background beach"]},      # #90: no image has it: the sheet still lists it
    {"name": "Other", "labels": ["average", "added to collection"]},
]
COMBOS = {"groups": [], "combos": [{"name": "doggy low", "labels": ["doggystyle", "lower body"], "group": ""}]}
# Unlabeled album (GET /xalbums, /xalbum): even rows only have WD tagger names (wd=1), odd rows a real label
XALB = []
for _i in range(40):
    _p = "/mock/xal/xal%03d.png" % _i
    XALB.append({"p": _p, "n": "xal%03d.png" % _i, "s": str(2000 + _i), "h": "hashxal%03d" % _i,
                 "d": 1760000000 + _i * 60, "stars": 0, "c": [CHARS[_i % 3]],
                 "tags": ["reverse cowgirl" if _i % 4 else "prone bone"],
                 "real": [] if _i % 2 == 0 else ["oral", "best riz style"]})


def xal_row(r):
    # like the live server: `labels` = real pose labels or the WD guess, `rl` = every real label (#87 badges)
    real = LABEL_EDITS.get(r["p"], r["real"])
    pose = [l for l in real if l not in ("best riz style",) and l not in META_LABELS]
    row = {"p": r["p"], "n": r["n"], "s": r["s"], "h": r["h"], "d": r["d"], "stars": STARS.get(r["p"], 0),
           "labels": pose or r["tags"], "wd": 0 if pose else 1}
    if real:
        row["rl"] = real
    return row


def pg_groups(rows):
    """#87 pggroup=count: groups by first label, biggest first, newest first inside; pg + pgn per row."""
    key = [(labels_of(r) or ["no pose label"])[0] for r in rows]
    cnt = {}
    for k in key:
        cnt[k] = cnt.get(k, 0) + 1
    order = sorted(cnt, key=lambda k: (-cnt[k], k))
    pairs = sorted(zip(key, rows), key=lambda kr: (order.index(kr[0]), -kr[1]["d"]))
    return [dict(r, pg=k, pgn=cnt[k]) for k, r in pairs]


def labels_of(r):
    return LABEL_EDITS.get(r["p"], r["labels"])


def live(r):
    return dict(r, stars=STARS.get(r["p"], 0), labels=labels_of(r))


def apply_filters(rows, q):
    inc = [x for x in q.get("label", []) if x]
    exc = [x for x in q.get("exclude", []) if x]
    chars = [x for x in q.get("char", []) if x]
    mixes = [x for x in q.get("mix", []) if x]
    qt = [x for x in q.get("qt", []) if x]
    qtx = [x for x in q.get("qt_exclude", []) if x]
    nameq = (q.get("nameq", [""])[0] or "").lower()
    hashq = (q.get("hashq", [""])[0] or "").lower()
    pids = [x.upper() for x in q.get("pid", []) if x]
    fav = (q.get("fav", [""])[0] or "") in ("1", "true")
    nolabel = (q.get("nolabel", [""])[0] or "") in ("1", "true")
    out = []
    for r in rows:
        labs = set(labels_of(r))
        if nolabel and any(l not in META_LABELS for l in labs):
            continue
        if inc and not all(x in labs for x in inc):
            continue
        if exc and any(x in labs for x in exc):
            continue
        if chars and not any(c in r.get("chars", []) for c in chars):
            continue
        if mixes and r["mid"] not in mixes:
            continue
        if nameq and nameq not in r["n"].lower():
            continue
        if hashq and hashq not in r["h"].lower():
            continue
        if pids and r["pid"] not in pids:
            continue
        mine = QUICK.get(r["p"], set())
        if qt and not any(k in mine for k in qt):
            continue
        if qtx and any(k in mine for k in qtx):
            continue
        if fav and r["p"] not in FAVS["images"]:
            continue
        out.append(r)
    spec = (q.get("sort", [""])[0] or "")
    if spec.startswith("date"):
        out = sorted(out, key=lambda r: r["d"], reverse=spec.endswith("desc"))
    return out


def png(w, h, hue):
    """Tiny PNG with alternating bands so thumbnails are visually distinct."""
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


def facets(rows):
    def count(key_fn):
        d = {}
        for r in rows:
            for k in key_fn(r):
                d[k] = d.get(k, 0) + 1
        return d
    return {
        "total": len(rows),
        "labels": count(labels_of),
        "chars": count(lambda r: r.get("chars", [])),
        "mixes": count(lambda r: [r["mid"]]),
        "chunks": count(lambda r: ["milf,aged up"] if int(r["n"][3:6] or 0) % 2 == 0 else ["official style"]),
        "styles": count(lambda r: ["best riz style"] if "best riz style" in labels_of(r) else []),
        "series": {"one piece": len(rows) // 3, "genshin impact": len(rows) // 3},
    }


def mix_file(group):
    mixes = []
    for rank, (mid, cnt, name, g) in enumerate([m for m in MIXES if (m[3] == group or (group == "v45" and m[3] == "chunk"))], 1):
        mixes.append({"rank": str(rank), "count": str(cnt), "family": "fam a" if rank % 2 else "fam b", "name": name,
                      "block": "0.5::sciamano240::, 1.9::artist:riz::, mix %s" % mid,
                      "artists": ["sciamano240", "riz"], "id": mid,
                      "images": ["/mock/fro/fro%03d.png" % i for i in range(rank, rank + 6)]})
    return {"mixes": mixes, "families": ["fam a", "fam b"]}


def page_of(rows, q, default_per):
    page = int(q.get("page", ["0"])[0] or 0)
    per = int(q.get("per", [str(default_per)])[0] or default_per)
    return page, per, [live(r) for r in rows[page * per:(page + 1) * per]]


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
        src = V3 if v3 else V45
        everything = [r for rs in src.values() for r in rs]

        if route == "/_log":
            with LOCK:
                return self._send(200, LOG)
        if route == "/_pagehits":
            with LOCK:
                return self._send(200, PAGEHITS)
        if route == "/_lastpose":
            with LOCK:
                return self._send(200, LASTPOSE)
        if route == "/_set":
            if "drift" in q:
                DRIFT["t0"] = time.time()
            THUMBFAILED.clear()
            for k in DELAY:
                if k in q:
                    DELAY[k] = float(q[k][0])
            return self._send(200, dict(DELAY))
        if route == "/_poseq":
            with LOCK:
                return self._send(200, POSEQ)
        if route == "/_thumbhits":
            return self._send(200, {"n": THUMBHITS[0]})
        if route == "/_searchq":
            with LOCK:
                return self._send(200, SEARCHQ)
        if route == "/_lastxalbum":
            with LOCK:
                return self._send(200, LASTXALBUM)
        if route == "/_reset":
            with LOCK:
                for k in DELAY:
                    DELAY[k] = 0.0
                POSEQ.clear()
                SEARCHQ.clear()
                LASTXALBUM.clear()
                LOG.clear()
                STARS.clear()
                LABEL_EDITS.clear()
                QUICK.clear()
                POSELISTS.clear()
                PINS.clear()
                for k in FAVS:
                    FAVS[k].clear()
            return self._send(200, {"ok": True})

        if route == "/label_groups":
            return self._send(200, LABEL_GROUPS)
        if route == "/pose_base":
            # #90: a pose group row carries its full pose labels ("combos") next to the sub-rows
            return self._send(200, [
                {"tag": "oral", "count": 30, "subs": [{"label": "from side", "group": "framing", "count": 5}],
                 "combos": [{"label": "oral cowboy shot", "count": 7}, {"label": "oral lying on side", "count": 4}]},
                {"tag": "cowgirl", "count": 20, "subs": [], "combos": []}])
        if route == "/pose_group_labels":
            g = q.get("group", [""])[0].lower()
            labs = [{"label": g + " from side", "count": 3, "v45": 2, "v3": 0, "v5": 1},
                    {"label": g + " lower body", "count": 0, "v45": 0, "v3": 0, "v5": 0}] if g else []
            return self._send(200, {"group": g, "labels": labs})
        # #106 routes (same shapes as gallery_server.py / mg106.py)
        if route == "/wiki_tree":
            labs = q.get("label", [])
            return self._send(200, {"ver": q.get("ver", ["45"])[0], "labels": [
                {"label": l, "count": 3 - i if i < 3 else 0,
                 "subs": [{"label": "from side", "count": 2}] if i == 0 else []} for i, l in enumerate(labs)]})
        if route == "/wiki_label_tags":
            return self._send(200, {"label": q.get("label", [""])[0], "sub": "", "ver": "45", "total": 3, "read": 3,
                                    "sections": {"face": [{"tag": "aged up", "count": 3}, {"tag": "smirk", "count": 1}],
                                                 "clothes": [], "scene": [], "body": [{"tag": "huge ass", "count": 2}],
                                                 "pose": [], "sex_acts": [], "male": []}})
        if route == "/wiki_label_paths":
            return self._send(200, {"paths": [r["p"] for r in everything[:3]]})
        if route == "/pose_combo_albums":
            return self._send(200, {"ver": q.get("ver", ["45"])[0], "albums": sorted(V45.keys())})
        if route == "/pose_combos":
            return self._send(200, {"album": q.get("album", [""])[0], "ver": "45", "images": 3,
                                    "combos": [{"labels": ["frontal pinup", "from side"], "count": 2}],
                                    "labels": [{"label": "frontal pinup", "count": 3}, {"label": "from side", "count": 2}]})
        if route == "/notes_all":
            with LOCK:
                cnt = {}
                for ns in NOTES.values():
                    for n in ns:
                        cnt[n] = cnt.get(n, 0) + 1
            return self._send(200, {"notes": [{"note": k, "count": v} for k, v in sorted(cnt.items(), key=lambda z: -z[1])]})
        if route == "/note_paths":
            n = q.get("note", [""])[0].lower()
            with LOCK:
                return self._send(200, {"paths": [p for p, ns in NOTES.items() if any(n in x.lower() for x in ns)]})
        if route == "/mg_fileinfo":
            return self._send(200, {"source": "C:/mock/NAI gens/" + q.get("p", [""])[0].rsplit("/", 1)[-1],
                                    "others": [], "notes": sorted(NOTES.get(q.get("p", [""])[0], set()))})
        if route == "/immich_move_dests":
            return self._send(200, {"groups": [
                {"ver": "v4.5", "title": "Move (v4.5)", "dests": [{"i": 1, "name": "No name characters", "path": "x"},
                                                                  {"i": 3, "name": "test styles", "path": "y"}]},
                {"ver": "v3", "title": "Move (v3)", "dests": [{"i": 1, "name": "no name chars v3", "path": "z"}]},
                {"ver": "v5", "title": "Move (v5)", "dests": [{"i": 1, "name": "no name v5", "path": "w"}]}]})
        if route == "/job_history":
            jobs = [{"file": "20261118_1%04d_job.json" % i, "id": "id%04d" % i,
                     "model": ["v4.5", "v4.5", "v5", "v3"][i % 4], "time": "2026-11-18 10:%02d:00" % (i % 60),
                     "char": ["yae miko", "tifa lockhart", "doll (one piece)"][i % 3], "n": 10 + i, "mode": "i2i"}
                    for i in range(40)]
            return self._send(200, {"jobs": jobs})
        if route == "/jobs_live":
            return self._send(200, {"targets": [
                {"id": "dev", "state": "running", "chars": ["yae miko"], "last": "gen 3/64",
                 "queued": [{"n": 2, "what": "album tifa lockhart i2i ass pinup"}], "queue_count": 1},
                {"id": "v5", "state": "idle", "chars": [], "last": "", "queued": [], "queue_count": 0},
                {"id": "mix", "state": "idle"}]})
        if route == "/pose_group_of":
            labs = [x for x in q.get("labels", [""])[0].split("|") if x]
            grp = next((g for g in ("doggystyle", "cowgirl", "oral") if g in labs), "")
            return self._send(200, {"group": grp})
        if route == "/label_combos":
            with LOCK:
                return self._send(200, COMBOS)
        if route == "/xalbums":
            cards = [{"pose": "mock unlabeled", "count": len(XALB), "sample": XALB[0]["p"], "tab": "api", "sub": "Best riz"}]
            if DELAY["drift"]:
                cards.append({"pose": "mock drift", "count": DRIFT["n"], "sample": "/mock/dri/dri00000.png",
                              "tab": "api", "sub": "Drift riz"})
            return self._send(200, cards)
        if route == "/xtags":
            with LOCK:
                LOG.append({"method": "GET", "path": "/xtags", "query": q, "json": None, "bytes": 0})
            cnt, ccnt = {}, {}
            for r in XALB:
                for t in r["tags"]:
                    cnt[t] = cnt.get(t, 0) + 1
                for c in r["c"]:
                    ccnt[c] = ccnt.get(c, 0) + 1
            return self._send(200, {"tags": [{"tag": t, "count": c} for t, c in sorted(cnt.items())],
                                    "chars": [{"char": c, "count": n} for c, n in sorted(ccnt.items())]})
        if route == "/xalbum" and q.get("name", [""])[0] == "mock drift":
            # a big album that changes while you scroll (new gens, ratings from elsewhere)
            gone = int((time.time() - DRIFT["t0"]) / DELAY["drift"]) if DELAY["drift"] else 0
            ids = range(gone, DRIFT["n"])
            path = "/mock/dri/dri%05d.png"
            page = int(q.get("page", ["0"])[0] or 0)
            per = int(q.get("per", ["200"])[0] or 200)
            d = DELAY["page0"] if page == 0 else DELAY["page"]
            if d:
                time.sleep(d)
            if q.get("paths"):
                return self._send(200, {"total": len(ids), "paths": [path % i for i in ids]})
            rows = [{"p": path % i, "n": "dri%05d.png" % i, "s": str(i), "h": "hashdri%05d" % i, "d": 1760000000 + i,
                     "stars": 0, "labels": ["cowgirl"], "wd": 1} for i in ids[page * per:(page + 1) * per]]
            return self._send(200, {"pose": "mock drift", "total": len(ids), "page": page, "per": per, "rows": rows})
        if route == "/xalbum":
            tag = q.get("tag", [""])[0]
            chars = [c for c in q.get("char", []) if c]
            pick = [r for r in XALB if (not tag or tag in r["tags"]) and (not chars or any(c in r["c"] for c in chars))]
            rows = [xal_row(r) for r in pick]
            if not q.get("paths"):
                with LOCK:
                    LASTXALBUM.clear()
                    LASTXALBUM.update(q)
            if q.get("paths"):
                return self._send(200, {"total": len(rows), "paths": [r["p"] for r in rows]})
            page = int(q.get("page", ["0"])[0] or 0)
            per = int(q.get("per", ["200"])[0] or 200)
            return self._send(200, {"pose": q.get("name", [""])[0], "total": len(rows), "page": page, "per": per,
                                    "rows": rows[page * per:(page + 1) * per]})

        if route == "/appdata":
            doc = APPDATA.get((q.get("app", [""])[0], q.get("kind", [""])[0]))
            if doc is None:
                return self._send(200, {"ok": True, "exists": False, "updatedAt": 0, "data": None})
            return self._send(200, {"ok": True, "exists": True, "updatedAt": doc["updatedAt"], "data": doc["data"]})

        if route == "/unlabeled":
            def left(paths):
                return [p for p in paths if not any(l not in META_LABELS for l in LABEL_EDITS.get(p, []))]
            pose = q.get("pose", [""])[0]
            if not pose:
                groups = [{"pose": k, "count": len(left(v)), "sample": left(v)[0]} for k, v in UNLABELED.items() if left(v)]
                return self._send(200, {"groups": groups, "total": sum(g["count"] for g in groups),
                                        "sources": ["ditto_v45_pose_results.json"]})
            paths = left(UNLABELED.get(pose, []))
            rows = [{"p": p, "n": p.rsplit("/", 1)[-1], "s": "1", "d": 1760000000, "stars": STARS.get(p, 0),
                     "labels": LABEL_EDITS.get(p, []), "classified": pose} for p in paths]
            return self._send(200, {"pose": pose, "total": len(rows), "page": 0, "per": 200, "rows": rows})

        if route in ("/poses", "/v3poses"):
            return self._send(200, [{"pose": n, "slug": s, "count": c, "sample": "/mock/%s/%s000.png" % (s, s)}
                                    for n, s, c in (V3_ALBUMS if v3 else ALBUMS)])

        if route in ("/pose", "/v3pose"):
            data = src.get(q.get("name", [""])[0])
            if data is None:
                return self._send(404, {"error": "unknown pose"})
            rows = apply_filters(data, q)
            mine = PINS.get(q.get("pin", [""])[0]) or []
            if mine:
                rows = [dict(r, pin=1) for r in rows if r["p"] in mine] + [r for r in rows if r["p"] not in mine]
            grouped = (q.get("sort", [""])[0] or "").startswith("poselabel") and q.get("pggroup", [""])[0] == "count"
            if grouped:
                rows = pg_groups([live(r) for r in rows])      # same order for pages and the path list
            if q.get("paths"):
                return self._send(200, {"total": len(rows), "paths": [r["p"] for r in rows]})
            with LOCK:
                POSEQ.append(q)
            page, per, out = page_of(rows, q, 200)
            if grouped:
                out = rows[page * per:(page + 1) * per]
            d = DELAY["page0"] if page == 0 else DELAY["page"]
            if d:
                time.sleep(d)
            with LOCK:
                k = "%s|%s|%s|%s" % (route, q["name"][0], page, q.get("sort", [""])[0])
                PAGEHITS[k] = PAGEHITS.get(k, 0) + 1
            if page > 0:
                time.sleep(0.4)     # a real later page takes a moment; that's when repeat requests pile up
                LASTPOSE.clear()
                LASTPOSE.update(q)
            reply = {"pose": q["name"][0], "total": len(rows), "page": page, "per": per,
                     "labels": [], "exclude": [], "sort": "", "rows": out}
            if grouped and page == 0:
                gl = []
                for r in rows:
                    if gl and gl[-1][0] == r["pg"]:
                        gl[-1][1] += 1
                    else:
                        gl.append([r["pg"], 1])
                reply["groups"] = gl
            return self._send(200, reply)

        if route == "/labelfilter":
            label = q.get("label", [""])[0]
            pose = q.get("pose", [""])[0]
            if label not in ALL_LABELS:
                return self._send(404, {"error": "unknown label: " + label})
            pool = V45[pose] if pose else [r for rs in V45.values() for r in rs]
            q2 = dict(q)
            q2["label"] = [label] + [x for x in q.get("label", [])[1:] if x]
            rows = apply_filters(pool, q2)
            page, per, out = page_of(rows, q, 200)
            return self._send(200, {"label": label, "pose": pose, "total": len(rows), "page": page, "per": per,
                                    "rows": out})

        if route in ("/search", "/searchfacets"):
            # the indexed search: same reply shapes as the live server (#89: groups are
            # [name, count, start] lists, one per album; every 7th image stands in for an image no pose
            # album holds, grouped last as "not in pose dir"; scope= / album= / group= like live)
            pool = V3 if q.get("ver", [""])[0] == "v3" else V45
            if q.get("album", [""])[0]:
                # one album (the app's album Filters sheet counts, #88): every row of that album
                tagged = [(q["album"][0], r) for r in pool.get(q["album"][0], [])]
            else:
                tagged = []
                for a, rs in pool.items():
                    for i, r in enumerate(rs):
                        tagged.append((NONPOSE if i % 7 == 6 else a, r))
                tagged.sort(key=lambda x: x[0] == NONPOSE)        # stable: pose albums first
            sc = q.get("scope", [""])[0]
            if sc == "pose":
                tagged = [x for x in tagged if x[0] != NONPOSE]
            elif sc == "nopose":
                tagged = [x for x in tagged if x[0] == NONPOSE]
            album_of = {id(r): a for a, r in tagged}
            rows = apply_filters([r for _, r in tagged], q)
            if route == "/searchfacets":
                return self._send(200, facets(rows))
            if q.get("series"):
                rows = rows[: len(rows) // 3]
            grp = q.get("group", [""])[0]
            flat = q.get("flat", [""])[0] == "1" and grp not in ("char", "mix")
            key = None
            if grp == "char":
                key = lambda r: (r.get("chars") or ["(unresolved character)"])[0]
            elif grp == "mix":
                key = lambda r: r.get("mid") or "(no mix)"
            elif not flat:
                key = lambda r: album_of.get(id(r), "")
            groups = []
            if key:
                order = {}
                for r in rows:
                    order[key(r)] = order.get(key(r), 0) + 1
                names = list(order) if grp not in ("char", "mix") else sorted(order, key=lambda k: -order[k])
                rank = {k: i for i, k in enumerate(names)}
                rows = sorted(rows, key=lambda r: rank[key(r)])
                start = 0
                for k in names:
                    groups.append([k, order[k], start])
                    start += order[k]
            if q.get("paths", [""])[0] == "1":
                return self._send(200, {"total": len(rows), "paths": [r["p"] for r in rows]})
            page, per, out = page_of(rows, q, 200)
            for r, o in zip(rows[page * per:(page + 1) * per], out):
                o["album"] = key(r) if key else album_of.get(id(r), "")
                if album_of.get(id(r)) == NONPOSE:
                    o["nopose"] = 1
            with LOCK:
                SEARCHQ.append(q)
            return self._send(200, {"total": len(rows), "page": page, "per": per, "truncated": False,
                                    "groups": groups, "rows": out, "hidden": 0, "ms": [1, 1]})

        if route in ("/globalfilter", "/v3globalfilter", "/seriesfilter"):
            rows = apply_filters(everything, q)
            if q.get("series"):
                rows = rows[: len(rows) // 3]
            page, per, out = page_of(rows, q, 400)
            return self._send(200, {"total": len(rows), "page": page, "per": per, "truncated": False,
                                    "groups": [], "rows": out})

        if route in ("/labels", "/v3labels"):
            counts = {}
            for r in everything:
                for l in labels_of(r):
                    counts[l] = counts.get(l, 0) + 1
            names = ALL_LABELS if not v3 else ["oral", "added to collection"]
            return self._send(200, {"all": names, "meta": [m.lower() for m in META_LABELS],
                                    "counts": counts if q.get("counts") else {}})

        if route in ("/facets", "/v3facets"):
            name = q.get("name", [""])[0]
            if name:
                rows = apply_filters(src.get(name, []), q)
            elif q.get("source", [""])[0] == "global":
                rows = apply_filters(everything, q)
            else:
                label = q.get("label", [""])[0]
                q2 = dict(q)
                q2["label"] = [label] + [x for x in q.get("label", [])[1:] if x]
                rows = apply_filters(everything, q2)
            return self._send(200, facets(rows))

        if route == "/styles":
            return self._send(200, {"styles": {"best riz style": 450}})

        if route in ("/chars", "/v3chars"):
            counts = {}
            for r in everything:
                for c in r["chars"]:
                    counts[c] = counts.get(c, 0) + 1
            return self._send(200, {"all": sorted(counts), "counts": counts})

        if route == "/series":
            return self._send(200, {"all": {"one piece": {"label": "One Piece", "aliases": ["op"], "count_chars": 1},
                                            "genshin impact": {"label": "Genshin Impact", "aliases": ["genshin"], "count_chars": 1}},
                                    "counts": {"one piece": 450, "genshin impact": 450}})

        if route == "/genmixes":
            if q.get("names"):
                return self._send(200, {"all": [{"id": i, "count": c, "name": n, "group": g} for i, c, n, g in MIXES]})
            return self._send(200, {"all": [{"id": i, "count": c} for i, c, _, _ in MIXES]})

        if route == "/mixes.json":
            return self._send(200, mix_file("v45"))
        if route == "/mixes_v3.json":
            return self._send(200, mix_file("v3"))
        if route == "/mixes_v5.json":
            return self._send(200, mix_file("v5"))

        if route == "/idsearch":
            qs = q.get("q", [""])[0]
            rows = [live(r) for r in V45["frontal pinup"][:20]]
            return self._send(200, {"q": qs, "kind": "mix", "id": qs.split(":")[-1], "total": len(rows), "rows": rows})

        if route == "/promptsearch":
            qs = q.get("q", [""])[0]
            return self._send(200, {"q": qs, "count": 1,
                                    "hits": [{"type": "chunk", "label": "milf,aged up", "text": "2.05::milf, aged up::, " + qs}]})

        if route in ("/prompt", "/v3prompt"):
            out = {
                "prompt": "nsfw, 1girl, 1.5::doll (one piece)::, 0.7::artist:nyantcha::",
                "editable": {"base": "nsfw, 1girl, 1.5::doll (one piece)::, 0.7::artist:nyantcha::",
                             "boxes": ["girl, nude matte lips, extreme smoky eye"], "neg": "lowres, bad anatomy"},
                "section_random": {"face": {"actual": "sexy and beautiful face", "random": "||sexy and beautiful face|smug||"}},
                "seed": "2463427800", "model": "", "request_type": "PromptGenerateRequest",
                "signed_hash": "abc", "mix_id": "U0UGJK", "character": "doll (one piece)",
                "prompt_id": "PHXXC0", "prompt_id_t1": "C4ZFNK", "prompt_id_t3": "Q7SCN4",
                "sections": {
                    "main": "nsfw, 1girl",
                    "artist_mix": {"sequence": ["nyantcha", "afrobull", "riz"],
                                   "text": "0.7::artist:nyantcha::, 0.6::afrobull::, 0.6::riz::"},
                    "body": "steam rising\n\n1.25::motion lines::",
                    "body_pose": "steam rising, cowboy shot",
                    "cleaned": "nsfw, 1girl, cleaned",
                    "pose": "cowboy shot, arched back",
                    "face": "sexy and beautiful face",
                    "clothes": "2::sexy and skimpy bikini::",
                    "char_boxes": [{"text": "girl, nude matte lips, extreme smoky eye", "gender": "female"}],
                    "actual": {"text": "actual prompt text", "char_boxes": []},
                    "negative": "lowres, bad anatomy",
                    "chunks_used": [{"label": "milf", "group": "faces", "id": "x"}],
                    "params": {"sampler": "k_euler_ancestral", "steps": 26},
                },
            }
            e = PEDITS.get(q.get("p", [""])[0])
            if e:
                out["edited"] = dict(out, prompt=e["base"], editable=e)
            return self._send(200, out)

        if route == "/fav":
            return self._send(200, {"images": FAVS["images"], "mixes": FAVS["mixes"], "images_v3": FAVS["images_v3"],
                                    "mixes_v3": FAVS["mixes_v3"], "stars": STARS})

        if route == "/imglabels":
            p = q.get("p", [""])[0]
            row = next((r for r in everything if r["p"] == p), None)
            return self._send(200, {"labels": labels_of(row) if row else [], "stars": STARS.get(p, 0)})
        if route == "/quicktag_membership":
            p = q.get("p", [""])[0]
            return self._send(200, {"path": p, "lists": sorted(QUICK.get(p, set()))})
        if route == "/poselist_names":
            return self._send(200, [{"pose": "0 after sex", "count": 67}, {"pose": "0 best poses", "count": 12}])
        if route == "/poselist_membership":
            p = q.get("p", [""])[0]
            return self._send(200, {"path": p, "poses": sorted(POSELISTS.get(p, set()))})

        if route == "/immich_albums_phone":
            return self._send(200, {"all": ["+ New album", "Immich Favorites", "test styles"]})
        if route == "/charlist":
            src = (q.get("src") or [""])[0]
            items = {"favorites": [["yae miko", "genshin impact", 0, ""], ["doll (one piece)", "one piece", 0, ""]],
                     "refs": [["yae miko", "genshin impact", 1, ""]],
                     "aliases": [["jjk", "jujutsu kaisen"]]}.get(src, [["kugisaki nobara", "jujutsu kaisen", 5, ""]])
            if (q.get("v") or [""])[0] == "1":
                return self._send(200, {"v": "1", "same": True})
            return self._send(200, {"v": "1", "items": items})
        if route == "/crefs":
            return self._send(200, {"chars": [{"name": "yae miko", "mode": None, "count": 1},
                                              {"name": "tsukumo yuki", "mode": "character&style", "count": 1}]})
        if route == "/genchars":
            if q.get("all"):      # the full character-clips roster
                return self._send(200, {"all": ["Custom char (type name)", "doll (one piece)", "makise kurisu",
                                                "mikasa ackerman", "yae miko"]})
            return self._send(200, {"all": ["Custom char (type name)", "doll (one piece)", "yae miko"]})
        if route == "/cref_thumb":
            return self._send(200, png(120, 180, 0.6), "image/png")
        if route == "/regen_status":
            return self._send(200, {"ok": True, "running": False, "queue": 0, "log": ["idle"], "error": ""})

        # ---- wiki ----
        if route == "/wikitags":
            sec = q.get("section", [""])[0]
            needle = (q.get("q", [""])[0] or "").lower()
            tags = [{"tag": t, "count": c, "albums": 3} for t, c in WIKI_TAGS.get(sec, []) if needle in t.lower()]
            return self._send(200, {"section": sec, "sections": WIKI_SECTIONS, "total": len(tags), "tags": tags})
        if route == "/wikisnippets":
            sn = [{"key": "huge ass|wide hips", "display": "5.55::huge ass::,\n2.15::wide hips::",
                   "clustered": "huge ass\n\nwide hips", "count": 166, "uniq": 39,
                   "samples": ["/mock/fro/fro%03d.png" % i for i in range(4)]}]
            return self._send(200, {"type": q.get("type", [""])[0], "album": q.get("album", [""])[0],
                                    "types": ["body", "face", "pose", "combo", "clothes"], "total": 1, "snippets": sn})
        if route == "/wikisnippet":
            rows = V45["frontal pinup"][:6]
            return self._send(200, {"type": q.get("type", [""])[0], "album": q.get("album", [""])[0],
                                    "key": q.get("key", [""])[0], "display": "", "total": len(rows), "rows": rows})
        if route == "/wikialbum":
            return self._send(200, {"album": q.get("album", [""])[0],
                                    "tags": {s: [{"tag": t, "count": c} for t, c in v] for s, v in WIKI_TAGS.items()},
                                    "randomizers": [{"text": "||confident expression|seductive smile||", "count": 3284}],
                                    "pose_randomizers": [{"text": "||yoga pants|bikini||", "count": 701}]})
        if route == "/wikirandom":
            return self._send(200, {"type": q.get("type", [""])[0], "album": q.get("album", [""])[0], "label": [],
                                    "text": "thick lips, silver lipstick", "p": "/mock/fro/fro000.png"})
        if route == "/wikifamilies":
            return self._send(200, {"album": q.get("album", [""])[0], "total_families": 1, "page": 0, "per": 20,
                                    "families": [{"t3": "QKC9A8", "count": 5, "rep_p": "/mock/fro/fro000.png",
                                                  "hashes": [], "preview": "narrow waist, view from her back"}]})
        if route == "/wikifamily":
            return self._send(200, {"album": q.get("album", [""])[0], "t3": q.get("t3", [""])[0], "count": 5,
                                    "pose_corrected": False,
                                    "sections": {"body": "narrow waist, huge ass", "pose": "standing"},
                                    "rows": V45["frontal pinup"][:5]})
        if route in ("/wikitag", "/wikitag_all"):
            rows = V45["frontal pinup"][:6]
            return self._send(200, {"section": q.get("section", [""])[0], "tag": q.get("tag", [""])[0],
                                    "album": q.get("album", [""])[0], "total": len(rows), "rows": rows})

        if route == "/gen_refs":
            # #100: the Generate page's Refs tab (char ref images + registered vibes)
            # #109: live sizes: 335 refs (Show all), some with no char, two whose files are gone (404)
            refs = [{"path": "/mock/ref/%s%03d.png" % ("dead" if i in (48, 49) else "ref", i),
                     "char": None if i % 10 == 9 else CHARS[i % 3]} for i in range(335)]
            return self._send(200, {"refs": refs, "vibes": []})
        if route == "/gen_ref_thumb":
            # wide and tall refs on purpose: a wide one used to spill over its neighbours (#100)
            name = q.get("p", [""])[0].rsplit("/", 1)[-1]
            if name.startswith("dead"):
                return self._send(404, {"error": "not found"})
            try:
                i = int(name[3:6])
            except ValueError:
                i = 0
            w, h = (300, 120) if i % 2 == 0 else (120, 200)
            return self._send(200, png(w, h, (i % 36) / 36.0), "image/png")

        if route in ("/thumb", "/img"):
            if route == "/thumb":
                THUMBHITS[0] += 1
            if route == "/img" and q.get("dl"):
                with LOCK:
                    LOG.append({"method": "GET", "path": "/img", "query": q, "json": None, "bytes": 0})
            name = q.get("p", [""])[0].rsplit("/", 1)[-1]
            try:
                i = int(name[3:6])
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
        if u.path in ("/notes_for", "/notes_set"):
            items = [it.get("p", "") for it in (body or {}).get("items") or []]
            with LOCK:
                if u.path == "/notes_set":
                    for p in items:
                        s = NOTES.setdefault(p, set())
                        s.update(x.strip() for x in (body or {}).get("add") or [] if x.strip())
                        s.difference_update((body or {}).get("remove") or [])
                    LOG.append({"route": u.path, "items": items, "add": (body or {}).get("add"), "remove": (body or {}).get("remove")})
                    return self._send(200, {"ok": True, "changed": len(items), "skipped": 0})
                return self._send(200, {"notes": {p: sorted(NOTES[p]) for p in items if NOTES.get(p)}})
        if u.path in ("/gallery_move", "/gallery_move_undo"):
            # never touches files: records the call, answers like the live route
            with LOCK:
                LOG.append({"route": u.path, "body": body})
            if u.path == "/gallery_move_undo":
                return self._send(200, {"ok": True, "undone": 1, "failed": []})
            return self._send(200, {"ok": True, "moved": len((body or {}).get("items") or []), "folder": "mock",
                                    "failed": [], "undo": "tok1"})
        if u.path == "/thumbs":
            # batch thumbs: per path a 4-byte big-endian length, then that PNG (same as the live server)
            out = bytearray()
            if DELAY["thumbs"]:
                time.sleep(DELAY["thumbs"])
            THUMBHITS[0] += len((body or {}).get("p") or [])
            for p in (body or {}).get("p") or []:
                name = p.rsplit("/", 1)[-1]
                try:
                    i = int(name[3:6])
                except ValueError:
                    i = 0
                w, h = (180, 120) if i % 5 == 0 else (120, 180)
                img = png(w, h, (i % 36) / 36.0)
                if DELAY["thumbfail"] and zlib.crc32(p.encode()) % 12 == 0 and p not in THUMBFAILED:
                    THUMBFAILED.add(p)      # fails once, fine from then on
                    img = b""
                out += struct.pack(">I", len(img)) + img
            return self._send(200, bytes(out), "application/octet-stream")
        b = body if isinstance(body, dict) else {}
        resp = {"ok": True}
        with LOCK:
            LOG.append({"method": "POST", "path": u.path, "query": parse_qs(u.query), "json": body, "bytes": len(raw)})
            if u.path == "/rate":
                if b.get("value"):
                    STARS[b["path"]] = b["value"]
                else:
                    STARS.pop(b.get("path"), None)
            elif u.path == "/fav":
                kind = b.get("kind", "images")
                if b.get("on"):
                    FAVS.setdefault(kind, {})[b["key"]] = True
                else:
                    FAVS.setdefault(kind, {}).pop(b.get("key"), None)
            elif u.path == "/label":
                p = b.get("path", "")
                row = next((r for rs in list(V45.values()) + list(V3.values()) for r in rs if r["p"] == p), None)
                cur = list(LABEL_EDITS.get(p, row["labels"] if row else []))
                if b.get("op") == "remove":
                    cur = [x for x in cur if x != b.get("label")]
                elif b.get("label") not in cur:
                    cur.append(b.get("label"))
                LABEL_EDITS[p] = cur
                resp = {"ok": True, "queued": True, "labels": cur}
            elif u.path == "/prompt_edit":
                if b.get("remove"):
                    PEDITS.pop(b.get("p"), None)
                else:
                    PEDITS[b.get("p")] = {"base": b.get("base"), "boxes": b.get("boxes"), "neg": b.get("neg")}
                resp = {"ok": True}
            elif u.path == "/grid_pins":
                cur = PINS.setdefault(b.get("view"), [])
                for it in b.get("items") or []:
                    if b.get("on") and it["p"] not in cur:
                        cur.append(it["p"])
                    elif not b.get("on") and it["p"] in cur:
                        cur.remove(it["p"])
                resp = {"ok": True, "changed": 1}
            elif u.path == "/label_batch":
                # #84 tests: labels change in memory only (no files, no DOpus)
                changes, results = [], {}
                for p in b.get("paths") or []:
                    row = next((r for rs in list(V45.values()) + list(V3.values()) for r in rs if r["p"] == p), None)
                    xr = next((r for r in XALB if r["p"] == p), None)
                    base = row["labels"] if row else (xr["real"] if xr else [])
                    cur = list(LABEL_EDITS.get(p, base))
                    for l in b.get("labels") or []:
                        if b.get("op") == "remove" and l in cur:
                            cur.remove(l); changes.append([p, l])
                        elif b.get("op") != "remove" and l not in cur:
                            cur.append(l); changes.append([p, l])
                    LABEL_EDITS[p] = cur
                    results[p] = True
                resp = {"ok": True, "results": results, "changes": changes, "reasons": {}}
                if DELAY["fail502"] > 0:
                    # #87: DOpus applied it but the reply never made it (the "stuck" retries)
                    DELAY["fail502"] -= 1
                    return self._send(502, {"ok": False, "err": "mock: reply lost"})
            elif u.path == "/imglabels_batch":
                out = {}
                for p in b.get("paths") or []:
                    row = next((r for rs in V45.values() for r in rs if r["p"] == p), None)
                    if not row:
                        row = next((r for rs in V3.values() for r in rs if r["p"] == p), None)
                    xr = next((r for r in XALB if r["p"] == p), None)
                    out[p] = LABEL_EDITS.get(p, row["labels"] if row else (xr["real"] if xr else []))
                resp = {"ok": True, "labels": out}
            elif u.path == "/label_combos":
                COMBOS.clear()
                COMBOS.update(body if isinstance(body, dict) else {"groups": [], "combos": []})
            elif u.path in ("/quicktag_append", "/quicktag_remove"):
                s = QUICK.setdefault(b.get("path", ""), set())
                (s.add if u.path.endswith("append") else s.discard)(b.get("list", ""))
            elif u.path in ("/poselist_add", "/poselist_remove"):
                s = POSELISTS.setdefault(b.get("path", ""), set())
                (s.add if u.path.endswith("add") else s.discard)(b.get("pose", ""))
            elif u.path == "/appdata":
                APPDATA[(b.get("app", ""), b.get("kind", ""))] = {"updatedAt": b.get("updatedAt", 0), "data": b.get("data")}
                resp = {"ok": True, "updatedAt": b.get("updatedAt", 0)}
            elif u.path == "/regen":
                resp = {"ok": True, "queued": len([x for x in LOG if x["path"] == "/regen"])}
            elif u.path == "/chargen":
                cmd = b.get("cmd", "")
                if cmd == "status":
                    resp = {"ok": True, "running": False, "chars": ["ceres fauna"], "queue": 0,
                            "log": ["[control] listening on 127.0.0.1:8766"]}
                elif cmd == "serieslist":
                    resp = {"ok": True, "series": ["genshin impact", "one piece"]}
                elif cmd == "charsuggest":
                    resp = {"ok": True, "matches": ["yae miko", "yaegashi nan"]}
                elif cmd == "addchar":
                    value = (b.get("args") or {}).get("value", "")
                    resp = {"ok": True, "chars": [c.strip() for c in value.split(",") if c.strip()]}
                elif cmd == "charref":
                    resp = {"ok": True, "char": "yae miko", "count": 1}
                elif cmd == "set":
                    # #90 Generate > Count: like the char gen, an empty value only reads
                    a = b.get("args") or {}
                    n, v = a.get("name", ""), str(a.get("value", ""))
                    if v.strip():
                        COUNT_SET[n] = ("" if v.lower() in ("off", "none", "clear") else v) if n in ("chainmix", "chainfinalmix", "chainvibe") else float(v)
                    resp = {"ok": True, **{k: (int(x) if k in ("rep2img", "repi2i") and isinstance(x, float) else x)
                                            for k, x in COUNT_SET.items()}}
                else:
                    resp = {"ok": True, "cmd": cmd, "args": b.get("args") or {}}
        return self._send(200, resp)


COUNT_SET = {"rep2img": 1, "repi2i": 1, "chainstrength": 0.0, "chainmix": "", "chainfinalmix": "",
             "chainfinalstrength": 0.0, "chainvibe": ""}


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    print("mock gallery on", PORT, flush=True)
    srv.serve_forever()
