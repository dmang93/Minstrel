#!/usr/bin/env python3
"""
Build Minstrel/Data.lua from WoW client tables exported as CSV.

You need these tables from the WoW Forever client, exported to CSV
(wago.tools-style headers, or the output of a DB2-to-CSV extractor):

  AreaTable.csv          ID, AreaName_lang, ParentAreaID, ZoneMusic, IntroSound
  ZoneMusic.csv          ID, Sounds_0 (day SoundKit), Sounds_1 (night SoundKit)
  SoundKitEntry.csv      SoundKitID, FileDataID
  ZoneIntroMusicTable.csv (optional)  ID, SoundID
  WMOAreaTable.csv       (optional)  AreaName_lang, AreaTableID, ZoneMusic, IntroSound
  listfile.csv           (optional)  "fileID;path" per line, for readable track names

Usage:
  python3 build_data.py <folder with the CSVs> [-o ../Data.lua]

Column names differ a little between exporters, so each column is looked up
from a list of common spellings. If one isn't found, the script says which.
"""
import argparse
import csv
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from titles import clean_title, display_titles  # noqa: E402

# Developer/test areas that shouldn't show up when browsing.
JUNK = re.compile(r"(unused|programmer|prototype|delete me|designer|\btest|\bdev\b|\bcopy\b|qa |^\d+\.\d+)", re.I)

COLS = {
    "id": ["ID", "Id", "id"],
    "name": ["AreaName_lang", "AreaName", "Name_lang", "ZoneName"],
    "parent": ["ParentAreaID", "ParentAreaId", "Parent"],
    "zonemusic": ["ZoneMusic", "ZoneMusicID"],
    "intro": ["IntroSound", "IntroSoundID"],
    "day": ["Sounds_0", "Sounds[0]", "Sounds0", "Sound_0"],
    "night": ["Sounds_1", "Sounds[1]", "Sounds1", "Sound_1"],
    "kit": ["SoundKitID", "SoundKitId", "SoundEntriesID"],
    "file": ["FileDataID", "FileDataId", "FileID"],
    "soundid": ["SoundID", "SoundKitID", "SoundId"],
    "areatableid": ["AreaTableID", "AreaTableId"],
}


def read_csv(path, required=True):
    if not os.path.exists(path):
        if required:
            sys.exit(f"Missing required file: {path}")
        return None
    with open(path, newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def col(rows, key, table):
    if not rows:
        return None
    for c in COLS[key]:
        if c in rows[0]:
            return c
    sys.exit(f"{table}: no column for '{key}'. Tried {COLS[key]}. Found: {list(rows[0].keys())}")


def num(v):
    try:
        return int(float(v))
    except (TypeError, ValueError):
        return 0


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def pretty_name(path):
    base = os.path.splitext(os.path.basename(path))[0]
    base = base.replace("_", " ").replace("-", " ")
    return re.sub(r"\s+", " ", base).strip()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("-o", "--out", default=os.path.join(os.path.dirname(__file__), "..", "Data.lua"))
    a = ap.parse_args()
    d = a.folder

    area = read_csv(os.path.join(d, "AreaTable.csv"))
    zmusic = read_csv(os.path.join(d, "ZoneMusic.csv"))
    kitentry = read_csv(os.path.join(d, "SoundKitEntry.csv"))
    intro = read_csv(os.path.join(d, "ZoneIntroMusicTable.csv"), required=False)
    wmo = read_csv(os.path.join(d, "WMOAreaTable.csv"), required=False)
    listfile = os.path.join(d, "listfile.csv")

    # SoundKit -> [fileIDs]
    kc, fc = col(kitentry, "kit", "SoundKitEntry"), col(kitentry, "file", "SoundKitEntry")
    kits = {}
    for r in kitentry:
        k, f = num(r[kc]), num(r[fc])
        if k and f and f not in kits.setdefault(k, []):
            kits[k].append(f)

    # ZoneMusic -> (dayKit, nightKit)
    ic, dc, nc = col(zmusic, "id", "ZoneMusic"), col(zmusic, "day", "ZoneMusic"), col(zmusic, "night", "ZoneMusic")
    zm = {num(r[ic]): (num(r[dc]), num(r[nc])) for r in zmusic}

    # ZoneIntroMusicTable -> kit
    intros = {}
    if intro:
        iic, isc = col(intro, "id", "ZoneIntroMusicTable"), col(intro, "soundid", "ZoneIntroMusicTable")
        intros = {num(r[iic]): num(r[isc]) for r in intro}

    def music_for(zm_id, intro_id):
        day = night = intro_files = []
        if zm_id in zm:
            dk, nk = zm[zm_id]
            day, night = kits.get(dk, []), kits.get(nk, [])
        if intro_id in intros:
            intro_files = kits.get(intros[intro_id], [])
        if not (day or night or intro_files):
            return None
        return {"day": day, "night": night, "intro": intro_files}

    # AreaTable
    aid, an, ap_, azm = (col(area, k, "AreaTable") for k in ("id", "name", "parent", "zonemusic"))
    aint = None
    for c in COLS["intro"]:
        if c in area[0]:
            aint = c
    areas = {}
    for r in area:
        areas[num(r[aid])] = {
            "name": r[an].strip(),
            "parent": num(r[ap_]),
            "zm": num(r[azm]),
            "intro": num(r[aint]) if aint else 0,
            "map": num(r["ContinentID"]) if "ContinentID" in r else 0,
        }

    def top_zone(i):
        seen = set()
        while i in areas and areas[i]["parent"] and i not in seen:
            seen.add(i)
            i = areas[i]["parent"]
        return i

    def own_music(i):
        a_ = areas[i]
        return music_for(a_["zm"], a_["intro"])

    def effective_music(i):
        seen = set()
        while i in areas and i not in seen:
            seen.add(i)
            m = own_music(i)
            if m:
                return m
            i = areas[i]["parent"]
        return None

    # Two kinds of source for each name:
    #   outside: from AreaTable (the open-air area)
    #   inside:  from WMOAreaTable (inside a cave or building with that name)
    # When both exist with different music, both are kept and shown as
    # "Outside" and "Inside", instead of being mixed into one list.
    outside = {}  # (zone, sub) -> music
    inside = {}   # (zone, sub) -> music (combined across rooms with the same name)
    stats = {"merged": 0}

    def union(old, m):
        return {k: old[k] + [f for f in m[k] if f not in old[k]] for k in old}

    # Entries that aren't confirmed: (zone, subzone) -> reason. Shown with "(beta)"
    # in the addon as "beta" until the owner or testers confirm them by ear.
    beta = {}

    def put_outside(zone_name, sub_name, m):
        if zone_name and m and (zone_name, sub_name) not in outside:
            outside[(zone_name, sub_name)] = m  # first wins (duplicate zone copies on other maps)

    def put_inside(zone_name, sub_name, m):
        if not zone_name or not m:
            return
        key = (zone_name, sub_name)
        if key in inside and inside[key] != m:
            stats["merged"] += 1
            inside[key] = union(inside[key], m)  # rooms with one name but different music
        else:
            inside.setdefault(key, m)

    area_eff = {}  # (zone, sub) -> music for every named subzone, even if same as zone

    # Zones first, then subzones that differ from their zone.
    for i, a_ in areas.items():
        if a_["parent"] == 0:
            put_outside(a_["name"], "", own_music(i))
    for i, a_ in areas.items():
        if a_["parent"] == 0:
            continue
        tz = top_zone(i)
        if tz not in areas:
            continue
        m = effective_music(i)
        if m:
            area_eff.setdefault((areas[tz]["name"], a_["name"]), m)
        if m and m != effective_music(tz):
            put_outside(areas[tz]["name"], a_["name"], m)

    building_music = {}  # zone -> {music key: (count, music)} for zones with no area music
    rooms = {}  # room name -> music, for buildings whose area isn't in AreaTable

    # Caves/buildings (WMO areas).
    if wmo:
        wn, wa, wz = col(wmo, "name", "WMOAreaTable"), col(wmo, "areatableid", "WMOAreaTable"), col(wmo, "zonemusic", "WMOAreaTable")
        wi = next((c for c in COLS["intro"] if c in wmo[0]), None)
        wid = next((c for c in ("WMOID", "WmoID") if c in wmo[0]), None)
        wns = next((c for c in ("NameSetID", "NameSetId") if c in wmo[0]), None)
        wg = next((c for c in ("WMOGroupID", "WmoGroupID") if c in wmo[0]), None)

        # Each building (WMO) has a root row (WMOGroupID -1). Its music is used by
        # every part of the building that has no music of its own; e.g. the whole
        # Orgrimmar city model plays Zone-Orgrimmar, not the area's Barrens music.
        roots = {}
        if wid and wg:
            for r in wmo:
                if num(r[wg]) == -1:
                    roots[(r[wid], r[wns] if wns else "0")] = r

        def root_of(r):
            if not (wid and wg):
                return None
            return roots.get((r[wid], r[wns] if wns else "0")) or roots.get((r[wid], "0"))

        for r in wmo:
            name, at = r[wn].strip(), num(r[wa])
            m = music_for(num(r[wz]), num(r[wi]) if wi else 0)
            root = root_of(r)
            from_root = False
            if not m and root is not None:
                m = music_for(num(root[wz]), num(root[wi]) if wi else 0)
                from_root = bool(m)
            if not at and root is not None:
                at = num(root[wa])
            if at not in areas:
                # Rooms of Forever's new dungeons: their area is missing from the
                # AreaTable export, so keep them by room name (looked up by name in game).
                if at and name and m:
                    rooms[name] = union(rooms[name], m) if name in rooms else m
                continue
            tz = top_zone(at)
            if tz not in areas:
                continue
            zname = areas[tz]["name"]
            from_subzone = False
            if not m and at != tz:
                # No building music: the room plays the music of the subzone it
                # belongs to (e.g. the Library inside Farholde Keep). Assumed, not shown
                # by the data, so it's beta.
                sm = effective_music(at)
                if sm and sm != effective_music(tz):
                    m = sm
                    from_subzone = True
            if m and (from_root or num(r[wz])) and not own_music(tz):
                key = repr(m)
                c, _ = building_music.setdefault(zname, {}).get(key, (0, m))
                building_music[zname][key] = (c + 1, m)
            if name and m:
                put_inside(zname, name, m)
                if from_subzone:
                    beta.setdefault((zname, name), "uses the music of its area")

    # Zones with no music of their own (Ironforge, Undercity): picking the most
    # common building music as the whole zone's music is a guess, so it's off
    # (owner's rule: only show what's sure). Their rooms still show their own music.
    ZONE_FROM_BUILDINGS = True   # on, but marked beta (a guess)
    for zname, opts in (building_music.items() if ZONE_FROM_BUILDINGS else []):
        if (zname, "") not in outside:
            best = max(opts.values(), key=lambda t: t[0])[1]
            intro_m = None
            for i, a_ in areas.items():
                if a_["parent"] == 0 and a_["name"] == zname:
                    intro_m = own_music(i)
                    break
            beta[(zname, "")] = "city music from the city's own buildings"
            m = dict(best)
            if intro_m and intro_m.get("intro"):
                m["intro"] = intro_m["intro"]
            if not m.get("intro"):
                intros_seen = [tuple(v["intro"]) for (zn, _), v in inside.items() if zn == zname and v.get("intro")]
                if intros_seen:
                    m["intro"] = list(max(set(intros_seen), key=intros_seen.count))
            outside[(zname, "")] = m

    # Dungeons and raids whose music sits on a building that isn't linked to
    # their area (AreaTableID 0, or linked to the outdoor entrance instead).
    # Match the building by name: the dungeon's own name, with or without "The",
    # or a known alternative name.
    ALIASES = {
        "The Stockade": ["Stormwind Stockade"],
        "Sunken Temple": ["The Temple of Atal'Hakkar"],
        "Molten Core": ["The Molten Core"],
        "Temple of Ahn'Qiraj": ["Ahn'Qiraj"],
    }

    def norm(n):
        n = n.lower().strip()
        return n[4:] if n.startswith("the ") else n

    # Off until confirmed by playtesting: these are inferred, not linked in the data.
    MATCH_BY_NAME = True   # on, but marked beta (inferred)
    if wmo and MATCH_BY_NAME:
        by_name = {}
        for r in wmo:
            nm = r[wn].strip()
            if not nm:
                continue
            m = music_for(num(r[wz]), num(r[wi]) if wi else 0)
            if not m:
                root = root_of(r)
                if root is not None:
                    m = music_for(num(root[wz]), num(root[wi]) if wi else 0)
            if m:
                by_name.setdefault(norm(nm), []).append(m)
        for i, a_ in areas.items():
            zname = a_["name"]
            if a_["parent"] != 0 or (zname, "") in outside or not zname:
                continue
            found = []
            for n in [zname] + ALIASES.get(zname, []):
                found += by_name.get(norm(n), [])
            if not found:
                continue
            # The music most of the building uses; keep the area's intro if it has one.
            best = max(found, key=lambda m: sum(1 for x in found if x == m))
            m = dict(best)
            own = own_music(i)
            if own and own.get("intro"):
                m["intro"] = own["intro"]
            outside[(zname, "")] = m
            beta[(zname, "")] = "music from the building of the same name"
            stats["dungeons"] = stats.get("dungeons", 0) + 1

    # Places whose music isn't in the data but was identified by ear in game.
    # Value: the ZoneMusic set name to use.
    MANUAL = {
        # Building points to ZoneMusic 1373, missing from Forever's table. The owner
        # heard Burning Steppes-style music there (2026-12-03): Zone-Volcanic.
        "Ragefire Chasm": "Zone-Volcanic",
    }
    zm_by_name = {}
    for r in zmusic:
        zm_by_name.setdefault(r.get("SetName", "").strip(), num(r[ic]))
    for zname, setname in MANUAL.items():
        if (zname, "") in outside or setname not in zm_by_name:
            continue
        m = music_for(zm_by_name[setname], 0)
        if m:
            outside[(zname, "")] = m
            stats["manual"] = stats.get("manual", 0) + 1

    # Rooms of old dungeons whose building has no area link (AreaTableID 0), so
    # the steps above miss them. (zone, room) -> ZoneMusic set name. The room
    # "Dungeon" is used by the addon anywhere inside the instance that has no
    # entry of its own (the cave entrance outside keeps the zone's "" entry).
    MANUAL_ROOMS = {
        # Wailing Caverns instance building (WMO 1143): Zone-Desert, and
        # Dreamer's Rock (Naralex) has its own piece. Outside cave is Cursed Land
        # (confirmed by ear 2026-12-04: same as Alterac Valley).
        ("Wailing Caverns", "Dungeon"): "Zone-Desert",
        ("Wailing Caverns", "Dreamer's Rock"): "Moment-WarriorTerrace",
        # Shadowfang Keep: the castle seen in Silverpine (WMO 650, area 236) is
        # Evil Forest (the zone's "" entry); the instance building (WMO 689) is
        # Zone-Mystery overall.
        ("Shadowfang Keep", "Dungeon"): "Zone-Mystery",
    }
    for (zname, sname), setname in MANUAL_ROOMS.items():
        if setname not in zm_by_name:
            continue
        m = music_for(zm_by_name[setname], 0)
        if m:
            outside[(zname, sname)] = m
            stats["manual"] = stats.get("manual", 0) + 1

    # Event music that no area links to: (zone, room) -> file IDs. Darkmoon
    # Faire: the game's Darkmoon_Faire_Music set (ZoneMusic 244) holds only
    # darkmoonfaire_2; mus_c60_darkmoon_faire is Forever's own Faire track. Both
    # are exported from the Forever client. (darkmoonfaire_1/3/4 are in the
    # community listfile but not in any Forever sound kit, so left out.)
    # Its own zone in the list. Walking into a subzone with this name switches
    # the player to this zone (owner's choice), instead of treating it as a
    # subzone of the zone hosting the Faire. Written out as "promote".
    MANUAL_FILES = {
        ("Darkmoon Faire", ""): [8181339, 53257],
        # Shadowfang Keep's battle rooms: about 20 unnamed parts of the instance
        # building (WMO 689 groups) use Moment-Battle01/02/04, including the
        # courtyard, and Commander Springvale's room = Battle 2 (both confirmed
        # by ear 2026-12-04). The game gives these rooms no
        # name, so the addon can't detect them: listed for picking by hand.
        ("Shadowfang Keep", "Battle rooms"): [8180899, 8180901, 8180905],
    }
    for (zname, sname), ids in MANUAL_FILES.items():
        m = {"day": list(ids), "night": list(ids), "intro": []}
        outside[(zname, sname)] = m
        stats["manual"] = stats.get("manual", 0) + 1

    # Entries replaced by the ones above. Shadowfang Keep's "Shadowfang Keep"
    # subzone (the instance's Mystery) is now its "Dungeon" entry; left in, it
    # would also match the castle outside, whose room name is the same.
    for key in (("Shadowfang Keep", "Shadowfang Keep"),):
        outside.pop(key, None)
        inside.pop(key, None)

    # Combine into the final table.
    zones = {}
    split = 0
    for (zname, sname), m in outside.items():
        zones.setdefault(zname, {})[sname] = dict(m)
    for (zname, sname), m in inside.items():
        z = zones.setdefault(zname, {})
        if sname in z:
            if z[sname] != m and (z[sname]["day"] or z[sname]["night"]) and sname != "":
                z[sname]["inside"] = m
                split += 1
            elif sname == "":
                pass
        else:
            base = z.get("")
            if base is None or base["day"] != m["day"] or base["night"] != m["night"]:
                out_m = area_eff.get((zname, sname))
                if out_m and (out_m["day"] != m["day"] or out_m["night"] != m["night"]):
                    # An open-air subzone and a cave/building share this name.
                    z[sname] = dict(out_m)
                    z[sname]["inside"] = m
                    split += 1
                else:
                    z[sname] = dict(m)

    # Track names
    # Dungeons left out until the owner confirms them by ear: their newer building
    # points to a music set missing from Forever's table, so the game may play
    # something else (as in Ragefire Chasm). Only the dungeon itself is removed;
    # the outdoor entrance areas (subzones of other zones) keep their music.
    PENDING_PLAYTEST = {"The Stockade", "Gnomeregan", "Zul'Gurub"}
    for zname in PENDING_PLAYTEST:
        for sname in zones.get(zname, {}):
            beta.setdefault((zname, sname), "music from the original game data")

    # Drop developer/test areas.
    for zname in list(zones):
        if JUNK.search(zname):
            del zones[zname]
            continue
        for sname in list(zones[zname]):
            if sname and JUNK.search(sname):
                del zones[zname][sname]

    # Content not in Forever (owner's call): leave the zone out, and drop its own
    # music files from every other place that lists them (e.g. New Avalon in
    # Eastern Plaguelands keeps only its Mystery tracks).
    OMIT_ZONES = {"Scarlet Enclave"}
    OMIT_FILE = re.compile(r"scarlet enclave", re.I)
    omit_ids = set()
    if os.path.exists(listfile):
        with open(listfile, encoding="utf-8", errors="replace") as f:
            for line in f:
                fid, _, path = line.partition(";")
                if fid.strip().isdigit() and OMIT_FILE.search(path):
                    omit_ids.add(int(fid))
    for zname in OMIT_ZONES:
        zones.pop(zname, None)
    def strip_omitted(m):
        for k in ("day", "night", "intro"):
            if m.get(k):
                m[k] = [f for f in m[k] if f not in omit_ids]
        if "inside" in m:
            for k in ("day", "night"):
                m["inside"][k] = [f for f in m["inside"][k] if f not in omit_ids]
    for z in zones.values():
        for m in z.values():
            strip_omitted(m)
    for m in rooms.values():
        strip_omitted(m)

    # Dalaran hub (owner, Dec 4): the game files put Dalaran's shops, inns and
    # districts under Alterac Mountains (47 of its 55 subzones). Every Alterac
    # subzone whose music is all Dalaran music (file names with "dalaran") moves
    # to its own zone "Dalaran"; its "Dalaran" subzone becomes the zone's main
    # music. City of Dalaran stays as it is. The addon redirects these subzones
    # (DATA.redirect) so standing in them still finds Dalaran.
    SPLIT_OUT = {"Alterac Mountains": "Dalaran"}
    paths = {}
    if os.path.exists(listfile):
        with open(listfile, encoding="utf-8", errors="replace") as f:
            for line in f:
                fid, _, path = line.partition(";")
                if fid.strip().isdigit() and "dalaran" in path.lower():
                    paths[int(fid)] = path.strip()
    redirect = {}
    for src, dst in SPLIT_OUT.items():
        z = zones.get(src, {})
        moved = {}
        for sname in list(z):
            if not sname:
                continue
            m = z[sname]
            ids = list(m.get("day") or []) + list(m.get("night") or []) + list(m.get("intro") or [])
            if "inside" in m:
                ids += list(m["inside"].get("day") or []) + list(m["inside"].get("night") or [])
            if ids and all(i in paths for i in ids):
                moved[sname] = z.pop(sname)
        if not moved:
            continue
        main = moved.pop(dst, None)
        if main and "inside" in main and main["inside"].get("day") == main.get("day"):
            del main["inside"]
        new = zones.setdefault(dst, {})
        if main:
            new[""] = main
        for sname, m in moved.items():
            if "inside" in m and m["inside"].get("day") == m.get("day") and m["inside"].get("night") == m.get("night"):
                del m["inside"]             # inside plays the same music: nothing to split
            base = new.get("")
            if base and m.get("day") == base.get("day") and m.get("night") == base.get("night") and not m.get("inside"):
                if m.get("intro") and not base.get("intro"):
                    new[sname] = m          # only differs by its intro: keep
                continue                    # same music as Dalaran itself: no need to list it
            new[sname] = m
        redirect[src] = (dst, sorted(list(moved) + ([dst] if main else [])))
        for sname in list(new):
            beta.setdefault((dst, sname), beta.pop((src, sname), None)) if (src, sname) in beta else None

    # Same recording under two file IDs, or one a shorter cut of the other (checked
    # by full-quality waveform audit, Dec 2026). Where a place lists both, keep the better copy and drop the other.
    # {dropped: kept}
    SAME_RECORDING = {
        8181037: 53200,  # Orgrimmar 2 Zone (128 kbps) = Orgrimmar 02 Zone (160 kbps, fuller treble)
        8180989: 8180987,  # Tavern Horde 2 = Tavern Horde 1 minus its first 9 s (Horde 1 has it all)
    }
    def drop_dupes(lst):
        return [f for f in lst if not (f in SAME_RECORDING and SAME_RECORDING[f] in lst)]
    def dedupe(m):
        for k in ("day", "night", "intro"):
            if m.get(k):
                m[k] = drop_dupes(m[k])
        if "inside" in m:
            for k in ("day", "night"):
                m["inside"][k] = drop_dupes(m["inside"][k])
    for z in zones.values():
        for m in z.values():
            dedupe(m)
    for m in rooms.values():
        dedupe(m)

    def lists(m):
        for k in ("day", "night", "intro"):
            yield m.get(k) or []
        if "inside" in m:
            yield m["inside"]["day"]
            yield m["inside"]["night"]

    used = {f for z in zones.values() for m in z.values() for lst in lists(m) for f in lst}
    used |= {f for m in rooms.values() for lst in lists(m) for f in lst}
    paths = {}  # fileID -> full game path, e.g. sound/music/forever/mus_c_orgrimmar_2_zone.mp3
    if os.path.exists(listfile):
        with open(listfile, encoding="utf-8", errors="replace") as f:
            for line in f:
                fid, _, path = line.strip().partition(";")
                if fid.isdigit() and int(fid) in used:
                    paths[int(fid)] = path
    files = {fid: os.path.basename(p) for fid, p in paths.items()}       # exact file name
    readable = {fid: pretty_name(p) for fid, p in paths.items()}         # "mus c orgrimmar 2 zone"

    # Music made for Forever's new places: every mus_c60_* file plays only in
    # Forever-only zones (Riverglades, Zephras Isle, Mount Hyjal...). Nothing is
    # claimed about any other file.
    versions = {fid: "new" for fid in paths if os.path.basename(paths[fid]).lower().startswith("mus_c60_")}

    # Tidy titles in Blizzard's wording; number any that come out the same.
    names = {fid: clean_title(files[fid]) for fid in files}
    by_title = {}
    for fid in sorted(names):
        by_title.setdefault(names[fid], []).append(fid)
    for t, fids in by_title.items():
        if len(fids) < 2:
            continue
        ends_in_number = re.search(r" \d+[A-Z]?$", t) is not None
        for k, fid in enumerate(fids):
            names[fid] = f"{t} ({'ABCDEFGHIJ'[k]})" if ends_in_number and k < 10 else f"{t} {k + 1}"
    # Shown as "Forest · I" (no Day/Night in front; Roman numerals). See titles.py.
    names = display_titles(names, files)

    # Write Lua
    out = ["-- Generated by tools/build_data.py. Do not edit by hand.", "Minstrel_Data = {", "  zones = {"]
    # Day and night lists, written once when they're the same (most places): the
    # addon reads a missing night list as "same as day". A place with day music
    # and none at night writes night = {} so that stays exact.
    def day_night_lua(m):
        d, n = list(m.get("day") or []), list(m.get("night") or [])
        lst = lambda k, v: f"{k} = {{{', '.join(map(str, v))}}}"
        if d and d == n:
            return [lst("day", d)]
        parts = []
        if d:
            parts.append(lst("day", d))
        if n or d:
            parts.append(lst("night", n))
        return parts

    for zname in sorted(zones):
        out.append(f"    [{lua_str(zname)}] = {{")
        for sname in sorted(zones[zname]):
            m = zones[zname][sname]
            parts = day_night_lua(m) + ([f"intro = {{{', '.join(map(str, m['intro']))}}}"] if m.get("intro") else [])
            if "inside" in m:
                parts.append(f"inside = {{ {', '.join(day_night_lua(m['inside']))} }}")
            if (zname, sname) in beta:
                parts.append(f"beta = {lua_str(beta[(zname, sname)])}")
            out.append(f"      [{lua_str(sname)}] = {{ {', '.join(parts)} }},")
        out.append("    },")
    out.append("  },")
    INCLUDE_ROOMS = True   # on, but marked beta (room names not confirmed in game)
    out.append("  rooms = {  -- rooms of new Forever dungeons whose area isn't in the data; looked up by name")
    for rname in sorted(r for r in rooms if INCLUDE_ROOMS and not JUNK.search(r)):
        m = rooms[rname]
        parts = day_night_lua(m) + ([f"intro = {{{', '.join(map(str, m['intro']))}}}"] if m.get("intro") else [])
        parts.append('beta = "a room of a new Forever dungeon"')
        out.append(f"    [{lua_str(rname)}] = {{ {', '.join(parts)} }},")
    out.append("  },")
    # Dungeons, raids and battlegrounds: zones on a classic instance map (map ID
    # under 1000 other than 0 and 1, the two continents). The addon lists all of
    # a dungeon's music under its main entry. Forever's newer maps (2000+) can't
    # be told apart from open-world maps here; the addon learns those in game.
    # Open-world zones that share a name with an area on an instance map
    # (Westfall also names a part of the Deadmines' map).
    NOT_DUNGEONS = {"Westfall", "The Great Sea"}
    dungeons = set()
    for ar in areas.values():
        if ar["name"] in NOT_DUNGEONS:
            continue
        if ar["parent"] == 0 and ar["name"] in zones and 1 < ar["map"] < 1000:
            dungeons.add(ar["name"])
    # Subzones of a dungeon zone that are outside the instance (part of the
    # entrance), left out of the dungeon's combined list.
    ENTRANCE_SUBZONES = {"Wailing Caverns": ["Cavern of Mists"]}
    out.append("  entrance = {  -- subzones outside the instance (not in the dungeon's full list)")
    for zname, subs in sorted(ENTRANCE_SUBZONES.items()):
        out.append(f"    [{lua_str(zname)}] = {{{', '.join(lua_str(x) for x in subs)}}},")
    out.append("  },")
    out.append("  dungeons = {  -- zones on an instance map")
    for zname in sorted(dungeons):
        out.append(f"    [{lua_str(zname)}] = true,")
    out.append("  },")
    out.append("  redirect = {  -- subzones of one zone that belong to another (Dalaran in Alterac Mountains)")
    for src, (dst, subs) in sorted(redirect.items()):
        out.append(f"    [{lua_str(src)}] = {{ to = {lua_str(dst)}, subzones = {{")
        for sname in subs:
            out.append(f"      [{lua_str(sname)}] = true,")
        out.append("    } },")
    out.append("  },")
    out.append("  promote = {  -- subzones shown as their own zone when you walk in (events)")
    for zname, sname in sorted(MANUAL_FILES):
        if sname != "":
            continue
        out.append(f"    [{lua_str(zname)}] = true,")
    out.append("  },")
    out.append("  names = {  -- song-style titles")
    for fid in sorted(names):
        out.append(f"    [{fid}] = {lua_str(names[fid])},")
    out.append("  },")
    out.append("  files = {  -- exact game file names")
    for fid in sorted(files):
        out.append(f"    [{fid}] = {lua_str(files[fid])},")
    out.append("  },")
    out.append("  versions = {  -- new = music made for Forever's new places (mus_c60_ files)")
    ids = sorted(versions)
    for i in range(0, len(ids), 8):
        out.append("    " + " ".join(f'[{fid}] = "new",' for fid in ids[i:i + 8]))
    out.append("  },")
    # Track lengths in seconds, measured from the exported music files
    # (tools/track_lengths.csv, made by the Dec 2026 audio audit). Radio mode uses
    # them to move on when a song ends; tracks without a length just loop.
    lengths = {}
    lpath = os.path.join(os.path.dirname(os.path.abspath(__file__)), "track_lengths.csv")
    if os.path.exists(lpath):
        with open(lpath, encoding="utf-8") as f:
            for row in csv.DictReader(f):
                fid = int(row["fileID"])
                if fid in files:
                    lengths[fid] = float(row["seconds"])
    out.append("  lengths = {  -- seconds, measured from the game files")
    ids = sorted(lengths)
    for i in range(0, len(ids), 6):
        out.append("    " + " ".join(f"[{fid}] = {lengths[fid]:g}," for fid in ids[i:i + 6]))
    out.append("  },")
    out.append("}")

    with open(a.out, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")

    nsub = sum(len(z) for z in zones.values())
    print(f"Wrote {a.out}: {len(zones)} zones, {nsub} entries, {len(used)} tracks, {len(names)} named, {len(lengths)} with lengths.")
    if len(lengths) < len(files):
        print(f"  {len(files) - len(lengths)} tracks have no length (add them to tools/track_lengths.csv); Radio loops those.")
    if split:
        print(f"{split} places have separate Outside and Inside music.")
    print(f"{len(beta) + len(rooms)} entries marked (beta) until confirmed.")
    if stats.get("manual"):
        print(f"{stats['manual']} place(s) added by hand (identified by ear in game).")
    if stats.get("dungeons"):
        print(f"{stats['dungeons']} dungeons/raids got their music from a building with the same name.")
    if stats["merged"]:
        print(f"{stats['merged']} rooms share a name but have different music; their lists were combined.")
    if not names:
        print("No listfile.csv found (or no matches): tracks will show as 'File <id>'.")


if __name__ == "__main__":
    main()
