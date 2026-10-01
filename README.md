# protect-the-baddie
roblox game development

## Maps

The five arenas (Neon Park, Beach Party, Glam Mall, Haunted Prom, Lava Rave) are built by code
at server start: `ServerScriptService.Server.Lib.ArenaBuilder` (layouts + dressing, one theme per
map), `Lib.ArenaNav` (enemy lanes + nav graph) and `Systems.MapBuilder`. `Workspace.World.Arenas`
in the place file is a baked preview of that code so Studio's edit mode shows the real maps;
edits made to it by hand are replaced when the server builds the world.

## Tools (`tools/`)

`src/` mirrors every script in `badie.rblx.rbxl`. Edit `src/`, then sync it back into the place.
Needs [Lune](https://github.com/lune-org/lune) 0.10.5+ and Python 3 with numpy + pillow;
[luau-analyze](https://github.com/luau-lang/luau/releases) on PATH enables the lint step.

- `tools/check.sh [--render]` - lint, sync `src/` into the place, re-bake the arenas, run the
  tests, validate every arena and walk simulated enemies through them (`--render` also writes
  preview images to `tools/out/`)
- `lune run tools/build extract` - refresh `src/` from the place (after editing in Studio)
- `tools/validate.py` - lane clearance, spawns, sightlines, ramps, connectivity, budgets
- `tools/simnav.luau` - enemies on every lane + hundreds of random drops, with the real ArenaNav
- `tools/render.py` - top-down / perspective preview renders of a dumped arena
