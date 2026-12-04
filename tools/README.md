# Building Minstrel's music data

`Data.lua` is generated. Don't edit it by hand: rebuild it from the game's own tables.

1. Export these WoW Forever client tables to CSV into one folder (wago.tools works):
   `AreaTable`, `ZoneMusic`, `SoundKitEntry`, `ZoneIntroMusicTable`, `WMOAreaTable`.
2. Add the community `listfile.csv` (`fileID;path` per line) to the same folder, so tracks get
   names instead of `File 123456`.
3. Run `python3 tools/build_data.py <that folder>`, then `/reload` in game.

`track_lengths.csv` holds each track's length in seconds, measured from the exported music
files. Random play uses it to know when a song has ended. New tracks without a length still
play, but random play only moves on from them when the game reports the sound has stopped.

Only file IDs, names and lengths go into the addon. No audio and no game tables are shipped.
Notes on the rules behind the data (beta entries, duplicates, manual fixes) are in CLAUDE.md.
