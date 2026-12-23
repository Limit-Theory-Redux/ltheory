# Pictures for pull requests and issues

Every picture a pull request, issue or comment shows lies on this one branch, `pr_media`. It holds no code and is
never merged into `main`.

| Folder | What it shows |
|---|---|
| `planets/` | Planets: terrain, water, air, clouds, rocks, snow |
| `effects/` | Weapons, shields, explosions, exhausts, travel effects, dust and storms |
| `rendering/` | Exposure, shadows, haze, antialiasing: what the renderer does to every scene |
| `ships-stations/` | Ships, stations, asteroids and gates |
| `interface/` | Map, menus, HUD |

Each piece of work has a folder of its own in its category: `effects/shields/glare.jpg`.

## Rules

- Add only. Never change, move or delete a picture that is linked somewhere; give a new version a new name.
- Never force-push: the history keeps older links alive.
- Link a picture by the commit that added it, so the link lasts:
  `https://raw.githubusercontent.com/Limit-Theory-Redux/ltheory/<commit>/<folder>/<work>/<picture>`
- No new `pr-media/...` branches.
