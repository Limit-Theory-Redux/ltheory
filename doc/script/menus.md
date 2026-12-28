# The menus

The menu's screens are full pages over the scene, in the look of the docked station's (`Docked/Style`). They fit any window: a page is laid out on 1920 x 1080 design pixels, scaled to the window and centred in it (`PageKit.context`).

| Screen | File |
|---|---|
| Main menu | `Views/MainMenu/Main.lua` |
| New Game, and its galaxy step | `Views/MainMenu/Newgame.lua`, `NewgameGalaxy.lua` |
| Load Game, and in a game Save and Load | `Views/MainMenu/Loadgame.lua`, `Views/Gameplay/Saves.lua` |
| Settings | `Views/MainMenu/Settings.lua`, its rows in `SettingsRows.lua`, the HUD's in `SettingsHud*.lua` |
| Credits | `Views/MainMenu/Credits.lua`, its names in `Config/Credits.lua` |
| Pause menu | `Views/Gameplay/Paused.lua` |
| Debug, with the [developer tools](dev-tools.md) on | `Views/Gameplay/Debug.lua`, its rows in `DebugRows.lua` |

(Under `script/UI/HmGui`.)

## Kinds of screen

**Scenic:** the main menu and the pause menu. A list of words on the window's left over the scene, with a line about the picked one under it. There is no panel, only a shade behind the list and one behind the keys at the lower edge (`PageKit.leftShade`, `footShade`). The list stays at the left edge in a wide window.

**Page:** everything else but the credits. A header with the title and the page's own tabs, one panel, a column beside it that says what the picked thing is, a footer with the page's buttons, and the keys at the lower edge.

The credits are a third kind: a title sequence over the scene, between the intro's cinema bars, one card to a group of `Config/Credits.lua`. It plays by itself; the arrow keys, the wheel, a click and the marks under it go from card to card, and Space holds it.

## The parts

All in `Components/MainMenu/Pages`.

- `PageKit.page` is a whole page: give it functions that add the header's tabs, the body, the side column and the footer. It draws the rest and hands each of them the keys pressed this frame.
- `PageKit.scenicList` is the scenic screens' list.
- `MenuRows` is a page's settings as rows: a toggle, a choice, a slider, checks, a button or a control of its own. The arrow keys pick and change them, and the page shows the picked one's help. A list can keep its first rows above the scrolled ones (`pins`), and a row can carry more than a label and a
  control: cells beside it, buttons of its own, a choice as joined buttons or one picked from its list alone.
  A row may add a picture of what it changes under its help (`picture`, drawn by `Render/PicturePreview.lua`: the menu's sky, or a test
  scene of that sky and a few ships, finished with the post effects, grade and tone curve in force).
- The screen setup (`Views/MainMenu/ScreenSetup`) shows once at a first start (`GameState.ui.screenSetupDue`), before
  the main menu, and from Settings > Graphics. Its two values fit the finished picture to the screen as it is
  presented (`res/shader/include/screen_fit.glsl`); the interface and photos saved in photo mode stay as they are.
- `SavesPage` is the table of saved games. The main menu's Load Game and the game's Save and Load are the same page.

Questions and dialogs over a page are the older widgets (`UIComponent.Menu*`, `Styles/MenuStyle`), in the same colours. While one is open, or a choice's list is, the page takes no keys and no clicks (`args.blocked`, `PageKit.coverPage`).

## Keys

Enter is always the page's main action (Start, Load, Save) and never a row's. Escape goes back, or closes what is open. Up and down pick, left and right change, Space switches a toggle or opens a choice's list, Q and E go through a page's tabs. On a gamepad the D-pad picks and changes, A is Enter, B goes back and the shoulder buttons go through the tabs. An open list, a dialog and a text field each take Escape for themselves first.

## A new setting

1. Give it a default and a group in `Shared/UserSettings.lua`.
2. Add its row to `SettingsRows.lua`, with one sentence of help.

It is then shown, searched, saved, undone and reset like the others.

## Behind the main menu

`PlanetEdgeShot` films a planet of the menu's star system from its night side: dark on the left, where the list is, with the sunlit edge down the middle. It drifts a little and stays. Its measures are `Config.render.cinematic.edge`. After the [intro](intro.md) it is the intro's own planet and the camera moves there without a cut; otherwise the director picks one with air and without rings.

After a while without input the menu fades and the camera films the rest of the system, shot after shot (`Views/MainMenu/Background`, `CinematicDirector:setRoaming`).

Two things keep the sky's clouds and stars in view there, though the picture looks not far past the star:

- **The haze is thin.** The space haze glows round the star, and behind the menu that glow would lie over the whole sky. So both of the menu's films have a small share of the player's Space Haze (`Config.render.cinematic.attractLook.haze`, `RenderCoreSystem.spaceHazeShare`). The game and its photo mode have all of it.
- **The exposure is open space's.** The planet's dark side fills half of the menu's own shot, and the automatic exposure would brighten the picture for it until the sky is pale (`ExposureManager:exposeAsSpace`).

## Testing

`UI/MenuPagesTest` opens every page at several window shapes and saves a picture of each. It changes every setting through its row and checks that it is saved, read back, undone and reset, and it presses the keys above.
