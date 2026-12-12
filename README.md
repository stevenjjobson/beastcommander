# Beast Commander

A round hunter pet bar for **World of Warcraft: Forever**. Your pet's portrait sits in the middle with health, focus and happiness rings, surrounded by its abilities, stance, movement and Mend Pet. It also has a care menu (feed, Beast Training, dismiss, revive) and a training panel beside Beast Training that shows every rank of your pet's abilities and where to learn the ones you're missing.

- Download: CurseForge (search "Beast Commander")
- Changes: [CHANGELOG.md](CHANGELOG.md)
- Settings: `/beastcommander` or `/bcmd`

## Building a release

`python tools/build_release.py` writes `release/BeastCommander/BeastCommander-<version>.zip` next to this folder, with the version from `BeastCommander.toc`. The `.pkgmeta` file lets the BigWigs packager build the same zip from this repository.

## Credits

- Pet sounds: see [media/sounds/CREDITS.txt](media/sounds/CREDITS.txt).
- Pet ability ranks (level, cost, effect) and the beasts that teach them: [Petopia Forever](https://www.wow-petopia.com/forever/). `TamingData.lua` is built from `Pet Abilities.txt` by `tools/make_taming_data.py`.
- Pet trainer locations: read at run time from [QuestieDB](https://github.com/Questie/QuestieDB) (GPL-3.0) when it's installed.
