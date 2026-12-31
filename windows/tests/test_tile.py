"""Checks the pictures for the PS5 library. It needs Pillow, which the finished app has: python3 test_tile.py [folder for the pictures]"""
import io, os, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.environ.get("XR_APP") or os.path.join(HERE, "../app"), "engine"))
from PIL import Image
import tile

folder = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(prefix="xr-tile-")


def picture(width, height):
    """Red, with a green edge on the left."""
    image, out = Image.new("RGB", (width, height), (255, 0, 0)), io.BytesIO()
    image.paste((0, 255, 0), (0, 0, width // 16, height))
    image.save(out, "PNG")
    return out.getvalue()


def draw(name, *given, named, title="Example - Part Two"):
    target = os.path.join(folder, name + ".png")
    tile.draw(title, *given, target, named)
    with Image.open(target) as image:
        assert image.size == (512, 512) and image.format == "PNG" and image.mode == "RGB", name
        return image.copy()


def colours(image):
    return {colour for _, colour in image.getcolors(512 * 512)}


def only(image):
    """No text, shade or ground: nothing but the two colours of the picture, and what lies between them at their border."""
    return all(b == 0 and r + g > 200 for r, g, b in colours(image))


large, small, broken = picture(420, 320), picture(64, 64), picture(420, 320)[:200]
plain = draw("large-off", large, small, named=False)
assert only(plain) and plain.getpixel((5, 505))[0] > 240, "the large picture fills the icon"
assert plain.tobytes() == draw("again", large, None, named=False, title="Another").tobytes(), "the title changes nothing"
with_name = draw("large-on", large, small, named=True)
assert with_name.getpixel((256, 40))[0] > 240 and with_name.getpixel((5, 505))[0] < 60 and (255, 255, 255) in colours(with_name), "with the title, as before"
plain = draw("small-off", None, small, named=False)
assert only(plain) and plain.getpixel((256, 256))[0] > 240 and plain.getpixel((3, 256))[1] > 240 and plain.getpixel((508, 508))[0] > 240, "the small picture fills the icon"
assert plain.tobytes() == draw("again", broken, small, named=False).tobytes(), "a damaged large picture is as none"
with_name = draw("small-on", None, small, named=True)
assert with_name.getpixel((256, 150))[0] > 240 and with_name.getpixel((20, 150))[0] < 130 and (255, 255, 255) in colours(with_name), "with the title, the small one is in the middle"
none = draw("none-off", None, None, named=False)
assert (255, 255, 255) in colours(none) and none.tobytes() == draw("none-on", None, None, named=True).tobytes(), "a game without a picture always has its title"
assert none.tobytes() == draw("again", broken, b"no picture", named=False).tobytes(), "and one with damaged pictures too"
for title in ("", "I", "Long name of a game " * 20, "W" * 90):
    draw("again", None, None, named=False, title=title)
print("The icons are right with and without the title")
