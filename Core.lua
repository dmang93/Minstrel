-- Minstrel: shows the music for your current zone/subzone, or any zone you
-- browse to. Samples play on the Master channel as a one-off sound, like
-- Leatrix Plus does. The only setting ever changed is the game's Music on/off
-- switch (muted while you listen; see "The game's in-game music" below).

local ADDON = ...
local DATA = Minstrel_Data or { zones = {}, names = {}, files = {}, versions = {}, rooms = {} }

-- Data.lua writes a place's track list once when day and night are the same
-- (most places); a missing night list means "same as day". Filled in once here
-- so the rest of the code can always read both.
do
  local function fill(e)
    if type(e) ~= "table" then return end
    if e.day and not e.night then e.night = e.day end
    if e.inside and e.inside.day and not e.inside.night then e.inside.night = e.inside.day end
  end
  for _, subs in pairs(DATA.zones) do
    for _, e in pairs(subs) do fill(e) end
  end
  for _, e in pairs(DATA.rooms or {}) do fill(e) end
end
DATA.rooms = DATA.rooms or {}
DATA.files = DATA.files or {}
DATA.versions = DATA.versions or {}
DATA.lengths = DATA.lengths or {}   -- seconds per track, for Radio mode and sample ends

local defaults = {
  shown = true,
  locked = false,
  loginHelp = true,   -- show the one-line message when a character logs in
  dev = false,        -- developer mode: extra commands and chat output for bug fixing
  musicOnByUs = false, -- Play switched Music on (it was off); switched back off when playback ends
  unmuteVolume = 0.8, -- Music volume to go back to when the speaker is clicked again
  titles = {},        -- the player's own track names (/minst rename), kept through updates
  dungeons = {},      -- zones seen to be inside an instance (Forever's newer dungeons)
  favorites = {},     -- starred tracks (file IDs, in the order they were added); account-wide
  dayStart = 6,       -- server hour day music starts (approximate)
  nightStart = 18,    -- server hour night music starts (approximate)
  point = { "CENTER", "UIParent", "CENTER", 0, 200 },
  minimapHide = false, -- hide the minimap button
  minimapAngle = 225,  -- where the minimap button sits on the minimap's edge (degrees)
}

local db
local currentFile        -- the single track playing (nil = none)
local WIDTH, HEIGHT = 300, 58  -- fixed window size (WoW UI units, not pixels)
local frame, dropdown, list, playButton, nextButton, hereButton, fileTip, muteButton, volumePanel
local selectedFile, selectedSection
local browseZone, browseSub     -- nil = follow the player

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- One green for everything Minstrel (window label, chat, help, markers), and
-- white for body text.
local GREEN = "|cff5dbf5d"
local LABEL_GREEN = GREEN
local WHITE = "|cffffffff"

local function Print(msg)
  print(GREEN .. "Minstrel:|r " .. WHITE .. msg .. "|r")
end


local function OnOff(v) return v and "on" or "off" end

local function ShowHelp()
  local lines = {
    "Minstrel - shows the music for wherever you are, and plays it.",
    "Play shuffles this area's music: a new song when one ends, new music when you move, until you press Stop. Next skips a song.",
    "Or open the track list and pick one track. Next then steps through the list.",
    "Songs play in place of the zone music, at your Music volume. Hover the speaker for the volume slider, click it to mute.",
    "Click the zone name to browse any zone's music. The return button brings you back to where you are.",
    "Hover a track to see its game file and file ID.",
    "Day and night use the server clock: day is " .. db.dayStart .. ":00 to " .. db.nightStart .. ":00. Shuffle plays day themes in the day and night themes at night.",
    "Commands:",
    "  /minst - show this help",
    "  /minst show - show or hide the window (now " .. (db.shown and "shown" or "hidden") .. ")",
    "  /minst lock - lock or unlock dragging the window (now " .. (db.locked and "locked" or "unlocked") .. ")",
    "  /minst reset - move the window back to the center of the screen",
    "  /minst minimap - show or hide the minimap button (now " .. OnOff(not db.minimapHide) .. ")",
    "  /minst day <start> <night> - set day/night hours, e.g. /minst day 6 18",
    "  /minst rename <fileID> <name> - give a track your own name (leave the name out to undo)",
    "  /minst loginhelp - the two tips in chat when you log in (now " .. OnOff(db.loginHelp) .. ")",
    "  /minst dev - developer mode, for bug fixing (now " .. OnOff(db.dev) .. ")",
    "  /minst settings - open the settings window (or click the cogwheel)",
  }
  if db.dev then
    lines[#lines + 1] = "Developer commands:"
    lines[#lines + 1] = "  /minst where - full report of location, music data and track, to copy into a bug report"
    lines[#lines + 1] = "  /minst play <fileID> - play any music file by its ID"
    lines[#lines + 1] = "  /minst stop - stop whatever Minstrel is playing"
    lines[#lines + 1] = "  /minst here - stop browsing and show where you are"
    lines[#lines + 1] = "  Area changes are printed in chat while developer mode is on."
  end
  -- Green for "Minstrel", headings and the commands; white for the rest.
  for i, line in ipairs(lines) do
    local indent, command, text = line:match("^(%s*)(/minst.-) %- (.*)$")
    if i == 1 then
      line = GREEN .. "Minstrel|r" .. WHITE .. line:gsub("^Minstrel", "") .. "|r"
    elseif command then
      line = indent .. GREEN .. command .. "|r" .. WHITE .. " - " .. text .. "|r"
    elseif line:match(":$") then
      line = GREEN .. line .. "|r"
    else
      line = WHITE .. line .. "|r"
    end
    DEFAULT_CHAT_FRAME:AddMessage(line)
  end
end

-- Your own titles in Titles.lua win over the built-in ones.
local function TrackName(fileID)
  local custom = (db and db.titles and db.titles[fileID]) or (Minstrel_Titles and Minstrel_Titles[fileID])
  return custom or DATA.names[fileID] or DATA.files[fileID] or ("File " .. fileID)
end

local function IsDay()
  local h = GetGameTime()
  if db.dayStart < db.nightStart then
    return h >= db.dayStart and h < db.nightStart
  end
  return h >= db.dayStart or h < db.nightStart
end

-- Name in a simple form for matching: "The Dor'Danil Barrow-Den" -> "dordanilbarrowden".
local function Simple(name)
  return (name:lower():gsub("^the ", ""):gsub("[^%w]", ""))
end

-- The key of t whose name matches name in its simple form, or nil.
local similarCache = {}
local function Similar(t, name)
  if name == "" then return nil end
  local index = similarCache[t]
  if not index then
    index = {}
    for k in pairs(t) do
      if type(k) == "string" and k ~= "" then index[Simple(k)] = k end
    end
    similarCache[t] = index
  end
  return index[Simple(name)]
end

-- Which zones have a subzone of this name (simple form) -> list of zone names.
local subzoneIndex
local function ZonesWithSubzone(sub)
  if not subzoneIndex then
    subzoneIndex = {}
    for z, subs in pairs(DATA.zones) do
      for s in pairs(subs) do
        if type(s) == "string" and s ~= "" then
          local k = Simple(s)
          subzoneIndex[k] = subzoneIndex[k] or {}
          table.insert(subzoneIndex[k], z)
        end
      end
    end
  end
  return subzoneIndex[Simple(sub)]
end

-- The names of the map the player is on and the maps around it, nearest first
-- (cave -> zone -> continent).
local function MapNames()
  local names = {}
  if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo) then return names end
  local id = C_Map.GetBestMapForUnit("player")
  local guard = 0
  while id and id ~= 0 and guard < 8 do
    local info = C_Map.GetMapInfo(id)
    if not info then break end
    if info.name then names[#names + 1] = info.name end
    id = info.parentMapID
    guard = guard + 1
  end
  return names
end

-- The zone in the data for where the player is, when the game reports a zone
-- name the data doesn't know (inside a cave or building it can report the
-- building's own name, e.g. "The Wailing Caverns"). Tries the subzone name
-- among all zones' subzones, then the player's map and the maps around it.
local function FindZone(sub)
  local maps = MapNames()
  local candidates = sub ~= "" and ZonesWithSubzone(sub)
  if candidates and #candidates == 1 then return candidates[1] end
  for _, name in ipairs(maps) do
    local key = Similar(DATA.zones, name)
    if key then
      if not candidates then return key end
      for _, z in ipairs(candidates) do
        if z == key then return key end
      end
    end
  end
  if candidates then return candidates[1] end
  for _, name in ipairs(maps) do
    local key = Similar(DATA.zones, name)
    if key then return key end
  end
end

-- A dungeon's whole music: its entries put together in one list, unless that
-- comes to more than DUNGEON_LIST_MAX tracks (then its parts stay separate).
-- The browse key ALL selects it. The entrance (the "" entry of a zone with a
-- "Dungeon" entry, and DATA.entrance subzones) is outside, so left out.
local ALL = "\001all"
local DUNGEON_LIST_MAX = 25
local combinedCache = {}

local function IsDungeon(zone)
  return (DATA.dungeons and DATA.dungeons[zone]) or (db and db.dungeons and db.dungeons[zone]) or false
end

local function Combined(zone)
  if not IsDungeon(zone) then return nil end
  local cached = combinedCache[zone]
  if cached ~= nil then return cached or nil end
  local zdata = DATA.zones[zone]
  if not zdata then return nil end
  local skip = {}
  if zdata.Dungeon then skip[""] = true end
  for _, sub in ipairs((DATA.entrance or {})[zone] or {}) do skip[sub] = true end
  local out = { day = {}, night = {}, intro = {} }
  local seen, unique, count = { day = {}, night = {}, intro = {} }, {}, 0
  local function add(list, key)
    for _, f in ipairs(list or {}) do
      if not seen[key][f] then seen[key][f] = true table.insert(out[key], f) end
      if not unique[f] then unique[f] = true count = count + 1 end
    end
  end
  local subs = {}
  for k in pairs(zdata) do subs[#subs + 1] = k end
  -- The main music first (the zone's own, then "Dungeon"), then the parts A-Z.
  local function rank(k) return k == "" and 0 or k == "Dungeon" and 1 or 2 end
  table.sort(subs, function(a, b)
    if rank(a) ~= rank(b) then return rank(a) < rank(b) end
    return a < b
  end)
  for _, sub in ipairs(subs) do
    local e = zdata[sub]
    if not skip[sub] and type(e) == "table" then
      add(e.day, "day") add(e.night, "night") add(e.intro, "intro")
      if e.inside then add(e.inside.day, "day") add(e.inside.night, "night") end
    end
  end
  if count == 0 or count > DUNGEON_LIST_MAX then
    combinedCache[zone] = false
    return nil
  end
  if #out.intro == 0 then out.intro = nil end
  combinedCache[zone] = out
  return out
end

-- Favorites: tracks the player starred, from any zone. Browsed like a zone
-- (browse key FAV, shown as "Favorites"); Shuffle there plays only them, at
-- any time of day, and doesn't follow area changes.
local FAV = "\001fav"
local STAR = "Interface\\AddOns\\Minstrel\\Media\\Star"

local function IsFavorite(fileID)
  for _, id in ipairs(db.favorites) do
    if id == fileID then return true end
  end
  return false
end

local function FavoritesEntry()
  local list = {}
  for _, id in ipairs(db.favorites) do list[#list + 1] = id end
  return { day = list, night = list, anyTime = true, label = "Favorites" }
end

-- Returns zoneName, subName, entry, usedSubzoneEntry, isBrowsing.
-- real = true ignores browsing and uses where the player is.
local function Lookup(real)
  local zone, sub
  local browsing = (not real) and browseZone ~= nil
  if browsing then
    zone, sub = browseZone, browseSub or ""
    if zone == FAV then return "Favorites", "", FavoritesEntry(), false, browsing end
  else
    zone, sub = GetZoneText() or "", GetSubZoneText() or ""
  end
  local zdata = DATA.zones[zone]
  -- The game's names don't always match the data exactly: inside a cave it can
  -- report the building's name ("The Wailing Caverns" for the area "Wailing
  -- Caverns"). If there's no exact match, compare names ignoring case, a
  -- leading "The", spaces and punctuation. (Checked: no two places in the data
  -- become the same name this way.)
  if not browsing then
    -- Event places (the Darkmoon Faire): their subzone counts as its own zone.
    local promoted = DATA.promote and sub ~= "" and Similar(DATA.promote, sub)
    if promoted and DATA.zones[promoted] then
      return promoted, "", DATA.zones[promoted][""], false, browsing
    end
    if not zdata then
      local key = Similar(DATA.zones, zone)
      if key then zone, zdata = key, DATA.zones[key] end
    end
    if not zdata then
      local key = FindZone(sub)
      if key then zone, zdata = key, DATA.zones[key] end
    end
    -- Subzones the game files under another zone: Dalaran's shops and districts
    -- are under Alterac Mountains, but Dalaran is its own zone here.
    local rd = DATA.redirect and DATA.redirect[zone]
    if rd and sub ~= "" and DATA.zones[rd.to] then
      local key = rd.subzones[sub] and sub or Similar(rd.subzones, sub)
      if key then zone, zdata, sub = rd.to, DATA.zones[rd.to], key end
    end
    if zdata and sub ~= "" and not zdata[sub] then
      sub = Similar(zdata, sub) or sub
    end
    if sub ~= "" and not (zdata and zdata[sub]) and DATA.rooms and not DATA.rooms[sub] then
      sub = Similar(DATA.rooms, sub) or sub
    end
  end
  -- A dungeon's whole music (browsed, or anywhere inside the instance: its
  -- rooms are too small to tell apart).
  if zdata and browsing and sub == ALL then
    return zone, ALL, Combined(zone) or zdata.Dungeon or zdata[""], false, browsing
  end
  if zdata and not browsing and IsInInstance() then
    if db and db.dungeons and not IsDungeon(zone) then
      db.dungeons[zone] = true            -- learnt: Forever's newer dungeons
      combinedCache[zone] = nil
    end
    local all = Combined(zone)
    if all then return zone, ALL, all, false, browsing end
    -- Too much music for one list: rooms with no entry of their own use the
    -- zone's "Dungeon" entry (old dungeons whose inside music differs from the
    -- entrance cave outside).
    if zdata.Dungeon and not (sub ~= "" and zdata[sub]) then
      return zone, sub, zdata.Dungeon, true, browsing
    end
  end
  -- Rooms of Forever's new dungeons, whose area isn't in the data: found by name.
  local rooms = DATA.rooms or {}
  local room = (sub ~= "" and rooms[sub]) or rooms[zone]
  if not zdata then
    if room then return zone, sub, room, sub ~= "" and rooms[sub] ~= nil, browsing end
    return zone, sub, nil, false, browsing
  end
  if sub ~= "" and not zdata[sub] and rooms[sub] then
    return zone, sub, rooms[sub], true, browsing
  end
  if sub ~= "" and zdata[sub] then
    local e = zdata[sub]
    -- Intro music belongs to the zone; show it in its subzones too.
    if not e.intro and zdata[""] and zdata[""].intro then
      e = { day = e.day, night = e.night, inside = e.inside, intro = zdata[""].intro, beta = e.beta }
    end
    return zone, sub, e, true, browsing
  end
  return zone, sub, zdata[""], false, browsing
end

local function SameList(a, b)
  if not a or not b or #a ~= #b then return false end
  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end
  return true
end

-- Builds the track list: headers and tracks, in order.
-- Name order with natural numbering: "Forest 2" before "Forest 10".
local function NaturalLess(a, b)
  local x, y = a:lower(), b:lower()
  local i, j = 1, 1
  while i <= #x and j <= #y do
    local nx = x:match("^%d+", i)
    local ny = y:match("^%d+", j)
    if nx and ny then
      local vx, vy = tonumber(nx), tonumber(ny)
      if vx ~= vy then return vx < vy end
      i, j = i + #nx, j + #ny
    else
      local cx, cy = x:sub(i, i), y:sub(j, j)
      if cx ~= cy then return cx < cy end
      i, j = i + 1, j + 1
    end
  end
  if #x - i ~= #y - j then return #x - i < #y - j end
  return a < b
end

-- Titles number tracks in Roman numerals ("Forest · IV"); sort by the number.
local ROMAN = { I = 1, V = 5, X = 10, L = 50 }
local function RomanKey(r, rest)
  local n, prev = 0, 0
  for i = #r, 1, -1 do
    local v = ROMAN[r:sub(i, i)]
    if v < prev then n = n - v else n = n + v; prev = v end
  end
  return " " .. n .. rest
end
local function SortKey(id)
  return (TrackName(id):gsub(" \194\183 ([IVXL]+)(%l?)%f[^%w]", RomanKey))
end

local function SortedTracks(tracks)
  local copy = {}
  for k, id in ipairs(tracks) do copy[k] = id end
  table.sort(copy, function(a, b)
    local na, nb = SortKey(a), SortKey(b)
    if na ~= nb then return NaturalLess(na, nb) end
    return a < b
  end)
  return copy
end

-- Day or night, from the file name ("mus_c_day_forest_1", "..._walk_night_2").
-- Built once. Many places list day and night files together in one set; the
-- tracks for the wrong time of day are left out of random play and the count.
local TIME_OF_DAY = {}
for id, name in pairs(DATA.files) do
  local n = "_" .. name:lower()
  if n:find("_night_", 1, true) then TIME_OF_DAY[id] = "night"
  elseif n:find("_day_", 1, true) then TIME_OF_DAY[id] = "day" end
end

local function BuildTrackItems(entry)
  local items = {}
  if not entry then return items end
  local day = IsDay()

  local function add(label, tracks, active)
    if not tracks or #tracks == 0 then return end
    -- Name order (1, 2, ... 10), except Favorites: the order they were starred.
    if not entry.anyTime then tracks = SortedTracks(tracks) end
    items[#items + 1] = { header = label .. " (" .. #tracks .. ")", active = active }
    local seen = {}
    for _, id in ipairs(tracks) do
      if TIME_OF_DAY[id] then seen[TIME_OF_DAY[id]] = true end
    end
    local mixed = seen.day and seen.night
    for _, id in ipairs(tracks) do
      items[#items + 1] = { fileID = id, section = label, active = active, anyTime = entry.anyTime,
        showTime = mixed and TIME_OF_DAY[id] ~= nil }
    end
  end

  local function addDayNight(prefix, d, n)
    if SameList(d, n) then
      add(prefix or "Tracks", d, true)
    else
      add(prefix and (prefix .. " - Day") or "Day", d, day)
      add(prefix and (prefix .. " - Night") or "Night", n, not day)
    end
  end

  if entry.inside then
    addDayNight("Outside", entry.day, entry.night)
    addDayNight("Inside", entry.inside.day, entry.inside.night)
  else
    addDayNight(entry.label, entry.day, entry.night)
  end
  add("Intro", entry.intro, false)

  -- "(now)" only means something when there's a Day and a Night list.
  local split = false
  for _, it in ipairs(items) do
    if it.header and it.header:find("Night", 1, true) then split = true break end
  end
  for _, it in ipairs(items) do
    if it.header then it.showNow = split and it.active end
  end
  return items
end

-- The tracks the game can be playing here right now: those in the current
-- time-of-day sections (not the intro), each counted once, without tracks
-- named for the other time of day (unless that would leave nothing).
local function Candidates(items)
  local list, seen = {}, {}
  local now = IsDay() and "day" or "night"
  for _, it in ipairs(items) do
    if it.fileID and it.active and not seen[it.fileID] then
      seen[it.fileID] = true
      list[#list + 1] = it
    end
  end
  local fits = {}
  for _, it in ipairs(list) do
    local tod = TIME_OF_DAY[it.fileID]
    if not tod or tod == now or it.anyTime then fits[#fits + 1] = it end
  end
  if #fits > 0 then list = fits end
  if #list == 0 then   -- only an intro here: use whatever there is
    for _, it in ipairs(items) do
      if it.fileID and not seen[it.fileID] then
        seen[it.fileID] = true
        list[#list + 1] = it
      end
    end
  end
  return list
end

-- Alphabetical, ignoring a leading "The " (The Barrens sorts under B).
local function SortName(k)
  return (k:gsub("^The ", "")):lower()
end

local function SortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    local sa, sb = SortName(a), SortName(b)
    if sa ~= sb then return sa < sb end
    return a < b
  end)
  return keys
end

---------------------------------------------------------------------------
-- Playback (sample only)
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- Playback (owner-tested in Forever, Dec 2026): PlayMusic() REPLACES the zone
-- music and StopMusic() hands it back to the game. So Minstrel plays on the
-- Music channel like the game does: the volume is the game's Music volume, NPC
-- voices are left alone, and nothing has to be muted. PlayMusic is silent
-- while Music is switched off, so Play switches Music on in that case and
-- switches it back off when playback ends (db.musicOnByUs; also at logout and
-- /reload, and at the next login after a crash). PlayMusic loops a song, so
-- songs are timed with DATA.lengths.
---------------------------------------------------------------------------

local UpdateMuteButton          -- defined further down

local function GameMusicOn()
  return GetCVar("Sound_EnableMusic") ~= "0"
end

-- The player's Music volume. While Minstrel is fading, the game's setting is
-- part-way down, so this returns the volume the fade returns to.
local function MusicVolume()
  if db and db.fadeVolume then return db.fadeVolume end
  return tonumber(GetCVar("Sound_MusicVolume")) or 1
end

-- The same centre-screen message the game shows for its music key binding.
local function CenterMessage(text)
  if ActionStatus and ActionStatus.DisplayMessage then
    ActionStatus:DisplayMessage(text, true)
  elseif ActionStatus_DisplayMessage then
    ActionStatus_DisplayMessage(text, true)
  else
    UIErrorsFrame:AddMessage(text, 1, 0.82, 0)
  end
end

local expectMusic   -- the Music switch state Minstrel just set (to tell it from the player's own)

local function SetGameMusic(on, quiet)
  if GameMusicOn() == on then return end
  expectMusic = on
  SetCVar("Sound_EnableMusic", on and "1" or "0")
  if not quiet then CenterMessage(on and (MUSIC_ENABLED or "Music Enabled") or (MUSIC_DISABLED or "Music Disabled")) end
  if UpdateMuteButton then UpdateMuteButton() end
end

local nowPlaying   -- the song PlayMusic is playing (nil = the game's own music)
local nowStartedAt -- GetTime() when PlayMusic started it (for the progress bar)

-- Fades. WoW has no fade for PlayMusic, so Minstrel eases the game's Music
-- volume down, switches the song at the bottom, and eases it back up. The
-- player's volume is kept in db.fadeVolume meanwhile, so a /reload or crash
-- mid-fade puts it back (logout, and the next login).
local FADE_OUT, FADE_IN = 1.2, 2.0   -- seconds
-- After a switch the game itself crossfades for a few seconds: the old song keeps
-- playing, fading out, under the new one (measured from the owner's recording,
-- Dec 4: about 2.6 s). Fading back in at once brought the old song's tail back
-- up, so the volume stays down this long before the fade-in.
local FADE_HOLD = 3.0
local FADE_FLOOR = 0.01              -- bottom of a fade: inaudible, but not 0 (0 may stop the music)
local fader = CreateFrame("Frame")
local fadePhase                      -- nil, "out", "hold" or "in"
local fadeElapsed, fadeFrom = 0, 0
local fadePending                    -- the switch to make at the bottom (latest request wins)
local fadeSetValues = {}             -- volumes Minstrel set during this fade (to tell the player's own change apart)
local songEnded                      -- the song just played to its end: nothing to fade out
local noHold                         -- Music was off before this song: no old song to wait out

local function SetRawVolume(v)
  local text = string.format("%.3f", v)
  fadeSetValues[text] = true
  SetCVar("Sound_MusicVolume", text)
end

-- Smooth S-curve from 0 to 1.
local function Ease(p) return 0.5 - 0.5 * math.cos(math.min(1, p) * math.pi) end

-- End the fade now: make any pending switch and put the player's volume back.
local function FadeFinish()
  fader:SetScript("OnUpdate", nil)
  noHold = nil
  local pending = fadePending
  fadePhase, fadePending = nil, nil
  if pending then pending() end
  if db.fadeVolume then
    local v = db.fadeVolume
    db.fadeVolume = nil
    SetCVar("Sound_MusicVolume", v)
  end
  wipe(fadeSetValues)
end

local FADE_STEP = 1 / 30        -- volume steps per second: smooth, without a change every frame
local fadeLastStep = 0

local function FadeOnUpdate(_, elapsed)
  fadeElapsed = fadeElapsed + elapsed
  local length = (fadePhase == "out" and FADE_OUT) or (fadePhase == "hold" and FADE_HOLD) or FADE_IN
  if fadeElapsed < length and fadeElapsed - fadeLastStep < FADE_STEP then return end
  fadeLastStep = fadeElapsed
  local target = db.fadeVolume or 1
  if fadePhase == "out" then
    local p = fadeElapsed / FADE_OUT
    SetRawVolume(FADE_FLOOR + (fadeFrom - FADE_FLOOR) * (1 - Ease(p)))
    if p >= 1 then
      local pending = fadePending
      fadePending = nil
      if pending then pending() end
      -- Music switched off (playback ended where Minstrel had switched it on): no fade-in.
      if GetCVar("Sound_EnableMusic") == "0" then FadeFinish() return end
      fadePhase, fadeElapsed, fadeLastStep = noHold and "in" or "hold", 0, 0   -- let the game's own crossfade finish
      noHold = nil
    end
  elseif fadePhase == "hold" then
    if fadeElapsed >= FADE_HOLD then fadePhase, fadeElapsed, fadeLastStep = "in", 0, 0 end
  elseif fadePhase == "in" then
    local p = fadeElapsed / FADE_IN
    SetRawVolume(FADE_FLOOR + (target - FADE_FLOOR) * Ease(p))
    if p >= 1 then FadeFinish() end
  end
end

-- Make switch() (start or stop a song) with the music faded down, then fade back up.
local function FadeSwitch(switch)
  local current = tonumber(GetCVar("Sound_MusicVolume")) or 1
  if not fadePhase and not db.fadeVolume then
    if not songEnded and (current <= FADE_FLOOR or GetCVar("Sound_EnableMusic") == "0") then
      switch()                               -- nothing audible to fade
      return
    end
    db.fadeVolume = current
  end
  if fadePhase == "hold" then
    -- Already silent, waiting out the game's crossfade: switch now and wait again.
    fadePending = nil
    switch()
    fadeElapsed, fadeLastStep = 0, 0
    return
  end
  fadePending = switch
  if songEnded then
    -- The song ended on its own (PlayMusic would start it over): switch at once
    -- and only fade the next one in.
    songEnded = nil
    fadePhase, fadeElapsed = "out", FADE_OUT
    SetRawVolume(FADE_FLOOR)
  elseif fadePhase ~= "out" then
    -- Start (or turn a fade-in back) down from where the volume is now.
    fadeFrom = current
    fadeElapsed, fadeLastStep = 0, 0
    fadePhase = "out"
  end
  fader:SetScript("OnUpdate", FadeOnUpdate)
end

-- The player changed the Music volume mid-fade: finish now, at their volume.
local function FadeTakeVolume(v)
  if not fadePhase then return end
  db.fadeVolume = v
  FadeFinish()
end

-- Developer mode: one chat line whenever Minstrel starts or stops a song,
-- with the reason (set with Why() just before), to track down playback bugs.
local songReason
local function Why(reason) songReason = reason end
local function SongLog(what)
  local reason = songReason
  songReason = nil
  if not (db and db.dev) then return end
  print(GREEN .. "Minstrel|r |cffff9933[dev]|r " .. WHITE .. what .. "|r"
    .. (reason and ("  |cff999999(" .. reason .. ")|r") or ""))
end

-- Play a song in place of the zone music.
local function StartMusic(fileID)
  SongLog("Playing: " .. TrackName(fileID))
  nowPlaying, nowStartedAt = fileID, nil   -- started when PlayMusic runs, after the fade-out
  if not GameMusicOn() then
    -- Music was off, so nothing to fade from: switch it on silently, start the
    -- song and fade it in.
    db.musicOnByUs = true
    if not fadePhase then db.fadeVolume = MusicVolume() end
    SetRawVolume(FADE_FLOOR)
    SetGameMusic(true)
    songEnded = true
    noHold = true
  end
  FadeSwitch(function()
    PlayMusic(fileID)
    nowStartedAt = GetTime()
  end)
end

-- Give the music back to the game (and switch Music off again if Play switched it on).
local function EndMusic()
  local wasPlaying = nowPlaying
  if wasPlaying then SongLog("Stopped " .. TrackName(wasPlaying) .. "; the game's own music is back") else songReason = nil end
  nowPlaying, nowStartedAt = nil, nil
  local function switch()
    if wasPlaying or fadePhase then StopMusic() end
    if db.musicOnByUs then
      db.musicOnByUs = false
      SetGameMusic(false)
    end
  end
  if wasPlaying then
    FadeSwitch(switch)                   -- the game's music fades back in under it
  elseif fadePhase then
    fadePending = switch                 -- a song was about to start: cancel it
  else
    switch()
  end
end

local sampleTimer   -- ends a single track after its length (PlayMusic would loop it)

local function StopSample(keepMusic)
  if sampleTimer then sampleTimer:Cancel() sampleTimer = nil end
  if currentFile then
    currentFile = nil
    if not keepMusic then EndMusic() end
  end
end

local SampleEnded   -- defined with the UI (it refreshes the buttons)

local function PlaySample(fileID)
  StopSample(true)
  StartMusic(fileID)
  currentFile = fileID
  local len = DATA.lengths[fileID]
  if len then
    sampleTimer = C_Timer.NewTimer(len + 0.5, function()
      if currentFile == fileID then SampleEnded() end
    end)
  end
end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------

local ITEM_H = 16
local MAX_VISIBLE = 16
local trackItems = {}   -- tracks for the area shown
local listItems = {}    -- what the open list is showing
local listMode          -- "tracks" or "zones"
local listOffset = 0


-- Small box the width of the window, just above it, with the game file.
local TIP_DELAY = 0.5 -- seconds of hovering before the file tooltip appears
local tipTimer

local function HideFileTip()
  if tipTimer then
    tipTimer:Cancel()
    tipTimer = nil
  end
  fileTip:Hide()
end


-- The places whose music includes a track, from the data: fileID -> { name = 1 or 2 }.
-- A zone's own music counts as the zone (1); a subzone's music as the subzone (2),
-- unless its zone already plays the track: the desert theme belongs to
-- Blackfathom Deeps, not to all of Ashenvale. Built the first time it's needed.
local playsIn
local function PlacesFor(fileID)
  if not playsIn then
    playsIn = {}
    local function scan(t, found)
      for k, v in pairs(t) do
        if type(v) == "table" then
          scan(v, found)
        elseif type(k) == "number" and type(v) == "number" then
          found[v] = true
        end
      end
    end
    for zone, subs in pairs(DATA.zones) do
      local own = {}
      if type(subs[""]) == "table" then scan(subs[""], own) end
      for id in pairs(own) do
        playsIn[id] = playsIn[id] or {}
        playsIn[id][zone] = 1
      end
      for sub, entry in pairs(subs) do
        if sub ~= "" and type(entry) == "table" then
          local found = {}
          scan(entry, found)
          local name = sub == "Dungeon" and zone or sub   -- a dungeon's inside
          for id in pairs(found) do
            if not own[id] then
              playsIn[id] = playsIn[id] or {}
              playsIn[id][name] = playsIn[id][name] or 2
            end
          end
        end
      end
    end
  end
  return playsIn[fileID]
end

local PLACES_MAX = 6   -- zones named in the tooltip before "and N more"

local function ShowFileTip(fileID)
  HideFileTip()
  if not fileID then return end
  local raw = DATA.files[fileID] or "unknown file"
  local line = "|cffaaaaaaFile:|r " .. raw .. "  |cff888888(" .. fileID .. ")|r"
  if DATA.versions[fileID] == "new" then
    line = line .. "\n" .. GREEN .. "New in Forever|r"
  end
  -- Playing now: how far in ("1:12 / 2:31").
  local len = DATA.lengths[fileID]
  if len and nowPlaying == fileID and nowStartedAt then
    local at, total = math.floor(math.min(GetTime() - nowStartedAt, len)), math.floor(len + 0.5)
    line = line .. ("\n|cffaaaaaaPlaying:|r %d:%02d / %d:%02d"):format(math.floor(at / 60), at % 60, math.floor(total / 60), total % 60)
  end
  -- Where else the game plays it: shared music ("Desert" in Blackfathom Deeps)
  -- makes sense once you see it's the desert theme from Tanaris.
  local where = PlacesFor(fileID)
  if where then
    local shown, shownSub = frame and frame.shownZone, frame and frame.shownSub
    local names = {}
    for z in pairs(where) do
      if z ~= shown and z ~= shownSub then names[#names + 1] = z end
    end
    if #names > 0 then
      -- Zones first, then the subzones that play it.
      table.sort(names, function(a, b)
        if where[a] ~= where[b] then return where[a] < where[b] end
        return SortName(a) < SortName(b)
      end)
      local more = #names - PLACES_MAX
      if more > 1 then
        for i = #names, PLACES_MAX + 1, -1 do names[i] = nil end
      end
      local text = table.concat(names, ", ")
      if more > 1 then text = text .. " and " .. more .. " more" end
      local here = (shown and where[shown]) or (shownSub and where[shownSub])
      local label = here and "Also plays in:" or "Plays in:"
      -- First and in gold: where the music comes from is the interesting part.
      line = "|cffffd100" .. label .. "|r |cffffffff" .. text .. "|r\n" .. line
    end
  end
  fileTip.text:SetText(line)
  fileTip:SetHeight(math.max(18, fileTip.text:GetStringHeight() + 8))
  -- Appear after TIP_DELAY seconds; moving away first cancels it.
  tipTimer = C_Timer.NewTimer(TIP_DELAY, function()
    tipTimer = nil
    fileTip:GetScript("OnUpdate")(fileTip)  -- place it at the cursor before it shows
    fileTip:Show()
  end)
end

local ToggleSettings            -- the settings window; defined near the end
local CreateMinimapButton       -- defined with the settings

---------------------------------------------------------------------------
-- Random play (internally "radio"). The game never tells addons which zone
-- track it is playing, so Play with "Shuffle" plays the area's music itself and
-- shows it, until Stop. When a song's length has passed, the next random song
-- starts; moving to another area (or day turning to night) switches music.
---------------------------------------------------------------------------

local shuffling = false        -- random play is on (until Stop); not saved
local radioFile                -- the song random play is playing
local radioPickedAt            -- "zone|subzone" where a track was picked by hand from the list

-- Where Shuffle plays from: nil = where the player is (follows them around),
-- or { zone, subzone } of the place it was started from (a browsed zone, or
-- Favorites). Only Play, the Shuffle row or picking a track sets it; browsing
-- other places never changes the music.
local radioSource

local function ViewSource()
  return browseZone and { browseZone, browseSub or "" } or nil
end

local function SameSource(a, b)
  if not a or not b then return a == b end
  return a[1] == b[1] and a[2] == b[2]
end

local function SourceLookup()
  if not radioSource then return Lookup(true) end
  local bz, bs = browseZone, browseSub
  browseZone, browseSub = radioSource[1], radioSource[2]
  local zone, sub, entry, fromSub = Lookup()
  browseZone, browseSub = bz, bs
  return zone, sub, entry, fromSub
end

-- The tracks random play picks from (its source).
local function RealCandidates()
  local _, _, entry = SourceLookup()
  return Candidates(BuildTrackItems(entry))
end

local function RealKey()
  if radioSource then return radioSource[1] .. "|" .. radioSource[2] end
  return (GetZoneText() or "") .. "|" .. (GetSubZoneText() or "")
end

local RadioNext                -- defined just below
local radioTimer               -- fires when the song has played to the end
local RADIO_GAP = 0.5          -- seconds after the end before the next song, so no tail is cut

local function CancelRadioTimer()
  if radioTimer then radioTimer:Cancel() radioTimer = nil end
end

local function RadioSongEnded(fileID)
  radioTimer = nil
  if not shuffling or radioFile ~= fileID then return end
  Why("the song ended")
  songEnded = true
  radioPickedAt = nil      -- a hand-picked track has had its turn
  RadioNext()
  songEnded = nil
  Minstrel_Refresh()
end

local function RadioPlay(fileID, section)
  StopSample(true)
  CancelRadioTimer()
  radioFile = fileID
  selectedFile, selectedSection = fileID, section
  StartMusic(fileID)
  local len = DATA.lengths[fileID]
  if len then
    radioTimer = C_Timer.NewTimer(len + RADIO_GAP, function() RadioSongEnded(fileID) end)
  end
end

-- A random track for where the player is (not the one playing now, if there's a choice).
RadioNext = function()
  local pool = RealCandidates()
  if #pool > 1 and radioFile then
    for i = #pool, 1, -1 do
      if pool[i].fileID == radioFile then table.remove(pool, i) end
    end
  end
  if #pool == 0 then
    if not songReason then Why("no music data here") end
    -- No music data here: the game plays its own music until there's something to play.
    CancelRadioTimer()
    radioFile = nil
    EndMusic()
    return
  end
  local pick = pool[math.random(#pool)]
  RadioPlay(pick.fileID, pick.section)
end

-- Keep the radio fitting the place and time: switch if its track can't play here now.
local function RadioCheck()
  if not shuffling then return end
  -- A track picked by hand keeps playing until you move to another area.
  if radioFile and radioPickedAt == RealKey() then return end
  radioPickedAt = nil
  for _, it in ipairs(RealCandidates()) do
    if it.fileID == radioFile then return end
  end
  Why("the song isn't in this place's list (area or time of day changed)")
  RadioNext()
end

-- Shuffle waits until you've stayed in a new area for a moment before it
-- changes the song, so crossing a subzone border (or clipping its edge)
-- doesn't cut a song for nothing. It still only changes the song if the
-- playing one isn't among the new area's tracks.
local AREA_SETTLE = 2.5   -- seconds
local checkedKey, settleTimer
local function ScheduleRadioCheck()
  if not shuffling then checkedKey = nil return end
  local key = RealKey()
  if key == checkedKey or radioSource then
    checkedKey = key
    RadioCheck()
    return
  end
  if settleTimer then settleTimer:Cancel() end
  settleTimer = C_Timer.NewTimer(AREA_SETTLE, function()
    settleTimer = nil
    if not shuffling or RealKey() ~= key then return end
    checkedKey = key
    RadioCheck()
    Minstrel_Refresh()
  end)
end

local function RadioStart()
  if not songReason then Why("Shuffle started") end
  shuffling = true
  radioSource = ViewSource()        -- play from what the window is showing
  checkedKey = RealKey()
  radioFile = nil
  StopSample(true)
  RadioNext()
end

local function RadioStop()
  if not songReason then Why("Stop") end
  shuffling = false
  radioSource = nil
  CancelRadioTimer()
  radioFile = nil
  selectedFile, selectedSection = nil, nil
  EndMusic()
end

-- A sample is playing and Play would stop it (not switch to another pick).
local function IsPlayingSelected()
  return currentFile ~= nil and (selectedFile == nil or selectedFile == currentFile)
end

local function PlayTipText()
  if shuffling then return "Stop\nRight-click: next song" end
  if IsPlayingSelected() then return "Stop" end
  if selectedFile then return "Play" end
  return "Shuffle this area's music the way the game picks it or select your favorite tracks. Autoplays until you press stop."
end

-- Play tooltip: the action, then what happens to the in-game music.
local function ShowPlayTip(owner)
  GameTooltip:SetOwner(owner, "ANCHOR_TOP")
  GameTooltip:SetText(PlayTipText(), nil, nil, nil, nil, true)
  GameTooltip:AddLine("Plays in place of the zone music. Stop button will revert to default zone music.", 0.8, 0.8, 0.8, true)
  if not GameMusicOn() and not db.musicOnByUs then
    GameTooltip:AddLine("Your Music is off: Play switches it on while Minstrel plays.", 0.8, 0.8, 0.8, true)
  end
  GameTooltip:Show()
end

local function UpdatePlayButton()
  if not playButton then return end
  local enabled = #trackItems > 0
  playButton:SetEnabled(enabled)
  local playing = shuffling or IsPlayingSelected()
  playButton.playIcon:SetShown(not playing)
  playButton.stopIcon:SetShown(playing)
  local a = enabled and 1 or 0.35
  playButton.playIcon:SetAlpha(a)
  playButton.stopIcon:SetAlpha(a)
  if nextButton then
    nextButton:SetEnabled(enabled)
    nextButton.tri:SetAlpha(a)
    nextButton.bar:SetAlpha(a)
  end
  if GameTooltip:IsOwned(playButton) then
    ShowPlayTip(playButton)
  end
end

-- Speaker button: shows the Music volume.
UpdateMuteButton = function()
  if not muteButton then return end
  -- The player switched Music off themselves: nothing left to undo.
  if not GameMusicOn() and db.musicOnByUs then db.musicOnByUs = false end
  -- The icon shows the Music volume: two waves, one wave, or a slash at 0.
  local v = MusicVolume()
  muteButton.slash:SetShown(v <= 0)
  muteButton.wave1:SetShown(v > 0)
  muteButton.wave2:SetShown(v > 0.5)
  local a = v <= 0 and 0.55 or 1
  muteButton.body:SetAlpha(a)
  muteButton.cone:SetAlpha(a)
  if volumePanel and volumePanel:IsShown() then volumePanel.refresh() end
  if GameTooltip:IsOwned(muteButton) then muteButton:GetScript("OnEnter")(muteButton) end
  if GameTooltip:IsOwned(playButton) then ShowPlayTip(playButton) end
end

local function UpdateDropdownText()
  if #trackItems == 0 then
    dropdown.text:SetText(browseZone == FAV and "|cff888888No favorites yet: click the star next to a track|r"
      or "|cff888888No music data for this area|r")
    dropdown.arrow:SetAlpha(0.35)
    return
  end
  dropdown.arrow:SetAlpha(1)
  -- The section label only matters when there's more than one section.
  local sections = 0
  for _, it in ipairs(trackItems) do
    if it.header then sections = sections + 1 end
  end
  if shuffling and radioFile and selectedFile == radioFile then
    dropdown.text:SetText(LABEL_GREEN .. "Now playing:|r  " .. TrackName(radioFile))
  elseif currentFile and selectedFile == currentFile then
    dropdown.text:SetText(LABEL_GREEN .. "Now playing:|r  " .. TrackName(currentFile))
  elseif selectedFile and sections <= 1 then
    dropdown.text:SetText(TrackName(selectedFile))
  elseif selectedFile then
    -- Show "Section: title" (label muted) if it fits, otherwise just the title.
    local full = "|cff999999" .. (selectedSection or "") .. ":|r  " .. TrackName(selectedFile)
    dropdown.text:SetText(full)
    local w = dropdown.text:GetWidth()
    if w > 0 and dropdown.text:GetUnboundedStringWidth() > w then
      dropdown.text:SetText(TrackName(selectedFile))
    end
  else
    local n = #Candidates(trackItems)
    local what = browseZone == FAV and (n == 1 and "favorite" or "favorites") or (n == 1 and "area track" or "area tracks")
    dropdown.text:SetText("|cffcccccc" .. (n == 1 and ("1 " .. what) or ("Choose from " .. n .. " " .. what)) .. "|r")
  end
end

local function ItemText(item)
  if item.header then
    if item.showNow then return "|cffffd100" .. item.header .. "  (now)|r" end
    return (item.active and "|cffffd100" or "|cffaaaaaa") .. item.header .. "|r"
  end
  if item.fileID then
    -- What's playing is shown in the dropdown box ("Now playing:"); the list
    -- just marks the selected track with its checkmark.
    -- Titles leave out Day/Night ("Forest · I"); a section with both kinds
    -- (Favorites, a few mixed sets) adds a dim word so the two stay apart.
    if item.showTime then
      return TrackName(item.fileID) .. "  |cff777777" .. TIME_OF_DAY[item.fileID] .. "|r"
    end
    return TrackName(item.fileID)
  end
  return item.label
end

-- Leading rows marked "pinned" (Favorites, Back) stay put; the rest scrolls.
local function PinnedCount()
  local n = 0
  while listItems[n + 1] and listItems[n + 1].pinned do n = n + 1 end
  return n
end

local function RenderList()
  local total = #listItems
  local visible = math.min(total, MAX_VISIBLE)
  local pinned = PinnedCount()
  listOffset = math.max(0, math.min(listOffset, total - visible))
  list:SetHeight(visible * ITEM_H + 12)
  -- A faint line under the pinned rows.
  list.divider:ClearAllPoints()
  if pinned > 0 and pinned < visible then
    list.divider:SetPoint("TOPLEFT", 10, -6 - pinned * ITEM_H)
    list.divider:SetPoint("TOPRIGHT", -10, -6 - pinned * ITEM_H)
    list.divider:Show()
  else
    list.divider:Hide()
  end
  for i = 1, MAX_VISIBLE do
    local b = list.buttons[i]
    local item = listItems[(i <= pinned) and i or (i + listOffset)]
    if i <= visible and item then
      b.item = item
      b.text:SetText(ItemText(item))
      -- A star on the right of every track row: grey = not a favorite, gold = favorite.
      b.text:SetPoint("RIGHT", item.fileID and -22 or -4, 0)
      if item.fileID then
        local fav = IsFavorite(item.fileID)
        b.star.fav = fav
        b.star.tex:SetDesaturated(not fav)
        b.star.tex:SetAlpha(fav and 1 or 0.45)
        b.star:Show()
      else
        b.star:Hide()
      end
      if item.header then
        b.text:SetPoint("LEFT", 6, 0)
        b:Disable()
        b.check:Hide()
      else
        b.text:SetPoint("LEFT", 24, 0)
        b:Enable()
        if item.fileID then
          b.check:SetShown(item.fileID == selectedFile and item.section == selectedSection)
        else
          b.check:SetShown(item.checked == true)
        end
      end
      -- A row with its own icon (Favorites) shows it in the checkmark column.
      if item.icon then
        b.icon:SetTexture(item.icon)
        b.icon:SetAlpha(item.checked and 1 or 0.85)
        b.icon:Show()
        b.check:Hide()
      else
        b.icon:Hide()
      end
      b:Show()
    else
      b:Hide()
    end
  end
  list.more:SetShown(total > visible)
end

-- Star or unstar a track. Removing the song Shuffle is playing in Favorites
-- lets it finish rather than cutting it.
local function ToggleFavorite(fileID)
  local favs = db.favorites
  for i, id in ipairs(favs) do
    if id == fileID then
      table.remove(favs, i)
      if shuffling and radioFile == fileID and radioSource and radioSource[1] == FAV then radioPickedAt = RealKey() end
      Minstrel_Refresh()
      return
    end
  end
  favs[#favs + 1] = fileID
  Minstrel_Refresh()
end

local function OpenList(newItems, mode)
  listItems, listMode = newItems, mode
  if #listItems == 0 then list:Hide() return end
  -- Wide enough for the longest line (plus room for "(now)").
  local widest = 0
  for _, it in ipairs(listItems) do
    local text = it.header and (it.header .. "  (now)")
      or (it.fileID and ItemText(it))
      or it.label
    list.measure:SetText(text)
    widest = math.max(widest, list.measure:GetUnboundedStringWidth() + (it.header and 6 or 24) + (it.fileID and 20 or 0))
  end
  list:SetWidth(math.min(math.max(WIDTH - 16, widest + 20), UIParent:GetWidth() - 20))
  -- Open with the checked line in view.
  listOffset = 0
  local pinned = PinnedCount()
  for i, it in ipairs(listItems) do
    local checked = it.checked or (it.fileID and it.fileID == selectedFile and it.section == selectedSection)
    if checked and i > pinned then
      listOffset = math.max(0, (i - pinned) - math.floor((MAX_VISIBLE - pinned) / 2))
      break
    end
  end
  RenderList()
  list:Show()
end

-- The track list, with "Shuffle" on top.
local function TrackListItems()
  if #trackItems == 0 then return trackItems end
  local n = #Candidates(trackItems)
  local items = {
    {
      label = "|cffffd100Shuffle|r  |cff999999(" .. n .. (browseZone == FAV and (n == 1 and " favorite)" or " favorites)")
        or (n == 1 and " area track)" or " area tracks)")) .. "|r",
      checked = (shuffling and SameSource(radioSource, ViewSource())) or (not shuffling and selectedFile == nil),
      onClick = function()
        Why("Shuffle row in the list")
        if shuffling and SameSource(radioSource, ViewSource()) then
          RadioNext()                       -- already shuffling this list: next song
        elseif shuffling then
          radioSource = ViewSource()        -- shuffling elsewhere: shuffle this list instead
          checkedKey = RealKey()
          radioPickedAt = nil
          RadioNext()
        elseif currentFile then
          RadioStart()                      -- listening to one track: switch to random play
        else
          selectedFile, selectedSection = nil, nil
        end
        list:Hide()
        UpdateDropdownText()
        UpdatePlayButton()
      end,
    },
  }
  for _, it in ipairs(trackItems) do items[#items + 1] = it end
  return items
end

local function ToggleTrackList()
  if list:IsShown() and listMode == "tracks" then
    list:Hide()
    return
  end
  OpenList(TrackListItems(), "tracks")
end

-- Browsing ------------------------------------------------------------------

local OpenZoneList -- defined below

-- After choosing a place: picked from the open zone list, the list stays open
-- and switches to that place's tracks (no need to open it again). Chosen with
-- the list closed (title-bar star, return button), it stays closed.
local function ShowPicked()
  local fromList = list:IsShown() and listMode == "zones"
  list:Hide()
  Minstrel_Refresh()
  if fromList and #trackItems > 0 then OpenList(TrackListItems(), "tracks") end
end

local function Browse(zone, sub)
  local realZone, realSub = GetZoneText() or "", GetSubZoneText() or ""
  if zone == realZone and (sub == "" or sub == realSub) and (sub ~= "" or realSub == "" or not (DATA.zones[zone] or {})[realSub]) then
    browseZone, browseSub = nil, nil   -- that's where you are: just follow
  else
    browseZone, browseSub = zone, sub
  end
  ShowPicked()
end

local function ReturnHere()
  browseZone, browseSub = nil, nil
  ShowPicked()
end

-- One zone: "Whole zone" (its main music) first, then its subzones folded
-- under one row that opens and closes. Open by default only when what's
-- showing is one of this zone's subzones, so its checkmark is visible.
local function OpenAreaList(zone, expanded)
  local zdata = DATA.zones[zone] or {}
  local shownZone, shownSub = Lookup()
  local inSub = zone == shownZone and shownSub ~= "" and zdata[shownSub] ~= nil
  if expanded == nil then expanded = inSub end
  local items = {
    { label = "|cffaaaaaa< All zones|r", onClick = function() OpenZoneList(true) end },
    { header = zone },
  }
  local subs = {}
  for _, sub in ipairs(SortedKeys(zdata)) do
    if sub ~= "" then subs[#subs + 1] = sub end
  end
  local here = zone == shownZone
  if Combined(zone) then
    -- A dungeon is one list, with no subzones (its rooms are too small to
    -- split). Only a separate entrance outside the instance gets its own row.
    items[#items + 1] = {
      label = "Whole dungeon", checked = (here and shownSub == ALL),
      onClick = function() Browse(zone, ALL) end,
    }
    if zdata[""] and zdata.Dungeon then
      items[#items + 1] = {
        label = "Entrance", checked = (here and shownSub ~= ALL),
        onClick = function() Browse(zone, "") end,
      }
    end
    OpenList(items, "zones")
    return
  elseif zdata[""] then
    items[#items + 1] = {
      label = zdata.Dungeon and "Entrance" or "Whole zone", checked = (here and not inSub),
      onClick = function() Browse(zone, "") end,
    }
  end
  if #subs > 0 then
    -- With no "Whole zone" there's nothing to fold them under: list them plainly.
    local fold = zdata[""] ~= nil or Combined(zone) ~= nil
    if fold then
      items[#items + 1] = {
        label = (expanded and "|cffffd100- " or "|cffffd100+ ") .. "Subzones|r |cff999999(" .. #subs .. ")|r",
        onClick = function() OpenAreaList(zone, not expanded) end,
      }
    end
    if expanded or not fold then
      for _, sub in ipairs(subs) do
        items[#items + 1] = {
          label = (fold and "    " or "") .. sub, checked = (zone == shownZone and sub == shownSub),
          onClick = function() Browse(zone, sub) end,
        }
      end
    end
  end
  OpenList(items, "zones")
end

OpenZoneList = function(keepOpen)
  if list:IsShown() and listMode == "zones" and not keepOpen then
    list:Hide()
    return
  end
  local shownZone = Lookup()
  local items = {}
  -- Favorites always on the top row.
  local nFav = #db.favorites
  items[#items + 1] = {
    label = "|cffffd100Favorites|r |cff999999(" .. nFav .. ")|r",
    icon = STAR,
    checked = (browseZone == FAV),
    onClick = function() Browse(FAV, "") end,
    pinned = true,
  }
  if browseZone then
    items[#items + 1] = { label = GREEN .. "Back to where I am|r", onClick = ReturnHere, pinned = true }
  end
  items[#items + 1] = { header = "Zones" }
  for _, zone in ipairs(SortedKeys(DATA.zones)) do
    items[#items + 1] = {
      label = zone, checked = (zone == shownZone),
      onClick = function()
        -- A dungeon with no entrance outside is one list: play it straight away.
        local zd = DATA.zones[zone]
        if Combined(zone) and not (zd and zd.Dungeon) then
          Browse(zone, ALL)
        else
          OpenAreaList(zone)
        end
      end,
    }
  end
  OpenList(items, "zones")
end

-- Refresh -----------------------------------------------------------------

function Minstrel_Refresh()
  if not frame then return end
  local zone, sub, entry, fromSub, browsing = Lookup()

  -- One name: the subzone or cave when it has music of its own, else the zone.
  local zoneColor = browsing and "|cff66ccff" or "|cffffd100"
  local zoneName = zone ~= "" and zone or "Unknown zone"
  local shown = (fromSub and sub ~= "") and sub or zoneName
  -- Places with separate dungeon music (Wailing Caverns): the cave outside the
  -- instance is labelled as the entrance.
  local zd = DATA.zones[zone]
  if zd and zd.Dungeon and entry == zd[""] then
    shown = shown .. " (Entrance)"
  end
  frame.title:SetText(zoneColor .. shown .. "|r")
  -- Hover shows the full place: "Zone - Subzone".
  local full = zoneName
  if sub ~= "" and sub ~= ALL then
    full = full .. " - " .. sub .. ((fromSub or browsing) and "" or "  |cff888888(zone music)|r")
  end
  frame.fullTitle = full
  frame.shownZone, frame.shownSub = zone, sub   -- left out of "Also plays in"
  hereButton:SetShown(browsing)

  trackItems = BuildTrackItems(entry)

  ScheduleRadioCheck()
  -- During random play, the selection is the song playing.
  if shuffling and radioFile then
    for _, it in ipairs(trackItems) do
      if it.fileID == radioFile then selectedFile, selectedSection = it.fileID, it.section break end
    end
  end
  -- Keep a selection that's still in this list. Otherwise select nothing:
  -- the box shows how many tracks could be playing, not a guess.
  local keep = false
  for _, it in ipairs(trackItems) do
    if it.fileID and it.fileID == selectedFile and it.section == selectedSection then keep = true break end
  end
  -- The track playing stays selected even where it isn't in the list, so Stop still works.
  if not keep and not ((currentFile and currentFile == selectedFile) or (shuffling and radioFile and radioFile == selectedFile)) then
    selectedFile, selectedSection = nil, nil
  end

  UpdateDropdownText()
  UpdatePlayButton()
  UpdateMuteButton()
  if list:IsShown() then
    if listMode == "tracks" then listItems = TrackListItems() end
    RenderList()
  end
end

local function SaveLayout()
  local p, _, rp, x, y = frame:GetPoint()
  db.point = { p, "UIParent", rp, x, y }
end

-- Border tint: the bronze of the game's own window frames and minimap ring
-- (measured from a screenshot at about RGB 125, 95, 58). The border image is light
-- grey and gets multiplied by this, so it's a little brighter than the target.
local BORDER_COLOR = { 0.66, 0.50, 0.31 }

local function Backdrop(f, edge, alpha)
  f:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = edge,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  f:SetBackdropColor(0, 0, 0, alpha)
  f:SetBackdropBorderColor(unpack(BORDER_COLOR))
end

local GOLD_R, GOLD_G, GOLD_B = 1, 0.82, 0

-- A small gold icon drawn from a plain colour square: "right" and "down"
-- triangles (two corners pinched together) or a "square".
local function Glyph(parent, kind)
  local t = parent:CreateTexture(nil, "OVERLAY")
  t:SetColorTexture(GOLD_R, GOLD_G, GOLD_B)
  if kind == "right" then
    t:SetSize(8, 10)
    t:SetVertexOffset(UPPER_RIGHT_VERTEX, 0, -5)
    t:SetVertexOffset(LOWER_RIGHT_VERTEX, 0, 5)
  elseif kind == "down" then
    t:SetSize(10, 6)
    t:SetVertexOffset(LOWER_LEFT_VERTEX, 5, 0)
    t:SetVertexOffset(LOWER_RIGHT_VERTEX, -5, 0)
  else
    t:SetSize(8, 8)
  end
  t:SetPoint("CENTER", kind == "right" and 1 or 0, 0)
  return t
end

-- A small square button in the same dark box style as the dropdown.
local function IconBox(parent, size)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(size, size)
  b:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 10,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
  })
  b:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
  b:SetBackdropBorderColor(unpack(BORDER_COLOR))
  b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  local hl = b:GetHighlightTexture()
  hl:ClearAllPoints()
  hl:SetPoint("TOPLEFT", 3, -3)
  hl:SetPoint("BOTTOMRIGHT", -3, 3)
  return b
end

-- Scrolling text, like a music player: text that fits stays still; text that
-- doesn't waits a moment, then scrolls right to left in a loop with a gap.
-- Has the FontString calls the rest of the code uses (SetText, GetText,
-- GetWidth = the visible width, GetUnboundedStringWidth = the text's width).
local MARQUEE_SPEED = 20      -- UI units per second
local MARQUEE_PAUSE = 1.5     -- seconds to wait at the start of each loop
local MARQUEE_GAP = "      "  -- space between the end of the text and its next start

local function Marquee(parent, font)
  local m = {}
  local clip = CreateFrame("Frame", nil, parent)
  clip:SetClipsChildren(true)
  local fs = clip:CreateFontString(nil, "OVERLAY", font)
  fs:SetPoint("LEFT", clip, "LEFT", 0, 0)
  fs:SetWordWrap(false)
  fs:SetJustifyH("LEFT")
  local measure = clip:CreateFontString(nil, "OVERLAY", font)
  measure:Hide()
  local text, cycle, offset, wait = "", 0, 0, 0

  local function Scroll(_, elapsed)
    if wait > 0 then
      wait = wait - elapsed
      return
    end
    offset = offset + MARQUEE_SPEED * elapsed
    if offset >= cycle then
      offset, wait = 0, MARQUEE_PAUSE
    end
    fs:SetPoint("LEFT", clip, "LEFT", -offset, 0)
  end

  local function Layout()
    measure:SetText(text)
    local w = measure:GetUnboundedStringWidth()
    local room = clip:GetWidth()
    offset, wait = 0, MARQUEE_PAUSE
    fs:SetPoint("LEFT", clip, "LEFT", 0, 0)
    if room > 0 and w > room then
      measure:SetText(text .. MARQUEE_GAP)
      cycle = measure:GetUnboundedStringWidth()
      fs:SetText(text .. MARQUEE_GAP .. text)
      clip:SetScript("OnUpdate", Scroll)
    else
      fs:SetText(text)
      clip:SetScript("OnUpdate", nil)
    end
    if m.OnLayout then m.OnLayout(w) end
  end
  clip:SetScript("OnSizeChanged", Layout)

  function m:SetText(t)
    t = t or ""
    if t == text then return end
    text = t
    Layout()
  end
  function m:GetText() return text end
  function m:GetWidth() return clip:GetWidth() end
  function m:GetUnboundedStringWidth()
    measure:SetText(text)
    return measure:GetUnboundedStringWidth()
  end
  function m:SetPoint(...) clip:SetPoint(...) end
  function m:SetHeight(h) clip:SetHeight(h) end
  return m
end

-- A sample finished by itself: show Play again and bring the in-game music back.
SampleEnded = function()
  Why("the song ended")
  songEnded = true
  StopSample()
  songEnded = nil
  UpdateDropdownText()
  UpdatePlayButton()
  if list and list:IsShown() then RenderList() end
end

-- Next button: random play -> another random song; a chosen track -> the next
-- track in the list (wrapping round), played; nothing chosen -> start random play.
local function NextTrack()
  Why("Next")
  if shuffling then
    RadioNext()
    return
  end
  if not selectedFile then
    RadioStart()
    return
  end
  local tracks, at = {}, nil
  for _, it in ipairs(trackItems) do
    if it.fileID then
      tracks[#tracks + 1] = it
      if not at and it.fileID == selectedFile and it.section == selectedSection then at = #tracks end
    end
  end
  if #tracks == 0 then return end
  local nxt = tracks[((at or 0) % #tracks) + 1]
  selectedFile, selectedSection = nxt.fileID, nxt.section
  PlaySample(selectedFile)
end

-- The Play/Stop button (outside CreateUI for the same 60-variable limit).
local function PressPlay(self, button)
  if button == "RightButton" then
    -- Next random song (starts random play if it isn't on).
    Why("right-click on Play")
    if shuffling then RadioNext() else RadioStart() end
    Minstrel_Refresh()
    if GameTooltip:IsOwned(self) then ShowPlayTip(self) end
    return
  end
  Why(shuffling and "Stop pressed" or IsPlayingSelected() and "Stop pressed" or "Play pressed")
  if shuffling then
    RadioStop()
  elseif IsPlayingSelected() then
    StopSample()
  elseif selectedFile then
    PlaySample(selectedFile)
  else
    RadioStart()
  end
  songReason = nil
  UpdateDropdownText()
  UpdatePlayButton()
  if list:IsShown() then RenderList() end
end

-- A row of the open list was clicked. Kept outside CreateUI on purpose: WoW's
-- Lua allows a function at most 60 outside variables, and CreateUI is close.
local function PickListItem(it)
  if not it then return end
  if it.onClick then
    it.onClick()
  elseif it.fileID then
    Why("picked from the list")
    if shuffling then
      radioSource = ViewSource()         -- Shuffle continues from this list
      checkedKey = RealKey()
      RadioPlay(it.fileID, it.section)   -- random play switches to the chosen track
      radioPickedAt = RealKey()
    elseif currentFile then
      -- A single track is playing: switch straight to the chosen one.
      selectedFile, selectedSection = it.fileID, it.section
      PlaySample(it.fileID)
    else
      selectedFile, selectedSection = it.fileID, it.section   -- nothing playing: just choose it
    end
    songReason = nil
    list:Hide()
    UpdateDropdownText()
    UpdatePlayButton()
  end
end

local function CreateUI()
  frame = CreateFrame("Frame", "MinstrelFrame", UIParent, "BackdropTemplate")
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetPoint(unpack(db.point))
  Backdrop(frame, 12, 0.75)
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self)
    if not db.locked then self:StartMoving() end
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SaveLayout()
  end)

  -- Top line: a muted green "Minstrel ·" label, then the place name.
  -- The addon's icon (the lute, as in the AddOns list), then the label.
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(18, 18)
  icon:SetPoint("LEFT", frame, "TOPLEFT", 8, -15)
  icon:SetTexture("Interface\\AddOns\\Minstrel\\Media\\Lute")   -- already cropped to the lute
  -- No "Minstrel" label: the title bar shows just the lute and the place name (owner, Dec 4).

  -- Small close X, lined up above the speaker button (same right edge and centre).
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -9, -5)
  close:SetScript("OnClick", function()
    db.shown = false
    frame:Hide()
  end)

  -- Small gold cogwheel left of the X: opens the settings window. Uses the
  -- game's own gear icon (first one this client has), tinted the addon's gold.
  local cog = CreateFrame("Button", nil, frame)
  cog:SetSize(14, 14)
  cog:SetPoint("RIGHT", close, "LEFT", -6, 0)
  local gear = cog:CreateTexture(nil, "ARTWORK")
  gear:SetAllPoints()
  local atlasSet = false
  if C_Texture and C_Texture.GetAtlasInfo then
    for _, atlas in ipairs({ "OptionsIcon-Brown", "GM-icon-settings", "QuestLog-icon-setting" }) do
      if C_Texture.GetAtlasInfo(atlas) then gear:SetAtlas(atlas) atlasSet = true break end
    end
  end
  if not atlasSet then gear:SetTexture("Interface\\Buttons\\UI-OptionsButton") end
  gear:SetDesaturated(true)
  gear:SetVertexColor(GOLD_R, GOLD_G, GOLD_B)
  cog:SetScript("OnClick", function() ToggleSettings() end)
  cog:SetScript("OnEnter", function(self)
    gear:SetVertexColor(1, 1, 0.6)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Settings")
    GameTooltip:Show()
  end)
  cog:SetScript("OnLeave", function()
    gear:SetVertexColor(GOLD_R, GOLD_G, GOLD_B)
    GameTooltip:Hide()
  end)

  -- "Back to where I am" (only while browsing).
  hereButton = CreateFrame("Button", nil, frame)
  hereButton:SetSize(16, 16)
  hereButton:SetPoint("RIGHT", cog, "LEFT", -2, 0)
  hereButton:SetNormalTexture("Interface\\Buttons\\UI-RefreshButton")
  hereButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  hereButton:SetScript("OnClick", ReturnHere)
  hereButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Back to where I am")
    GameTooltip:Show()
  end)
  hereButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  hereButton:Hide()

  -- Zone name: click to browse other zones.
  local zoneButton = CreateFrame("Button", nil, frame)
  zoneButton:SetHeight(18)
  zoneButton:SetPoint("LEFT", icon, "RIGHT", 4, 0)
  zoneButton:SetPoint("RIGHT", hereButton, "LEFT", -2, 0)
  zoneButton:SetScript("OnClick", function() OpenZoneList() end)
  zoneButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(frame.fullTitle or "")
    GameTooltip:AddLine("Click to browse music from any zone", 1, 1, 1)
    if browseZone then GameTooltip:AddLine("Browsing. The return button goes back to where you are.", 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  zoneButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  frame.title = Marquee(zoneButton, "GameFontNormal")   -- scrolls when the name is too long
  frame.title:SetPoint("LEFT", 2, 0)
  frame.title:SetPoint("RIGHT", 0, 0)
  frame.title:SetHeight(18)
  -- Only the name itself is clickable; the empty space to its right still
  -- drags the window. (A name that scrolls fills the whole width.)
  frame.title.OnLayout = function(textWidth)
    local spare = zoneButton:GetWidth() - (textWidth + 2 + 4)
    zoneButton:SetHitRectInsets(0, math.max(0, spare), 0, 0)
  end
  zoneButton:SetScript("OnSizeChanged", function()
    frame.title.OnLayout(frame.title:GetUnboundedStringWidth())
  end)

  -- Play / Stop: a small dark box like the dropdown, with a gold icon drawn on it.
  -- Next: a gold triangle with a bar, right of Play.
  nextButton = IconBox(frame, 22)
  nextButton:SetPoint("BOTTOMRIGHT", -8, 8)
  nextButton.tri = Glyph(nextButton, "right")
  nextButton.tri:SetSize(7, 10)
  nextButton.tri:ClearAllPoints()
  nextButton.tri:SetPoint("CENTER", -1, 0)
  nextButton.bar = nextButton:CreateTexture(nil, "OVERLAY")
  nextButton.bar:SetColorTexture(GOLD_R, GOLD_G, GOLD_B)
  nextButton.bar:SetSize(2, 10)
  nextButton.bar:SetPoint("LEFT", nextButton.tri, "RIGHT", 0, 0)
  nextButton:SetScript("OnClick", function()
    NextTrack()
    UpdateDropdownText()
    UpdatePlayButton()
    if list:IsShown() then RenderList() end
  end)
  nextButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if shuffling then
      GameTooltip:SetText("Next song")
    elseif selectedFile then
      GameTooltip:SetText("Next track")
      GameTooltip:AddLine("Plays the next track in the list.", 1, 1, 1, true)
    else
      GameTooltip:SetText("Next")
      GameTooltip:AddLine("Shuffles this area's music until you press Stop.", 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  nextButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

  playButton = IconBox(frame, 22)
  playButton:SetPoint("RIGHT", nextButton, "LEFT", -4, 0)
  playButton.playIcon = Glyph(playButton, "right")
  playButton.stopIcon = Glyph(playButton, "square")
  playButton.stopIcon:Hide()
  playButton:SetScript("OnEnter", ShowPlayTip)
  playButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  playButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  playButton:SetScript("OnClick", PressPlay)

  -- Track dropdown with the classic gold down-arrow button.
  dropdown = CreateFrame("Button", nil, frame, "BackdropTemplate")
  dropdown:SetHeight(22)
  dropdown:SetPoint("BOTTOMLEFT", 8, 8)

  -- Speaker button, at the right end: hover for the volume slider, click to mute.
  -- Button order, left to right: track box, Play, Next, speaker.
  muteButton = IconBox(frame, 22)
  muteButton:SetPoint("BOTTOMRIGHT", -8, 8)
  nextButton:ClearAllPoints()
  nextButton:SetPoint("RIGHT", muteButton, "LEFT", -4, 0)
  playButton:ClearAllPoints()
  playButton:SetPoint("RIGHT", nextButton, "LEFT", -4, 0)
  dropdown:SetPoint("RIGHT", playButton, "LEFT", -4, 0)
  -- Drawn in gold like the other icons: a small box plus a cone (a square with
  -- its left corners pinched), two sound waves when music is on, and a red
  -- slash (a thin square pushed into a diagonal) when it's off.
  local function Gold(layer, sub)
    local t = muteButton:CreateTexture(nil, layer or "OVERLAY", nil, sub)
    t:SetColorTexture(GOLD_R, GOLD_G, GOLD_B)
    return t
  end
  local body = Gold()
  body:SetSize(3, 5)
  body:SetPoint("CENTER", -5, 0)
  local cone = Gold()
  cone:SetSize(5, 10)
  cone:SetPoint("LEFT", body, "RIGHT", 0, 0)
  cone:SetVertexOffset(UPPER_LEFT_VERTEX, 0, -3)
  cone:SetVertexOffset(LOWER_LEFT_VERTEX, 0, 3)
  local wave1 = Gold()
  wave1:SetSize(1, 4)
  wave1:SetPoint("LEFT", cone, "RIGHT", 2, 0)
  local wave2 = Gold()
  wave2:SetSize(1, 8)
  wave2:SetPoint("LEFT", wave1, "RIGHT", 2, 0)
  local slash = muteButton:CreateTexture(nil, "OVERLAY", nil, 2)
  slash:SetColorTexture(0.9, 0.2, 0.2)
  slash:SetSize(14, 14)
  slash:SetPoint("CENTER", 0, 0)
  slash:SetVertexOffset(LOWER_RIGHT_VERTEX, -11, 0)   -- bottom edge: 3 px wide, at the left
  slash:SetVertexOffset(UPPER_LEFT_VERTEX, 11, 0)     -- top edge: 3 px wide, at the right
  muteButton.body, muteButton.cone, muteButton.slash = body, cone, slash
  muteButton.wave1, muteButton.wave2 = wave1, wave2
  -- Minstrel's volume, 0 to 1 in steps of 5%. Applied at once if something plays.
  -- The game's Music volume, 0 to 1 in steps of 5% (same setting as the
  -- Music slider in the game's Sound options).
  local function SetVolume(v)
    v = math.floor(math.max(0, math.min(1, v)) * 20 + 0.5) / 20
    if math.abs(v - MusicVolume()) < 0.001 then return end
    if fadePhase then FadeTakeVolume(v) UpdateMuteButton() return end
    SetCVar("Sound_MusicVolume", v)
    UpdateMuteButton()
  end

  -- Drops down while you hover the speaker: a small percentage box with the
  -- volume slider right under it (top = loud), both centred on the speaker.
  -- No box around them. Closes a moment after the mouse leaves.
  local vp = CreateFrame("Frame", "MinstrelVolumePanel", UIParent)
  volumePanel = vp
  vp:SetSize(34, 20 + 2 + 96)
  -- Below the speaker; but the track list opens below the window too, so while
  -- it's open the slider goes above the window instead (or beside it, if the
  -- window is at the top of the screen). Returns where it went.
  local function PlaceVolumePanel()
    vp:ClearAllPoints()
    if not list:IsShown() then
      vp:SetPoint("TOP", muteButton, "BOTTOM", 0, -2)
      return "below"
    end
    local top, screen = frame:GetTop(), UIParent:GetTop()
    if top and screen and top + vp:GetHeight() + 4 <= screen then
      vp:SetPoint("BOTTOM", muteButton, "TOP", 0, (top - muteButton:GetTop()) + 4)
      return "above"
    end
    vp:SetPoint("LEFT", muteButton, "RIGHT", 10, 0)
    return "beside"
  end
  vp:SetFrameStrata("FULLSCREEN_DIALOG")
  vp:EnableMouse(true)
  vp:Hide()
  tinsert(UISpecialFrames, "MinstrelVolumePanel")   -- Escape closes it
  local pctBox = CreateFrame("Frame", nil, vp, "BackdropTemplate")
  pctBox:SetSize(34, 20)
  pctBox:SetPoint("TOP", 0, 0)
  pctBox:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 10,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
  })
  pctBox:SetBackdropColor(0.1, 0.1, 0.1, 0.95)
  pctBox:SetBackdropBorderColor(unpack(BORDER_COLOR))
  vp.pct = pctBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  vp.pct:SetPoint("CENTER", 0, 0)
  local slider = CreateFrame("Slider", nil, vp, "BackdropTemplate")
  slider:SetOrientation("VERTICAL")
  slider:SetSize(16, 96)
  slider:SetPoint("TOP", pctBox, "BOTTOM", 0, -2)
  slider:SetBackdrop({
    bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
    edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
    tile = true, tileSize = 8, edgeSize = 8,
    insets = { left = 3, right = 3, top = 6, bottom = 6 },
  })
  slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Vertical")
  slider:GetThumbTexture():SetSize(32, 32)
  slider:SetMinMaxValues(0, 1)
  slider:SetValueStep(0.05)
  slider:SetObeyStepOnDrag(true)
  slider:SetScript("OnValueChanged", function(_, value) SetVolume(1 - value) end)
  slider:EnableMouseWheel(true)
  slider:SetScript("OnMouseWheel", function(_, delta) SetVolume(MusicVolume() + delta * 0.05) end)
  vp.refresh = function()
    local v = MusicVolume()
    vp.pct:SetText(("%d%%"):format(math.floor(v * 100 + 0.5)))
    if math.abs(slider:GetValue() - (1 - v)) > 0.001 then slider:SetValue(1 - v) end
  end
  vp:SetScript("OnShow", function(self) self.away = 0 self.refresh() end)
  vp:SetScript("OnUpdate", function(self, elapsed)
    if muteButton:IsMouseOver() or self:IsMouseOver()
      or (slider.IsDraggingThumb and slider:IsDraggingThumb()) then
      self.away = 0
    else
      self.away = self.away + elapsed
      if self.away > 0.4 then self:Hide() end
    end
  end)

  -- Click: mute Minstrel (volume to 0%), or back to the volume it had.
  muteButton:SetScript("OnClick", function()
    if MusicVolume() > 0 then
      db.unmuteVolume = MusicVolume()
      SetVolume(0)
    else
      SetVolume(db.unmuteVolume > 0 and db.unmuteVolume or 0.8)
    end
  end)
  muteButton:EnableMouseWheel(true)
  muteButton:SetScript("OnMouseWheel", function(_, delta) SetVolume(MusicVolume() + delta * 0.05) end)
  muteButton:SetScript("OnEnter", function(self)
    local at = PlaceVolumePanel()
    vp:Show()
    -- The tooltip goes where the slider isn't.
    GameTooltip:SetOwner(self, at == "above" and "ANCHOR_RIGHT" or "ANCHOR_TOP")
    GameTooltip:SetText(("Music volume: %d%%"):format(math.floor(MusicVolume() * 100 + 0.5)))
    GameTooltip:AddLine(MusicVolume() > 0 and "Click to mute" or "Click to unmute", 1, 1, 1, true)
    GameTooltip:AddLine("Mouse wheel: louder or quieter", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  muteButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  dropdown:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 10,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
  })
  dropdown:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
  dropdown:SetBackdropBorderColor(unpack(BORDER_COLOR))
  dropdown:SetScript("OnClick", ToggleTrackList)
  dropdown:SetScript("OnEnter", function(self)
    if selectedFile then
      ShowFileTip(selectedFile)
    else
      -- Nothing chosen yet: say what the box is for.
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText("Tracks")
      GameTooltip:AddLine("Click to see the music for this place and pick a track.", 1, 1, 1, true)
      GameTooltip:Show()
    end
  end)
  dropdown:SetScript("OnLeave", function() HideFileTip() GameTooltip:Hide() end)

  -- Progress of the song Minstrel is playing: a thin gold line along the bottom
  -- of the track box that fills as the song goes. Shows only while Minstrel
  -- plays (the game never says where its own music is).
  local barBack = dropdown:CreateTexture(nil, "OVERLAY")
  barBack:SetColorTexture(GOLD_R, GOLD_G, GOLD_B, 0.15)
  barBack:SetPoint("BOTTOMLEFT", 4, 3)
  barBack:SetPoint("BOTTOMRIGHT", -4, 3)
  barBack:SetHeight(2)
  local barFill = dropdown:CreateTexture(nil, "OVERLAY", nil, 1)
  barFill:SetColorTexture(GOLD_R, GOLD_G, GOLD_B, 0.85)
  barFill:SetPoint("BOTTOMLEFT", barBack)
  barFill:SetHeight(2)
  local barWait = 0
  dropdown:SetScript("OnUpdate", function(_, elapsed)
    barWait = barWait - elapsed
    if barWait > 0 then return end
    barWait = 0.2
    local len = nowPlaying and DATA.lengths[nowPlaying]
    if not len then
      barBack:Hide()
      barFill:Hide()
      return
    end
    -- Empty until the old song has faded out and this one starts.
    local part = nowStartedAt and math.min((GetTime() - nowStartedAt) / len, 1) or 0
    barBack:Show()
    barFill:SetShown(part > 0)
    barFill:SetWidth(math.max(barBack:GetWidth() * part, 0.01))
  end)

  -- Gold down arrow, drawn the same way as the play icon.
  dropdown.arrow = Glyph(dropdown, "down")
  dropdown.arrow:ClearAllPoints()
  dropdown.arrow:SetPoint("RIGHT", -8, 0)

  dropdown.text = Marquee(dropdown, "GameFontHighlightSmall")   -- scrolls when the track is too long
  dropdown.text:SetPoint("LEFT", 8, 0)
  dropdown.text:SetPoint("RIGHT", dropdown.arrow, "LEFT", -6, 0)
  dropdown.text:SetHeight(16)

  -- File tip: same width as the window; it opens at the mouse cursor and
  -- follows it while you hover.
  fileTip = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  fileTip:SetFrameStrata("TOOLTIP")
  fileTip:SetWidth(WIDTH)
  fileTip:SetClampedToScreen(true)
  fileTip:SetScript("OnUpdate", function(self)
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    self:ClearAllPoints()
    self:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / scale + 14, y / scale + 14)
  end)
  Backdrop(fileTip, 10, 0.9)
  fileTip.text = fileTip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fileTip.text:SetPoint("TOPLEFT", 8, -4)
  fileTip.text:SetPoint("RIGHT", -8, 0)
  fileTip.text:SetJustifyH("LEFT")
  fileTip.text:SetWordWrap(true)
  fileTip:Hide()

  -- The list that drops down below the window (tracks or zones).
  list = CreateFrame("Frame", "MinstrelList", UIParent, "BackdropTemplate")
  list:SetFrameStrata("FULLSCREEN_DIALOG")
  list:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 8, 0)
  Backdrop(list, 12, 0.95)
  list:EnableMouse(true)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta)
    listOffset = listOffset - delta * 3
    RenderList()
  end)
  list:Hide()
  tinsert(UISpecialFrames, "MinstrelList") -- Escape closes it

  list.buttons = {}
  for i = 1, MAX_VISIBLE do
    local b = CreateFrame("Button", nil, list)
    b:SetHeight(ITEM_H)
    b:SetPoint("TOPLEFT", 4, -6 - (i - 1) * ITEM_H)
    b:SetPoint("RIGHT", -4, 0)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("RIGHT", -4, 0)
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false)
    b.check = b:CreateTexture(nil, "OVERLAY")
    b.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    b.check:SetSize(16, 16)
    b.check:SetPoint("LEFT", 4, 0)
    b.icon = b:CreateTexture(nil, "OVERLAY")
    b.icon:SetSize(14, 14)
    b.icon:SetPoint("LEFT", 5, 0)
    b.icon:Hide()
    b:SetScript("OnClick", function(self) PickListItem(self.item) end)
    b:SetScript("OnEnter", function(self)
      if self.item and self.item.fileID then ShowFileTip(self.item.fileID) end
    end)
    b:SetScript("OnLeave", HideFileTip)
    -- The favorite star (its own button, so clicking it doesn't pick the track).
    local star = CreateFrame("Button", nil, b)
    star:SetSize(14, 14)
    star:SetPoint("RIGHT", -4, 0)
    star.tex = star:CreateTexture(nil, "ARTWORK")
    star.tex:SetAllPoints()
    star.tex:SetTexture(STAR)
    star:SetScript("OnClick", function(self)
      local it = b.item
      if it and it.fileID then ToggleFavorite(it.fileID) end
    end)
    star:SetScript("OnEnter", function(self)
      self.tex:SetAlpha(1)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(self.fav and "Remove from Favorites" or "Add to Favorites", 1, 1, 1)
      GameTooltip:Show()
    end)
    star:SetScript("OnLeave", function(self)
      self.tex:SetAlpha(self.fav and 1 or 0.45)
      GameTooltip:Hide()
    end)
    star:Hide()
    b.star = star
    list.buttons[i] = b
  end
  list.divider = list:CreateTexture(nil, "ARTWORK")
  list.divider:SetHeight(1)
  list.divider:SetColorTexture(GOLD_R, GOLD_G, GOLD_B, 0.3)
  list.divider:Hide()
  list.measure = list:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  list.measure:Hide()
  list.more = list:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  list.more:SetPoint("BOTTOMRIGHT", -8, 3)
  list.more:SetText("scroll for more")

  frame:SetScript("OnHide", function() list:Hide() HideFileTip() volumePanel:Hide() end)
  frame:SetShown(db.shown)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local DEV = "|cffff9933[dev]|r "

local function DevPrint(msg)
  print(GREEN .. "Minstrel|r " .. DEV .. WHITE .. msg .. "|r")
end

-- Developer mode: one chat line per area change, saying which music entry was used.
local lastKey
local function OnAreaChanged()
  Minstrel_Refresh()
  if not db.dev then return end
  local zone, sub, entry, fromSub = Lookup(true)
  local key = zone .. "|" .. sub
  if key == lastKey then return end
  lastKey = key
  local used = not entry and "|cffff5555no data|r" or (fromSub and "subzone entry" or "zone entry")
  local extra = (entry and entry.inside) and ", has Outside/Inside" or ""
  DevPrint(("%s > %s: %s%s"):format(zone, sub ~= "" and sub or "-", used, extra))
end

-- Everything useful for a bug report, in a few chat lines.
local function DevReport()
  local zone, sub, entry, fromSub = Lookup(true)
  local version = (C_AddOns and C_AddOns.GetAddOnMetadata(ADDON, "Version")) or "?"
  local gameVersion, build, _, interface = GetBuildInfo()
  local mapID = C_Map.GetBestMapForUnit("player")
  local h, m = GetGameTime()
  DevPrint(("Minstrel %s - game %s (%s), interface %s"):format(version, gameVersion or "?", build or "?", interface or "?"))
  DevPrint(("Zone: %q  Subzone: %q  Map ID: %s  Indoors: %s  Instance: %s"):format(zone, sub == ALL and (GetSubZoneText() or "") or sub,
    tostring(mapID), IsIndoors() and "yes" or "no", IsInInstance() and "yes" or "no"))
  DevPrint(("Music entry used: %s%s"):format(
    not entry and "none (no data for this place)" or (sub == ALL and "whole dungeon") or (fromSub and "subzone" or "zone"),
    (entry and entry.inside) and " (has Outside/Inside)" or ""))
  if entry and entry.beta then DevPrint("Unconfirmed (not shown to players): " .. entry.beta) end
  DevPrint(("Server time %02d:%02d - %s (day is %d:00 to %d:00)"):format(h, m, IsDay() and "day" or "night", db.dayStart, db.nightStart))
  if browseZone then
    DevPrint(("Window is browsing: %q / %q"):format(browseZone, browseSub or ""))
  end
  DevPrint(("Possible tracks now: %d"):format(#Candidates(trackItems)))
  DevPrint(("Shuffle: %s%s  (Music setting %s)"):format(shuffling and "on" or "off",
    radioFile and (", playing " .. (DATA.files[radioFile] or "?") .. " (" .. radioFile .. ")") or "",
    GetCVar("Sound_EnableMusic") == "0" and "off" or "on") .. (db.musicOnByUs and ", switched on by Minstrel" or ""))
  if selectedFile then
    DevPrint(("Selected: %s - %s (%d)"):format(TrackName(selectedFile), DATA.files[selectedFile] or "?", selectedFile))
  end
  if currentFile then
    DevPrint(("Playing sample: %s (%d)"):format(DATA.files[currentFile] or "?", currentFile))
  end
end

local lastMusicOn   -- the Music switch as last seen, to notice the player changing it

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, event, arg1, arg2)
  -- arg1 = isInitialLogin, arg2 = isReloadingUi: show on login and /reload,
  -- not on every loading screen. A second later, so it lands under the
  -- other addons' load messages, in the General chat tab (ChatFrame1).
  if event == "PLAYER_ENTERING_WORLD" and (arg1 or arg2) and db.loginHelp then
    C_Timer.After(1, function()
      local general = ChatFrame1 or DEFAULT_CHAT_FRAME
      general:AddMessage(GREEN .. "Minstrel:|r " .. WHITE .. "shows the music for where you are. Type /minst to see all settings and commands.|r")
      general:AddMessage(GREEN .. "Minstrel:|r " .. WHITE .. "click Play to shuffle this area's music and see each song's name, until you press Stop.|r")
    end)
  end
  if event == "CVAR_UPDATE" then
    -- Only the Music switch and Music volume matter; skip the rest.
    local name = arg1 and tostring(arg1):lower()
    if name and name ~= "sound_enablemusic" and name ~= "sound_musicvolume" then return end
    -- A volume change mid-fade that isn't one of the fade's own steps is the
    -- player's (Sound options): finish the fade at their volume.
    if fadePhase and name == "sound_musicvolume" then
      local v = tonumber(GetCVar("Sound_MusicVolume"))
      if v and not fadeSetValues[string.format("%.3f", v)] then
        FadeTakeVolume(v)
      else
        return                                   -- one of the fade's own steps: nothing to redraw
      end
    end
    local on = GameMusicOn()
    if on ~= lastMusicOn then
      lastMusicOn = on
      if expectMusic == on then
        expectMusic = nil                      -- Minstrel's own change
      elseif not on and (shuffling or currentFile) then
        -- The player switched Music off mid-song (key binding or Sound options):
        -- respect it and stop, instead of switching it back on for the next song.
        db.musicOnByUs = false
        Why("you switched the game's Music off")
        if shuffling then RadioStop() else StopSample() end
        UpdateDropdownText()
        UpdatePlayButton()
      end
    end
    UpdateMuteButton()
    return
  end
  if event == "PLAYER_LOGOUT" then
    -- Stop Minstrel's song so it can't outlive a /reload with nothing to stop it,
    -- and leave Music as the player had it.
    if fadePhase then FadeFinish() end   -- puts the player's volume back
    if nowPlaying then StopMusic() end
    if db.musicOnByUs then db.musicOnByUs = false SetGameMusic(false, true) end
    return
  end
  if event == "ADDON_LOADED" then
    if arg1 ~= ADDON then return end
    MinstrelDB = MinstrelDB or {}
    for k, v in pairs(defaults) do
      if MinstrelDB[k] == nil then MinstrelDB[k] = v end
    end
    db = MinstrelDB
    -- The game closed mid-fade (e.g. a crash): put the Music volume back.
    if db.fadeVolume then
      SetCVar("Sound_MusicVolume", db.fadeVolume)
      db.fadeVolume = nil
    end
    -- The game closed mid-song (e.g. a crash): put Music back as the player had it.
    if db.musicOnByUs then
      db.musicOnByUs = false
      SetGameMusic(false, true)
    end
    lastMusicOn = GameMusicOn()
    CreateUI()
    CreateMinimapButton()
    self:UnregisterEvent("ADDON_LOADED")
    self:RegisterEvent("PLAYER_ENTERING_WORLD")
    self:RegisterEvent("ZONE_CHANGED")
    self:RegisterEvent("ZONE_CHANGED_INDOORS")
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    self:RegisterEvent("PLAYER_LOGOUT")   -- also fires on /reload
    self:RegisterEvent("CVAR_UPDATE")
    -- Day/night can flip without an area change. Skipped while the window is hidden
    -- and nothing is playing at random (nothing would change).
    C_Timer.NewTicker(60, function()
      if (frame and frame:IsShown()) or shuffling then Minstrel_Refresh() end
    end)
  else
    OnAreaChanged()
  end
end)

---------------------------------------------------------------------------
-- Settings: one set of actions, used by both the settings window and the
-- /minst commands, so the two always agree.
---------------------------------------------------------------------------

local settings          -- the settings window (made the first time it opens)
local function UpdateSettings()
  if settings and settings:IsShown() then settings.refresh() end
end

local function SetWindowShown(v)
  db.shown = v
  frame:SetShown(v)
  Minstrel_Refresh()
  UpdateSettings()
end

local function SetLocked(v)
  db.locked = v
  Print(v and "Window locked." or "Window unlocked.")
  UpdateSettings()
end

local function ResetPosition()
  db.point = defaults.point
  frame:ClearAllPoints()
  frame:SetPoint(unpack(db.point))
end

local function SetHours(dayStart, nightStart)
  if dayStart > 23 or nightStart > 23 or dayStart < 0 or nightStart < 0 or dayStart == nightStart then
    Print("Hours must be 0 to 23, and different. Example: /minst day 6 18")
    return
  end
  db.dayStart, db.nightStart = dayStart, nightStart
  Minstrel_Refresh()
  UpdateSettings()
end

local function SetLoginHelp(v)
  db.loginHelp = v
  UpdateSettings()
end

local function SetDev(v)
  db.dev = v
  lastKey = nil
  Print("Developer mode " .. OnOff(v) .. "." .. (v and " Type /minst to see the developer commands." or ""))
  UpdateSettings()
end

-- Minimap button: the lute on the minimap's edge. Left-click shows or hides the
-- mini player, right-click opens the settings, drag it round the edge to move it.
local LUTE = "Interface\\AddOns\\Minstrel\\Media\\Lute"
local atan2 = math.atan2 or math.atan   -- WoW's Lua 5.1 has math.atan2
local minimapButton

local function PlaceMinimapButton()
  local angle = math.rad(db.minimapAngle or 225)
  local r = (Minimap:GetWidth() / 2) + 5
  minimapButton:ClearAllPoints()
  minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function SetMinimapShown(v)
  db.minimapHide = not v
  if minimapButton then minimapButton:SetShown(v) end
  UpdateSettings()
end

CreateMinimapButton = function()
  if minimapButton or not Minimap then return end
  local b = CreateFrame("Button", "MinstrelMinimapButton", Minimap)
  minimapButton = b
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(LUTE)
  icon:SetSize(18, 18)
  icon:SetPoint("TOPLEFT", 6, -6)
  if b.CreateMaskTexture then   -- round the square icon to fit the ring
    local mask = b:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    mask:SetAllPoints(icon)
    icon:AddMaskTexture(mask)
  end
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  b:SetScript("OnClick", function(_, button)
    if button == "RightButton" then ToggleSettings() else SetWindowShown(not db.shown) end
  end)
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local scale = Minimap:GetEffectiveScale()
      local cx, cy = GetCursorPosition()
      db.minimapAngle = math.deg(atan2(cy / scale - my, cx / scale - mx))
      PlaceMinimapButton()
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", function(self)
    -- Like other minimap buttons: below the button (above it in the lower half of
    -- the screen), growing away from the nearest screen edge.
    local x, y = self:GetCenter()
    local right = x and x > UIParent:GetWidth() / 2
    local top = y and y > UIParent:GetHeight() / 2
    GameTooltip:SetOwner(self, "ANCHOR_NONE")
    GameTooltip:SetPoint((top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT"), self,
      (top and "BOTTOM" or "TOP") .. (right and "LEFT" or "RIGHT"))
    GameTooltip:SetText(LABEL_GREEN .. "Minstrel|r")
    if nowPlaying then GameTooltip:AddLine("Now playing: " .. TrackName(nowPlaying), 0.4, 0.8, 0.4) end
    GameTooltip:AddLine("Left-click: Show / hide player", 1, 1, 1)
    GameTooltip:AddLine("Drag: Move", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Right-click: Settings", 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)

  PlaceMinimapButton()
  b:SetShown(not db.minimapHide)
end

local function CreateSettings()
  local f = CreateFrame("Frame", "MinstrelSettingsFrame", UIParent, "BackdropTemplate")
  f:SetSize(300, 330)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  Backdrop(f, 12, 0.92)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  tinsert(UISpecialFrames, "MinstrelSettingsFrame") -- Escape closes it

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText(LABEL_GREEN .. "Minstrel|r  Settings")
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -6, -6)

  local refreshers = {}
  local y = -38

  local function Section(text)
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h:SetPoint("TOPLEFT", 14, y)
    h:SetText(text)
    y = y - 18
  end

  local function Tip(owner, text)
    owner:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(text, 1, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end

  local function Check(label, tip, get, set)
    local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", 18, y + 3)
    local t = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    t:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    t:SetText(label)
    cb:SetHitRectInsets(0, -(t:GetUnboundedStringWidth() + 4), 0, 0)  -- the label is clickable too
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    Tip(cb, tip)
    refreshers[#refreshers + 1] = function() cb:SetChecked(get()) end
    y = y - 22
  end

  Section("Window")
  Check("Show the mini player", "Show or hide the small Minstrel window.\n/minst show",
    function() return db.shown end, SetWindowShown)
  Check("Show the minimap button", "The lute on the minimap: left-click shows or hides the player, right-click opens these settings.\n/minst minimap",
    function() return not db.minimapHide end, SetMinimapShown)
  Check("Lock its position", "Stop the window from being dragged.\n/minst lock",
    function() return db.locked end, SetLocked)
  local reset = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  reset:SetSize(120, 20)
  reset:SetPoint("TOPLEFT", 22, y - 2)
  reset:SetText("Reset position")
  reset:SetScript("OnClick", ResetPosition)
  Tip(reset, "Move the window back to the middle of the screen.\n/minst reset")
  y = y - 32

  Section("Chat")
  Check("Message in chat at login", "Two short tips in chat when you log in.\n/minst loginhelp",
    function() return db.loginHelp end, SetLoginHelp)
  -- Day/night hours (/minst day) and developer mode (/minst dev) are commands only.

  local foot = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  foot:SetPoint("BOTTOMLEFT", 14, 12)
  foot:SetPoint("BOTTOMRIGHT", -14, 12)
  foot:SetJustifyH("LEFT")
  foot:SetText("Every setting also works as a command, plus a few more. Type /minst for the list.")

  f:SetHeight(-y + 40)
  f.refresh = function() for _, r in ipairs(refreshers) do r() end end
  f:SetScript("OnShow", f.refresh)
  f:Hide()
  return f
end

ToggleSettings = function()
  settings = settings or CreateSettings()
  settings:SetShown(not settings:IsShown())
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

SLASH_MINSTREL1 = "/minst"
SLASH_MINSTREL2 = "/minstrel"
SlashCmdList.MINSTREL = function(msg)
  local cmd, rest = (msg or ""):match("^(%S*)%s*(.-)$")
  cmd = cmd:lower()
  if cmd == "" or cmd == "help" then
    ShowHelp()
  elseif cmd == "settings" or cmd == "config" or cmd == "options" then
    ToggleSettings()
  elseif cmd == "show" or cmd == "toggle" then
    SetWindowShown(not frame:IsShown())
  elseif cmd == "dev" then
    SetDev(not db.dev)
  -- Developer commands: only while developer mode is on.
  elseif (cmd == "where" or cmd == "play" or cmd == "stop" or cmd == "here") and not db.dev then
    Print("That's a developer command. Turn on developer mode with /minst dev.")
  elseif cmd == "here" then
    ReturnHere()
  elseif cmd == "lock" then
    SetLocked(not db.locked)
  elseif cmd == "minimap" then
    SetMinimapShown(db.minimapHide)
    Print("Minimap button " .. OnOff(not db.minimapHide) .. ".")
  elseif cmd == "loginhelp" then
    SetLoginHelp(not db.loginHelp)
    Print("Login message " .. OnOff(db.loginHelp) .. ".")
  elseif cmd == "stop" then
    Why("/minst stop")
    if shuffling then RadioStop() else StopSample() end
    UpdateDropdownText()
    UpdatePlayButton()
  elseif cmd == "play" then
    local id = tonumber(rest)
    if id then PlaySample(id) UpdatePlayButton() else Print("Usage: /minst play <fileID>") end
  elseif cmd == "day" then
    local a, b = rest:match("^(%d+)%s+(%d+)$")
    a, b = tonumber(a), tonumber(b)
    if a then
      SetHours(a, b)
      if db.dayStart == a and db.nightStart == b then
        Print(("Day music %d:00 to %d:00."):format(db.dayStart, db.nightStart))
      end
    else
      Print("Usage: /minst day <startHour> <nightHour>   (now " .. db.dayStart .. " " .. db.nightStart .. ")")
    end
  elseif cmd == "where" then
    DevReport()
  elseif cmd == "rename" then
    -- /minst rename <fileID> <new name>   (no name: back to the built-in one)
    local id, name = rest:match("^(%d+)%s*(.-)%s*$")
    id = tonumber(id)
    if not id then
      Print("Usage: /minst rename <fileID> <new name>. Hover a track to see its file ID. Leave the name out to undo.")
    elseif name == "" then
      db.titles[id] = nil
      Print(("Track %d is back to its built-in name: %s"):format(id, TrackName(id)))
    else
      db.titles[id] = name
      Print(("Track %d is now called: %s"):format(id, name))
    end
    Minstrel_Refresh()
  elseif cmd == "reset" then
    ResetPosition()
  else
    Print("Unknown command. Type /minst for help.")
  end
end
