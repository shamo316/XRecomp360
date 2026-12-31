"""Draws the picture for the PS5 library: what the game has, and on wish its name in large letters (GameTile of the Mac app)."""
import io, os

SIDE = 512
FONTS = (os.path.join(os.environ.get("SystemRoot", "C:/Windows"), "Fonts", "arialbd.ttf"), "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", "/System/Library/Fonts/Supplemental/Arial Bold.ttf")


def draw(title, picture, icon, target, named):
    """Without a picture the name is always there, because the tile would be empty."""
    from PIL import Image, ImageDraw, ImageFilter, ImageFont

    def opened(data):
        try:
            return Image.open(io.BytesIO(data)).convert("RGB") if data else None
        except Exception:
            return None

    def fill(image):
        scale = max(SIDE / image.width, SIDE / image.height)
        image = image.resize((round(image.width * scale), round(image.height * scale)), Image.LANCZOS)
        left, top = (image.width - SIDE) // 2, (image.height - SIDE) // 2
        return image.crop((left, top, left + SIDE, top + SIDE))
    picture, icon = opened(picture), opened(icon)
    if not named and (picture or icon):
        fill(picture or icon).save(target, "PNG")  # the small one looks soft, but it fills the tile like every other game's picture
        return
    canvas, area = Image.new("RGB", (SIDE, SIDE), (15, 20, 36)), (28, SIDE - 56, 28)  # from the top, height, left
    if picture:
        canvas = fill(picture)
        shade = Image.new("L", (1, SIDE), 0)
        for y in range(SIDE - 300, SIDE):
            shade.putpixel((0, y), round(230 * (y - SIDE + 300) / 300))
        canvas.paste((0, 0, 0), (0, 0), shade.resize((SIDE, SIDE)))
        area = (SIDE - 228, 200, 28)
    elif icon:
        # Too small to fill the tile sharply, so only its colours are the background.
        canvas = Image.blend(icon.resize((5, 5), Image.LANCZOS).resize((SIDE, SIDE), Image.BICUBIC), Image.new("RGB", (SIDE, SIDE), (5, 8, 15)), 0.55)
        canvas.paste(icon.resize((224, 224), Image.LANCZOS), ((SIDE - 224) // 2, 36))
        area = (SIDE - 224, 196, 28)
    font_file, width = next(f for f in FONTS if os.path.isfile(f)), SIDE - 56
    for size in range(60, 11, -2):
        font, lines = ImageFont.truetype(font_file, size), []
        for paragraph in title.replace(" - ", "\n").split("\n"):
            line = ""
            for word in paragraph.split():
                longer = f"{line} {word}".strip()
                if line and font.getlength(longer) > width:
                    lines.append(line)
                    line = word
                else:
                    line = longer
            lines.append(line)
        step = round(size * 1.2)
        if size == 12 or max(font.getlength(line) for line in lines) <= width and step * len(lines) <= area[1]:
            break
    top = area[0] + max(0, (area[1] - step * len(lines)) // 2)
    shadow = Image.new("L", (SIDE, SIDE), 0)
    for image, offset, colour in ((shadow, 2, 230), (canvas, 0, (255, 255, 255))):
        if image is canvas:
            canvas.paste((0, 0, 0), (0, 0), shadow.filter(ImageFilter.GaussianBlur(4)))
        pen = ImageDraw.Draw(image)
        for i, line in enumerate(lines):
            pen.text(((SIDE - font.getlength(line)) / 2, top + i * step + offset), line, font=font, fill=colour)
    canvas.save(target, "PNG")
