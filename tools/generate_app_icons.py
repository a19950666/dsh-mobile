"""Generate original DSH 随行 launcher assets. Requires Pillow."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1] / "harmony"
SIZE = 1024


def lerp(a, b, t):
    return int(round(a + (b - a) * t))


def gradient(top, bottom):
    image = Image.new("RGB", (SIZE, SIZE), top)
    pixels = image.load()
    for y in range(SIZE):
        t = y / (SIZE - 1)
        for x in range(SIZE):
            u = x / (SIZE - 1)
            mix = min(1.0, max(0.0, t * 0.82 + u * 0.18))
            pixels[x, y] = (
                lerp(top[0], bottom[0], mix),
                lerp(top[1], bottom[1], mix),
                lerp(top[2], bottom[2], mix),
            )
    return image.convert("RGBA")


def foreground():
    image = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    # One calm blue tile is not painted here: the launcher owns the mask.
    # A friendly, slightly tilted phone with a confirmation check and a sync wave.
    white = (255, 255, 255, 248)
    mint = (119, 244, 211, 255)
    soft_white = (218, 233, 255, 210)
    phone = (314, 224, 646, 816)
    draw.rounded_rectangle(phone, radius=86, outline=white, width=42)
    draw.line([(366, 325), (516, 325)], fill=soft_white, width=22)
    # Confirmation check, drawn as one rounded polyline.
    points = [(394, 508), (472, 586), (580, 456)]
    draw.line(points, fill=mint, width=48, joint="curve")
    for x, y in points:
        draw.ellipse((x - 24, y - 24, x + 24, y + 24), fill=mint)
    draw.ellipse((451, 710, 503, 762), fill=soft_white)
    # Two descending/ascending sync arcs to the right of the phone.
    draw.arc((620, 318, 884, 704), start=-48, end=48, fill=mint, width=40)
    draw.arc((690, 400, 816, 640), start=-52, end=52, fill=(164, 213, 255, 235), width=32)
    return image


def main():
    bg = gradient((11, 29, 67), (44, 97, 219))
    fg = foreground()
    composite = Image.alpha_composite(bg, fg).convert("RGB")
    targets = [
        ROOT / "AppScope" / "resources" / "base" / "media",
        ROOT / "entry" / "src" / "main" / "resources" / "base" / "media",
    ]
    for target in targets:
        target.mkdir(parents=True, exist_ok=True)
        bg.convert("RGB").save(target / "background.png", optimize=True)
        fg.save(target / "foreground.png", optimize=True)
        composite.resize((512, 512), Image.LANCZOS).save(target / "startIcon.png", optimize=True)
    (ROOT / "tools").mkdir(exist_ok=True)
    composite.resize((256, 256), Image.LANCZOS).save(ROOT / "tools" / "app_icon_preview.png", optimize=True)
    print("Generated launcher assets in", ROOT)


if __name__ == "__main__":
    main()
