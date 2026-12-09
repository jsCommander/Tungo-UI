#!/usr/bin/env python3
"""Size the shared frog image for Qt IFW; Pillow is only needed to regenerate art.

The source is the same complete transparent frog used by the app icon export.
The setup builder uses checked-in PNGs and does not depend on Pillow/Godot.
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


UI = Path(__file__).resolve().parents[2]
OUTPUT = UI.parent / "packaging/linux/setup"


if __name__ == "__main__":
    mascot = Image.open(UI.parent / "branding/frog-chill-transparent-1024.png").convert("RGBA")
    mascot = mascot.crop(mascot.getbbox())
    for scale, suffix in ((1, ""), (2, "@2x")):
        # 112 px instead of the mockup's 170 px, with space below the page list.
        image = Image.new("RGBA", (200 * scale, 138 * scale))
        frog = mascot.copy()
        frog.thumbnail((112 * scale, 92 * scale), Image.Resampling.LANCZOS)
        image.alpha_composite(frog, ((image.width - frog.width) // 2, 20 * scale))
        image.save(OUTPUT / ("mascot" + suffix + ".png"))

        wordmark = Image.new("RGBA", (200 * scale, 56 * scale))
        font = ImageFont.truetype(
            str(UI / "assets/ui/fonts/RobotoMono-Variable.ttf"), 25 * scale
        )
        font.set_variation_by_name("Bold")
        ImageDraw.Draw(wordmark).text(
            (12 * scale, 10 * scale), "TunGo", font=font, fill="#edf0f3"
        )
        wordmark.save(OUTPUT / ("wordmark" + suffix + ".png"))
