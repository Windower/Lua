# Quest Companion

A quest and mission guide inside Final Fantasy XI: the step you are on, its place on the game's own map, and the
way there with the teleporters you have. Progress is read from your quest logs, key items, inventory and cutscenes.

    //lua load questcompanion

The window opens once your character is in a zone. `//qcm` shows it, `//qcm off` closes it.
All commands and pages: <https://github.com/DutchProcrastinator/quest-companion>

- Read-only: it injects and sends no packets and opens no network connection. It sends nothing to the game, except a
  Superwarp command when you click its button. When you click its FastCS button, it has Windower unload or load
  that add-on.
- Only a small part of the quests and missions have been tried in the game. A step can be wrong or incomplete.
- Windower and add-ons are third-party tools, which Square Enix's terms do not allow. Use it at your own risk.

## Credits
The release on GitHub also has BG Wiki's words for each step and lists of items not to sell. Positions come
from [LandSandBoat](https://github.com/LandSandBoat/server) and walking lines from
[xiNavmeshes](https://github.com/LandSandBoat/xiNavmeshes). Teleporter menus as in
[Superwarp](https://github.com/AkadenTK/superwarp), Records of Eminence locks from
[Chronicle](https://github.com/jintawk/ffxi-chronicle). Written with AI (Claude).
