# Texture credits

Every texture in `textures/` is drawn from scratch by `tools/make_textures.py`:

- `materials/*.png`: the 256 px set (Low textures).
- `materials/detailed/*.jpg`: the 1024 px set with normal maps and packed occlusion, roughness and metal maps (Medium textures and up), `python tools/make_textures.py --detailed`.
- `plants/atlas.png`: the leaf, petal and far-card shapes of the native plants (Build 64), `python tools/make_plants.py`, which draws them from scratch; no photo or field-guide drawing was used.
- `ground/shade.png`, `ground/height.png`: the close-up ground set, grass, earth, rock and sand in the four channels (Build 63, Medium textures and up), `python tools/make_textures.py --ground`.

None comes from elsewhere, so none needs a licence or credit. If a CC0 texture from ambientCG or Poly Haven is ever added, list it here with its name, licence and link.
