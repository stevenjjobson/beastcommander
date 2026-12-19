# Beast Commander

## 0.27.2

- Training panel stats: Stamina shows what training adds but no total, since the game reports 0 for all of a pet's stats (it showed a total of 0). Resistances show the effective value, as Blizzard's pane does. /bcmd petstats lists every stat index with its name.

## 0.27.1

- The Feed Pet button's bag scan reads only item IDs: it made a new table for every bag slot each time your bags changed (60% of what Beast Commander allocated in a 5-minute /bcmd mem count).
- /bcmd mem also counts which parts of Beast Commander allocate memory (what the garbage comes from): the first time it starts counting, the next time it lists the biggest and stops. No cost while not counting.
- Far less garbage (ModPerf: 41 of 43 MB was garbage): the rings no longer ask the game for a new colour for each of their 60 pieces. Each piece's alpha comes from a number curve, which leaves nothing to collect, and health takes a single colour lookup for all its pieces. The pet's focus is hidden from addons even out of combat on Forever, so this is the path the focus ring always takes.
- The focus ring and slice shading repaint only for focus changes: the pet's happiness is a power too and drains all the time, which repainted them ten times a second with nothing happening. QuestieDB's name index is built in smaller steps (100 names a frame), and the training panel's refresh is split into named parts for /modperf.
- Lighter still (from a ModPerf run: the focus ring cost about 5 ms a repaint, and 13 of 15 MB was garbage): the health and focus rings paint from plain numbers whenever the game gives them, repainting only the pieces that change, and use the game's 60 colour lookups only while the numbers are hidden in combat. A burst of pet bar updates rescans the training panel once. Every timer, frame script and hook now runs under a named part for /modperf.
- For testing: with the ModPerf dev addon installed, /modperf shows Beast Commander's time by part (each event handler as "<file>: <event>", plus the ring's health, focus and cooldown repaints, range check, 2-second repaint, cooldown countdown, Bestiary model, the training panel's marks, resize and QuestieDB name index). Without ModPerf nothing changes. /bcmd mem shows Beast Commander's memory before and after clearing garbage.
- Lighter in a fight: the health and focus ring repaints at most ten times a second however many health, focus and cooldown events come (each repaint asks the game for 60 colours), a health change no longer repaints the focus ring too, ability focus costs are remembered until the pet's abilities change, the range check rests while the ring is hidden or there's no live pet or nothing to attack, and the ring only listens to its pet's flag changes.
- Settings: a Test button beside "Sound when your pet gets hungry" plays the sound for the pet you have out.
- The Bestiary's lists no longer show scrollbars; scroll them with the mouse wheel.
- New: a pet stats column in the Beast Training panel, just under the top bar and running down beside the ability and its rank table: health, armor, stamina and the five resistances, with what training adds (grey) and what the selected rank of Great Stamina, Natural Armor or a resistance would add (green) next to each name and the total on the right. A "Pet stats" check box at the right of the top bar shows or hides it; the beast list always starts below it. /bcmd petstats prints what the game reports.
- The top bars, bottom bars and the gaps between the panes of the training panel and the Bestiary keep Blizzard's own frame colour; your background now fills only the panes.
- Fix: the hungry sound no longer plays when your pet dies or is revived (dying costs happiness, which looked like hunger).
- New: learning badges. While your pet knows a rank you haven't learned yet (you learn it when your pet uses it), that ability's slice on the ring shows a small book, and its tooltip says what you're learning (abilities not on the ring badge the portrait). When you learn it, the slice shows a green check for a moment and chat tells you, with a reminder that you can switch back to your usual pet once nothing's left. /bcmd learning opens a small box listing them.

## 0.27.0

- New: the Bestiary. Tameable beasts by family (rares only, or every beast that teaches a rank), by level, with a turning 3D model, level, where it is with a Map pin, what the family eats and the abilities it can learn (its own in gold), and the ability ranks it teaches (new for you, or already known). Open it from the training panel's "Bestiary" button, the new fifth button on the ring's fly-out (right-click the bottom slice), or /bcmd bestiary. Rares, models and spawns need QuestieDB.
- Training panel: pointing at a beast in the taming list shows its tooltip with its 3D model.
- Models load for every beast, not just the first: the game keeps reporting the previous model until the new one arrives, so the browser now waits for a new one (and remembers each beast's look, so it shows at once next time). The bestiary window and its fly-out button use the Beast Commander logo.
- Bestiary: picking a family opens its first beast; the abilities are listed one per line with their icon and what they do (the ranks the beast teaches, then everything its family can learn); no more "1-20 of 48" line.
- Bestiary details: name, family and level on one line at the top (the level in red when it's above yours), its diet under them (both on a shaded strip), then the model, then the zone and Map buttons on a strip of their own; the abilities list gets the space the "tame at level" line used.
- Bestiary header: filters for Rares only, Can tame now (at or below your level) and New ranks (teaches a rank you don't know), sorting by level, name or zone (nearest zones first) in the middle, and a search box for names and zones on the right. The bottom bar is slimmer and its Petopia and QuestieDB names are links to copy.
- Bestiary: resize it from the bottom-right corner (the size is remembered); the beast list, details and 3D model grow with it (the mouse wheel over the model zooms), the family list is narrower (your pet's family in blue), and the bottom bar's thanks sit centred. The link copy boxes (here and in the training panel) no longer close when you click the link again; they have a close button.
- Bestiary: takes Beast Commander's look: the ring's background texture, opacity and brightness behind it, and your pet colour for its strips, selections and scrollbars. It follows the settings as you change them, while it's open.
- Bestiary: the beast list and the abilities list share one slim scrollbar style, shown only when there's more than fits; the mouse wheel and the bar work the same in both.
- Hungry sound: a new "Repeat every" box in the settings (default 60 seconds) plays it again while your pet isn't happy, out of combat; 0 plays it only when happiness drops.
- Settings: "Pet colour tint" is replaced by background Opacity (20-100%) and Brightness (40-160%), for the ring, the Bestiary and the training panel; /bcmd opacity and /bcmd brightness do the same.
- Training panel: takes the same look as the ring and the Bestiary: your background, opacity and brightness behind it, and your pet colour for its selections, training points bar, link boxes and the outlines on Blizzard's list. Both windows follow setting changes while open.
- Training panel: drag its outer corner to resize it (it stays docked by its top to Blizzard's window, and the size is remembered; double-click the corner for the default size, matching Blizzard's window). Wider grows only the details side, with the beast grid's Beast and Zone columns sharing the room; taller shows more abilities and more beasts.
- Moving the ring (Edit Mode or settings open): the blue outline sits under the slices, so larger slices for abilities you press cover it.
- New file: restart the game fully after updating (a /reload isn't enough).

## 0.26.1

- Training panel: beasts from Petopia's lists now have Map buttons too, pinning one of the beast's spawns in the zone Petopia names (found in QuestieDB, when it's installed). The first time the panel opens after logging in, the pins appear after a moment while QuestieDB indexes creature names.
- Beasts inside a dungeon or raid pin its entrance. Names whose capitals differ between Petopia and the game (Rak'Shiri) are still found.
- The taming grid marks a dungeon or raid zone with the map's dungeon or raid icon instead of "(Dungeon)".
- Taming finds: when a beast you tamed knew a rank that Petopia doesn't list it for, a "Report finds" button appears in the training panel's bottom bar. It gives a short report to copy and paste on the Beast Commander Discord, so the find can be added for everyone. (English clients only, since Petopia's names are English.)
- Finds that check out ship in TamingExtra.lua (built from tools/taming_finds.txt by tools/make_taming_extra.py, which takes the report lines as they're pasted). The panel lists them after Petopia's beasts, marked with a blue *, with a map pin where they were tamed.

## 0.26.0

- Your pet lets you know when it's getting hungry: when its happiness drops, it plays a sound for its family, at most once a minute. Every family has one: bats chirp, bears growl, boars grunt, birds of prey hoot or cry, carrion birds call, cats roar, crabs click, crocolisks chirp, foxes call, gorillas roar, hyenas laugh, raptors screech, scorpids click, spiders squeak, tallstriders squawk, turtles and wind serpents hiss, wolves whimper.
- New setting: "Sound when your pet gets hungry" (on by default). Ticking it plays your pet's sound.
- Fixed: a new pet's ring showed its commands (Assist, Defensive, Passive ...) in the ability slices; they're filled only with real pet abilities now.
- Fixed: with no training points, the text beside the training points bar ran into the ability list.
- New sound files: restart the game fully after updating (a /reload isn't enough).

## 0.25.0

- Training panel: abilities from a pet trainer (Great Stamina, Natural Armor, Growl, resistances) list the pet trainers who serve your faction, nearest first, with a map pin to each. This needs QuestieDB installed (Beast Commander reads it while you play); without it the panel says to install it.
- Training panel: an ability your pet can't learn shows which families can (up to four in full, wrapping onto two lines, for example "Bat, Bird of Prey, Carrion Bird, Wind Serpent" for Dive) instead of "Not for your cat".
- Training panel: the line with the selected rank and its cost is gone (the rank table and the training points bar show both), so the rank table moves up.
- Fixed: a Lua error in the training panel once a map pin was set (the pin's position has no GetXY).
- Training panel: a Map button pins the spot and opens the world map there. While a row's spot is pinned its Map button turns green (click to open the map again) and an Unpin button shows beside it.
- Training panel: the ability list sits in its own inset, from under the title bar to the bottom bar, with edges matching the window's; the details sit in the inset beside it.

## 0.24.4

- Training panel: wider, and the beasts that teach a rank are a grid (beast, family, level, zone). Click a column heading to sort by it; Zone sorts nearest you first.
- Training panel: the list on the right has every pet ability, with Known / Unknown / Both tabs (known = you know a rank of it, or your pet has it). Abilities your pet's family can't learn are greyed and say which families can.
- Training panel: your pet's name leads the top line (then level, family and loyalty). The training points bar is clearer: free, used and total on the bar, and the rank you've selected shows in blue with what you'd have left. The ability list reaches up to the title bar, so more abilities fit.
- Training panel: Beast Commander's logo in the portrait circle. What an ability does now sits beside its icon, under its name, in place of the pet-rank and Blizzard's-list line, so the rank table moves up.
- Training panel: Sonic Blast has its icon, and the panel now knows which of its ranks you've learned.
- Training panel: titled Beast Commander; its bottom bar thanks Petopia Forever, and clicking it gives the link to copy.

## 0.24.3

- Training panel: the beasts that teach a rank are ordered nearest you first (by zone, then by how close their level is to yours), and the list scrolls with the mouse wheel. It uses the space under the rank table, so abilities with fewer ranks show more beasts. Beasts above your level show their level in red.
- Training panel: the "Where to tame (Petopia)" button is gone; the list now has the beasts itself.

## 0.24.2

- Choose your pet's four abilities on the ring: drag an ability from the pet spellbook onto an ability slice and it takes that place, on your pet's bar too (so its cooldown shows). Out of combat only: the game doesn't let the pet's bar change in combat.
- Shift-drag an ability slice onto another to swap the two (out of combat).

## 0.24.1

- Dash always has its own slice when your pet knows it, on its bar or not, so its cooldown shows there. The four ability slices are for the pet's other abilities: when its bar holds Dash plus three others, the fourth comes from its spellbook (a cat's Prowl was left out). An ability that isn't on the pet's bar is cast by name; its cooldown can't show.

## 0.24.0

- Training panel: every rank of every ability now shows its level, cost and what it does, including ranks you haven't learned yet and Forever's new abilities (which cost 0 TP).
- Training panel: "Learn rank N by taming" lists the beasts that teach the selected rank, with their level and zone, nearest your level first. Beasts you tamed yourself come first, with a map pin. Hover the heading for the full list.
- Ability and beast data from Petopia Forever (wow-petopia.com/forever).
- New file: restart the game fully after updating (a /reload isn't enough).

## 0.23.4

- Training panel: ranks you know now come from the game itself, not from your pet's ranks in Beast Training's list. A new pet's rank was being recorded as learned by you, so "Learning" never showed; wrongly recorded ranks are dropped.

## 0.23.3

- Training panel: a rank your new pet has but you haven't learned yet now says "Learning" (gold) in the rank table, "Learning rank N" in the list, and "You learn it when <pet> uses it" above the table, instead of "Pet has it" on one side and "Tame to learn" on the other.
- A rank that costs 0 TP (Growl) shows as teachable even when your pet has no training points, instead of "Needs 0 TP".
- With no training points, the bar says they come as loyalty grows.

## 0.23.2

- Training panel: the rank table's costs now match the list beside it. A pet that already has a lower rank pays only the difference, and the panel had been saving those cut-price (or 0) costs as each rank's cost, then showing them for your next pet. Ranks on offer now show what this pet pays; others show the full cost. Costs saved by earlier versions are cleared once.

## 0.23.1

- Releasing your pet in combat now turns the portrait into the taming button, as it does out of combat. Beast Commander took the pet vanishing mid-fight for a death and offered Revive Pet.
- In combat, with no pet out, a click on the portrait tries Call Pet, then Revive Pet, then Tame Beast (the clicks can't change until combat ends, so they cover all three), and right-click lays Freezing Trap.
- The stable's record of your current pet only counts at a stable master, so a pet you just released isn't taken as still yours.
- The portrait's tooltip with no pet out says "Click: Call Pet" (or Revive Pet).

## 0.23.0

- Pet debuffs: a small bar attached to the ring shows your pet's debuffs, with countdowns, stacks and a border coloured by type (magic, curse, disease, poison). Hover one for its tooltip. The button at the ring end folds it to a count. It hides while your pet has none.
- Settings: "Debuff bar" places it every 45 degrees around the ring (top, top right, right ... top left) or turns it off. While Edit Mode or the settings are open it shows sample icons so you can see where it sits.
- Pet buffs are listed on the portrait's tooltip, with time left. In combat the game hides their details, so the tooltip just counts them then.
- New file: restart the game fully after updating (a /reload isn't enough).

## 0.22.1

- Training panel: the selected ability's lines are outlined in gold in Blizzard's Beast Training list whenever they're in view, and the panel says which lines they are ("Blizzard's list: 15, 34"). Blizzard's list can't be filtered by ability, so this shows you where to scroll.

## 0.22.0

- Training panel: uses Blizzard's own window frame (title bar, round pet portrait, inset), so it matches the Beast Training window beside it.
- Training panel: the rank details are now on the left, next to Blizzard's window, and the ability list on the right. Your pet's model sits behind the details.

## 0.21.3

- Training panel: only your pet's own rank shows as "Pet has it" (green). Lower ranks now say whether you know them, instead of all showing as known once your pet has a higher one.

## 0.21.2

- Training panel: removed the All / Can teach / Missing tabs; the list shows every ability, one row more.

## 0.21.1

- Training panel: the same height as Blizzard's Beast Training window, and wider, with the ability list back on the left (a dot per rank, what you can do next, and All / Can teach / Missing). Click an ability there, or select a rank in Blizzard's list, to see its ranks on the right. Your pet's model sits behind that side.

## 0.21.0

- Training: Beast Commander's training window is now a panel docked beside Blizzard's Beast Training window. Blizzard's window teaches (Forever only lets Blizzard's own window teach reliably); the panel follows the ability you select there and shows every rank's level, cost and state, the training points you'd have left, and the beasts that teach it, over a view of your pet.
- Beast Training no longer changes your trainer filters. If 0.20.8–0.20.11 left Blizzard's list showing only available lines, the "unavailable" filter is turned back on once.
- Removed the Teach button and "Blizzard's window" button.

## 0.20.11

- Training window: reads Beast Training's lines only once every trainer filter has changed, so a rank on offer (like Bite 5) no longer shows as "You know it". After a /reload with the window open, your trainer filters go back to Blizzard's defaults instead of staying cut down.

## 0.20.10

- Training window: the first Beast Training after logging in or /reload makes Blizzard's hidden list tall too (0.20.9 missed that one), so Teach finds every rank.
- Clearer wording: a rank you've learned that your pet doesn't have says "You know it" instead of "Known".

## 0.20.9

- Training window: Teach is one click again. Blizzard's hidden trainer list is made tall enough for every rank just before Beast Training opens, so each rank is there to teach.

## 0.20.8

- Training window: teaching is two clicks. "Select rank N" picks the rank in Blizzard's trainer (hidden behind the window), then the button turns into "Teach rank N · TP". Blizzard's hidden list is cut to the ranks you can teach right now, so each one is always there to pick; your own trainer filters come back when you close it.

## 0.20.7

- Training window: Teach selects the rank in Blizzard's trainer by clicking its own line, then teaches on the next click. If it still can't, the chat line says why.

## 0.20.6

- Training window: after you teach, it updates by itself (the rank shows as known, your training points go down, and Teach moves on).

## 0.20.5

- Training window: Teach tried pressing Blizzard's own Train button for you, since on Forever only it may teach. (It never managed to select the rank there; replaced by the panel in 0.21.0.)
- If the game ever blocks one of Beast Commander's actions, a chat line says which.

## 0.20.4

- Training window: Teach picks the highest rank your pet has the training points for. A rank it can't pay for says "Needs 13 TP" instead of offering a Teach button that fails.
- Click a rank in the rank table to teach that one instead (for a cheaper rank, say).

## 0.20.3

- Training window: the Teach button follows what Beast Training itself offers, so it now teaches the highest rank you can (for example Bite 5 straight from 3) instead of saying the next rank can't be taught.
- `/beastcommander train` lists how the game reports your Bite lines, for bug reports.

## 0.20.2

- The training window now opens on WoW Forever, where Beast Training uses the trainer window rather than the old craft window. Teaching works from it too, and pet trainers in town still get Blizzard's window.

## 0.20.1

- The training window recognises Beast Training more reliably, and catches its own errors instead of failing silently.
- If Beast Training opens without the training window, a chat line says what the game showed instead, to send to the author. `/beastcommander train` shows the same.

## 0.20.0

- New training window. Beast Training (from the care menu or the spell) opens Beast Commander's own window instead of Blizzard's:
  - Every ability your pet can learn, with a dot per rank: what your pet knows, what you can teach, and what you still need to learn.
  - Filters for "Can teach" and "Missing".
  - Every rank's pet level and training point cost, including ranks you haven't learned yet. Hover a rank to see what it does.
  - Teach with one click. Hovering Teach shows your training points after.
  - Beasts you tame are remembered with the abilities they knew and where you found them, with a map pin. A Petopia link lists every beast that teaches each rank.
- Untick "Use Beast Commander's training window" in the settings to get Blizzard's window back, or click "Blizzard's window" for one time.

## 0.19.1

- The ring hides while you're on a flight path and comes back when you land.

## 0.19.0

- No pet at all (released, or never tamed): the portrait becomes a taming button. Click for Tame Beast, right-click for Freezing Trap. It shows your target's portrait when it's a beast you can tame, and the tooltip says whether you can.
- While Tame Beast channels, the ring around the portrait fills up in gold.

## 0.18.2

- With no pet out, the portrait still shows your current pet, faded (click to call it), with Revive Pet over it if it died.
- Swapping pets at a stable master shows the new pet's portrait straight away, before you call it.

## 0.18.0

- With no pet out, the outer ring hides and only the portrait shows (click it to call or revive your pet).
- Lone Wolf: with the talent and no pet out, the whole ring hides. A new setting, "Show the ring with Lone Wolf", keeps the portrait showing.
- Newly trained pet abilities now show on the ring straight away, without a reload.

## 0.17.3

First public release.

- Round pet bar: portrait with health, focus and happiness rings, four ability slices, movement, stance and a Mend / Revive / Call slice that follows your pet's state.
- Ability slices show cooldowns, darken without focus, wash red when your pet is out of range, and glow when autocast is on.
- Dash gets its own slice when your pet knows it but doesn't have it on its bar.
- Care fly-out on the bottom slice: feed (best food picked for you, or your choice), Beast Training, Dismiss Pet, Revive Pet.
- Portrait tooltip with experience, loyalty, diet, happiness and a learned feeding timer.
- Settings: hide Blizzard's pet bar and pet frame, background, tint, size, larger slices for abilities you press.
