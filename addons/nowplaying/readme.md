# NowPlaying

Shows the title of the current music track as text on screen. Inspired by the now-playing display of the Orchestrion plug-in for Final Fantasy XIV.

This add-on was made using AI (Claude).

- Drag the text to move it. The position is saved.
- Where there is no music, it shows "None".
- In cutscenes, it shows the track or tracks named in the cutscene's script.
- Track names come from Windower's `res/music.lua`.

## Commands

    //np hide    turns the text off
    //np show    turns it back on

`//nowplaying` works too.

## Settings (data/settings.xml)

Font, size, colors and position (`center`, the middle of the text). `display` > `pos` is overwritten by the add-on.
A character's own section overrides `<global>`. Run `//lua reload nowplaying` right after editing.

Set `mountmuzzle` to `false` if you have the MountMuzzle add-on installed but don't load it. Otherwise NowPlaying
follows MountMuzzle's setting while you ride.

## Limits

- Loaded in the middle of a zone for the first time, it doesn't know about earlier music changes there.
- A cutscene with several tracks shows all of them, not necessarily in the order they play.
- Where a cutscene script names no track, the zone's music is shown.
