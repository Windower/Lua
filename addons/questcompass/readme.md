# Quest Compass

Writes where your character is and how far your quests are to files, for
[Quest Compass](https://github.com/DutchProcrastinator/quest-compass): a quest guide in a window of its own, on Windows
and Linux. It shows the next step, the map and the way there.

The add-on shows nothing in the game. You need the app to see anything; download it from the link above.

It is read-only towards the game: it sends no packets and no commands. It also makes no network connection. It reads
what the game client already knows, including some incoming and outgoing packets, and only writes files.

## Load

    //lua load questcompass

## Commands

    //qc              says whether your position was written yet (also //questcompass)

## Files

Everything is written to the add-on's `data` folder.

- `position.json`: zone, position, facing and game time, up to 5 times a second while it changes.
- `progress.json`: key items, inventory, quest and mission logs, finished cutscenes, teleporters, currencies.
- `profile.json` and `items.json`: your character's name, jobs, skills and what is in your bags.
- `menus-*.txt`, `teleports-*.txt`, `logs-*.txt`, `currencies-*.txt`: per character, what the game only sends now and
  then, so that reloading the add-on does not lose it.
