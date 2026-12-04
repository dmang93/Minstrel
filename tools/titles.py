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
