# Minstrel

**Ever wondered what that song was?**

Minstrel is a pocket music player for WoW Forever, built from the game's own soundtrack. It knows the music for wherever you're standing, from the zone down to the subzone, cave or dungeon. 

> **Select any track from the zone you're in or the rest of the world. Cycle through your favorite themes at your own pace, or let the radio play it on shuffle.**

No music files are included. Everything plays straight from the game's own files.

---

## Download/Install

**CurseForge App (easiest)**
1. Open the CurseForge app and make sure your game version dropdown at the top is set to **WoW Forever** (not Retail or Classic Era).
2. Search for **Minstrel** and click **Install**.
3. In-game, type `/reload` or restart WoW.

**Manual Install**
1. Download the `.zip` file from the **Files** tab at the top of this page.
2. Extract the **Minstrel** folder into your WoW Forever AddOns directory:
   `World of Warcraft\_forever_\Interface\AddOns\`
   *(Tip: In Battle.net, click the gear icon next to **Play** -> **Show in Explorer** to find your WoW folder quickly.)*
3. Make sure the path looks like `...\Interface\AddOns\Minstrel\Minstrel.toc` (not a folder inside another folder).
4. Restart WoW or type `/reload` in chat, and ensure **Minstrel** is enabled in your AddOns list.

---

## Features

- **What's playing in my zone?** Every zone's songs are listed, simply press Play and Minstrel takes over the music for the area you're in. Every song comes with its name and game file name, so you can add it to your own collection.
- **Radio/Shuffle** Minstrel picks the area's themes at random, the same way the game does, and keeps going: a new song when one ends, new music when you settle into a new area. Brushing past a subzone doesn't cut the song, and if the song fits the new spot it keeps playing. Day and night are kept apart, so at night you only hear night themes.
- **Favorites** Favorite any track and shuffle through a list of zone favorites anywhere in your journey.
- **The whole world's soundtrack** Click the zone name to browse the music of over 110 zones and 340 tracks. Each zone's main music comes first, with its subzones and caves folded underneath. Stand in Orgrimmar and listen to Elwynn.
- **Dungeons** Inside a dungeon you get all of its music together, boss rooms included, and Shuffle plays from all of it.
- **The Darkmoon Faire** Walk into the Faire and Minstrel switches to its music. You can also pick it from the zone list any time. More event tracks to come.
- **Controls** Control the game's own music volume with a simple click of a button through the mini-player.
- **Compact and versatile** The window fits seamlessly into the default UI and any custom UI, packed with buttons and features to musically enhance your journey.

---

## How it plays

Minstrel doesn't play over the top of the game's music. It plays through the game's own music player, on your Music channel, so its song **replaces** the zone music the same way a new zone's theme would. There's never two songs at once. Press Stop and the game's own music picks right back up.

Because it's the regular Music channel:

- The volume is your normal Music volume. Minstrel's slider and the game's Music slider are the same setting.
- Press Stop and the game's own zone music fades back in.
- If your game's Music audio is switched off, pressing Play switches it on so you can hear the song, and Stop switches it back off.

---

## How to use it

| Button | What it does |
|---|---|
| **Zone name** | Browse the music of any zone. While you're browsing, the return button next to it takes you back to where you are. |
| **Track box** | Shows how many tracks can play here ("Choose from 4 area tracks"), or "Now playing" and the song. Click it for the full list. |
| **Play / Stop** | Shuffles this area's music until you stop it, or plays the track you picked. "Shuffle" at the top of the track list does the same. |
| **Next** | Next song. With a track picked, the next one in the list. |
| **Speaker** | Hover for the Music volume slider. Click to mute or unmute. Mouse wheel changes the volume. |
| **Star** | Click a track's star to add it to Favorites, at the top of the zone list. |
| **Cogwheel** | Settings. |
| **Minimap button** | The lute: left-click shows or hides the player, right-click opens settings, drag to move it. |

---

## Commands

Type `/minst` (or `/minstrel`) for the full list.

| Command | |
|---|---|
| `/minst` | Help |
| `/minst settings` | Open the settings window |
| `/minst show` | Show or hide the window |
| `/minst lock` | Lock or unlock the window |
| `/minst reset` | Move the window back to the middle of the screen |
| `/minst minimap` | Show or hide the minimap button |
| `/minst day 6 18` | When day and night music start (server time) |
| `/minst rename <fileID> <name>` | Give a track your own name |
| `/minst loginhelp` | Turn the login tips on or off |

---

## FAQ

**Why does it say "Choose from 4 area tracks" instead of the song that's playing?**
WoW doesn't tell addons which zone song it's playing, so nobody can show that. Minstrel shows the tracks the game can pick from in that spot, for the current time of day. If you want the actual song name, press Play and let Minstrel play the music itself.

**Does it change my sound settings?**
Only the Music ones. The speaker's slider is your Music volume, the same setting as in the game's Sound options. During a fade Minstrel briefly lowers that volume and puts it back; if you move the slider mid-fade, your choice wins. And if Music is switched off when you press Play, Minstrel switches it on for you and back off when you stop (or log out, or reload). If the game crashes mid-song, it's switched back off the next time you log in. Nothing else is changed.

**Does it work on Retail or Classic?**
It's built for WoW Forever and uses Forever's music data. It won't show the right music anywhere else.

**Can I rename a track?**
Yes. Hover the track to see its file ID, then type `/minst rename <fileID> <your name>`, for example `/minst rename 53200 Orgrimmar Main Theme`. Your names are saved with your settings, so updates won't touch them. Leave the name out to go back to the original.

---

## Known issues

- Some buildings, like most inns, play music the game doesn't link to the area, so Minstrel can't show it.
- A few places have no music linked to them in the game data. For those, Minstrel uses the music of the matching building or the area around it. If one sounds wrong, let me know.
- Places with separate inside and outside music list both, because WoW can't reliably tell an addon when you're indoors.
- Some dungeon rooms (like Shadowfang Keep's courtyard) have their own battle music but no name, so an addon can't tell when you're in them. Their music is part of the dungeon's list.

---

## Bugs and ideas

Found a wrong track, a missing zone or a bug? Post it in the comments with the zone and subzone. If you can, turn on developer mode with `/minst dev`, stand in the spot, and paste what `/minst where` prints. It has everything I need to track it down.
