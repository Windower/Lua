# hovershot

Tracks Hover Shot stacks while the Hover Shot effect is active, and shows how far you've moved since your last shot.

Hover Shot's bonus grows when you move at least 1 yalm between ranged attacks (and ranged weapon skills). The display
shows:

    hovershot <stacks>: <distance> <OK>

- **stacks**: consecutive shots that counted. It resets to 1 when you didn't move far enough, and starts over on a new
  target, when the target dies, when you use Hover Shot again, when the effect ends, and when you zone.
- **distance**: yalms from where your last shot was fired (up to 9.9).
- **OK!**: you've stopped far enough away, and the game has been sent that position: the next shot counts.
- **OK?**: you're far enough, but still moving, or your stopped position hasn't been sent yet: wait before shooting, or
  it may not count (moving also interrupts your aim).
- nothing: you're not far enough yet.

The text is hidden during cutscenes.

## Commands

    //hovershot drag              toggles whether the text can be dragged
    //hovershot stroke [width]    toggles the text outline, or sets its width (0: off)
    //hovershot pos <x> <y>       moves the text

Command changes are saved per character, so log in first.

## Settings (data/settings.xml)

The text's own settings are the usual `texts` ones: `pos`, `text` (`size`, `red`, `green`, `blue`, `alpha`, and
`stroke`), `bg` and `flags`. Also:

- `StrokeWidth`: the outline width `//hovershot stroke` turns back on.
- `WaitColor` / `GoodColor`: the colours of `OK?` and `OK!` (`red`, `green`, `blue`; `alpha` is ignored for these).
