"""Make light, transparent versions of style/textures for the vector map.

Opaque photos become a relief: darker and lighter grains around the mean, so
the colours of the map style stay as they are.
Run inside the tools container: python3 vector/make_textures.py
"""
from pathlib import Path

from PIL import Image, ImageFilter, ImageOps, ImageStat

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "vector/web/textures"
# relief strength of opaque photos / opacity of transparent ones
RELIEF = {"asphalt": 0.10, "concrete": 0.55, "grass": 0.32, "gravel": 0.35,
          "sand": 0.40, "sett": 0.28, "woodchips": 0.40}
OPACITY = {"paving_stones": 0.45, "water": 0.4, "garden": 0.9, "wetland": 0.3}

OUT.mkdir(exist_ok=True)
for name, k in {**RELIEF, **OPACITY}.items():
    im = Image.open(ROOT / f"style/textures/{name}.png").convert("RGBA")
    if name == "grass":  # stock photo: keep the blades, drop large light spots
        grey = ImageOps.grayscale(im.convert("RGB"))
        flat = grey.filter(ImageFilter.GaussianBlur(25))
        grey = Image.blend(ImageOps.invert(flat), grey, 0.5)
    else:
        grey = ImageOps.grayscale(im.convert("RGB"))
    if name in RELIEF:
        mean = ImageStat.Stat(grey).mean[0]
        tone = grey.point(lambda v: 255 if v > mean else 0)
        alpha = grey.point(lambda v: min(255, int(abs(v - mean) * 2 * k)))
        im = Image.merge("RGBA", (tone, tone, tone, alpha))
    else:
        im.putalpha(im.getchannel("A").point(lambda v: int(v * k)))
    if max(im.size) > 512:
        f = 512 / max(im.size)
        im = im.resize((round(im.width * f), round(im.height * f)), Image.LANCZOS)
    im.save(OUT / f"{name}.webp", quality=80, method=6)
    print(name, im.size, (OUT / f"{name}.webp").stat().st_size // 1024, "KB")
