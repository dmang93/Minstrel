"""Turn WoW music file names into tidy titles that keep Blizzard's own wording.

Only the technical parts are changed:
  - the "mus_c_" / "mus_c60_" prefix, patch numbers, trailing file IDs and ".mp3" go
  - underscores become spaces, words get capitals
  - lore names get their proper spelling (Ahn'Qiraj, Kel'Thuzad, Mourning's Rest)

  mus_c_orgrimmar_2_zone.mp3        -> "Orgrimmar 2 Zone"
  mus_c_night_barren_dry_1.mp3      -> "Night Barren Dry 1"
  mus_c60_farholde_keep_b.mp3       -> "Farholde Keep B"
  naxxramasfrostwyrm3.mp3           -> "Naxxramas Frostwyrm 3"
"""
import re

# Spelling of names, and obvious typos in the file names.
FIX = {
    "ahnqiraj": "Ahn'Qiraj", "zulgurub": "Zul'Gurub", "zulaman": "Zul'Aman",
    "kelthuzad": "Kel'Thuzad", "pvp": "PvP",
    "darnasssus": "Darnassus", "gnomeragon": "Gnomeregan", "terrokar": "Terokkar",
    "mournings": "Mourning's", "malornes": "Malorne's", "twilights": "Twilight's",
    "zalazanes": "Zalazane's", "wheelers": "Wheeler's", "weavers": "Weaver's",
    "gu": "GU",
    # Place names as the game spells them, and zones' full names (owner's request:
    # titles accurate to the zone where the zone is unambiguous).
    "bolderok": "Bolder'ok", "daegun": "Dae'gun", "rogmar": "Rog'mar", "shendar": "Shen'dar",
    "tinkertown": "Tinker Town", "warrior": "Warrior's",
    "stranglethorn": "Stranglethorn Vale", "hyjal": "Mount Hyjal", "sholazar": "Sholazar Basin",
}
# Deliberately NOT changed: "barren dry" is Blizzard's name for a dry-land music style used
# in many zones (Desolace, Badlands, Blasted Lands, Stonetalon...), not The Barrens.
SMALL = {"of", "the", "and", "in", "on"}
NAXX = ["abomination", "frostwyrm", "kelthuzad", "plague", "spider", "boss", "wing"]


def clean_title(raw):
    s = raw.lower().strip()
    s = re.sub(r"\.(mp3|ogg|wav)$", "", s)
    s = s.replace("_", " ").replace("-", " ")
    s = re.sub(r"\(\s*([a-z]+)\s*\)", r"(\1)", s)          # keep "(glenn)" as is
    s = re.sub(r"^1\s+\d+\s+\d+\s+", "", s)                  # "1.15.7 - " patch prefix
    s = re.sub(r"^1\.\d+\.\d+\s+", "", s)
    s = re.sub(r"\s\d{5,}$", "", s)                          # trailing file IDs
    s = re.sub(r"^mus\s+c60\s+", "", s)
    s = re.sub(r"^mus\s+c\s+", "", s)
    s = re.sub(r"^mus\s+", "", s)
    # naxxramasabominationboss1 -> naxxramas abomination boss 1
    if s.startswith("naxxramas") and " " not in s:
        rest = s[len("naxxramas"):]
        for w in NAXX:
            rest = rest.replace(w, " " + w + " ")
        s = "naxxramas " + rest
    s = re.sub(r"([a-z])(\d)", r"\1 \2", s)                  # orgrimmar02 -> orgrimmar 02

    out = []
    for i, w in enumerate(s.split()):
        if w.startswith("(") and w.endswith(")"):
            out.append("(" + w[1:-1].capitalize() + ")")
        elif w in FIX:
            out.append(FIX[w])
        elif i > 0 and w in SMALL:
            out.append(w)
        elif re.fullmatch(r"\d+[a-z]", w) or re.fullmatch(r"[a-z]", w):
            out.append(w.upper())                            # 1a -> 1A, b -> B
        else:
            out.append(w.capitalize())
    return " ".join(out).strip() or raw


# ---------------------------------------------------------------------------
# Display titles: "Day Forest 1" -> "Forest · I". Same names, tidier look
# (owner's choice, Dec 5). Only presentation changes:
#   - "Day " / "Night " in front goes (the list's Day/Night headings say it)
#   - filler words from the file names go: Walking, Walk, General, Zone, Moment
#   - the track number or letter becomes a Roman numeral after a dot
#     (1 -> I, B -> II, 1A -> Ia), and an intro becomes "· Intro"
#   - a set with a single track loses its "I"
# Two different files that would end up with the same title keep apart with
# "(Classic)" on the one with the old-style file name (as Darkmoon Faire does).
# ---------------------------------------------------------------------------
ROMAN = ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X",
         "XI", "XII", "XIII", "XIV", "XV", "XVI", "XVII", "XVIII", "XIX", "XX"]
DOT = "·"
DISPLAY_FIX = {"Amb": "Ambient", "Hyjalextwalk": "Mount Hyjal Exterior", "Darkmoonfaire": "Darkmoon Faire"}
DISPLAY_SPECIAL = {"Magic 1 Moment": "Magic", "Magic 1 Zone 1": f"Magic {DOT} I", "Magic 1 Zone 2": f"Magic {DOT} II"}
FILLER = {"Walking", "Walk", "General", "Zone", "Moment"}


def _display_parts(title):
    """(base, index text or None, index is I, tail) for one title."""
    if title in DISPLAY_SPECIAL:
        return DISPLAY_SPECIAL[title], None, False, ""
    s = re.sub(r"^(Day|Night) ", "", title)
    s = re.sub(r" Walk (Day|Night) (\d+)$", r" \2", s)          # Sholazar Basin Walk Day 4
    tail = ""
    m = re.search(r"( \([^)]*\))$", s)                           # "(Glenn)"
    if m:
        tail, s = m.group(1), s[:m.start()]
    words = [DISPLAY_FIX.get(w, w) for w in s.split() if w not in FILLER]
    s = " ".join(words)
    m = re.fullmatch(r"(.+?) (\d+)([A-Z]?)", s)
    if m and 0 < int(m.group(2)) < len(ROMAN):
        n = int(m.group(2))
        return m.group(1), ROMAN[n] + m.group(3).lower(), n == 1 and not m.group(3), tail
    m = re.fullmatch(r"(.+?) ([A-J])", s)
    if m:
        n = ord(m.group(2)) - ord("A") + 1
        return m.group(1), ROMAN[n], n == 1, tail
    m = re.fullmatch(r"(.+?) Intro", s)
    if m:
        return m.group(1), "Intro", False, tail
    return s, None, False, tail


def display_titles(names, files):
    """{fileID: title} -> {fileID: display title}. files: {fileID: file name}."""
    parts = {fid: _display_parts(t) for fid, t in names.items()}
    # How many numbered tracks each set has (a lone "Swamp 1" is just "Swamp").
    count = {}
    for base, idx, _, _ in parts.values():
        if idx and idx != "Intro":
            count[base] = count.get(base, 0) + 1
    out = {}
    for fid, (base, idx, is_one, tail) in parts.items():
        if idx and not (is_one and count.get(base, 0) == 1):
            out[fid] = f"{base} {DOT} {idx}{tail}"
        else:
            out[fid] = base + tail
    # Keep different files apart: same display title and same time of day.
    def tod(fid):
        n = "_" + files.get(fid, "").lower()
        return "night" if "_night_" in n else "day" if "_day_" in n else ""
    groups = {}
    for fid, t in out.items():
        groups.setdefault((t, tod(fid)), []).append(fid)
    for (t, _), fids in groups.items():
        if len(fids) > 1:
            for fid in fids:
                if not files.get(fid, "").lower().startswith("mus_"):
                    out[fid] = t + " (Classic)"
    return out
