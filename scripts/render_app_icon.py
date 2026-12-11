"""Render the CLO-V app icon: three overlapping translucent hangers on frosted white.

Drawn from scratch (no pixels from the reference). Renders at 4x and downsamples
to a 1024x1024 opaque RGB PNG, as the App Store requires (no alpha).
"""
import math
import random
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SCALE = 4
SIZE = 1024 * SCALE


def px(v):
    return int(round(v * SCALE))


def vertical_gradient(size, top, bottom):
    w, h = size
    grad = Image.new("RGBA", (1, h))
    for y in range(h):
        t = y / max(h - 1, 1)
        grad.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(4)))
    return grad.resize((w, h))


def rounded_triangle(draw, pts, radius, fill):
    # Minkowski sum of the inset triangle with a disk: polygon + thick edges + corner disks.
    draw.polygon(pts, fill=fill)
    for i in range(3):
        a, b = pts[i], pts[(i + 1) % 3]
        draw.line([a, b], fill=fill, width=radius * 2)
        draw.ellipse([a[0] - radius, a[1] - radius, a[0] + radius, a[1] + radius], fill=fill)


def hanger_mask(width):
    """White-on-black mask of one hanger, apex of the body at the layer centre."""
    mask = Image.new("L", (SIZE, SIZE), 0)
    d = ImageDraw.Draw(mask)
    cx, cy = SIZE / 2, SIZE / 2
    half = px(width / 2)
    body_h = px(width * 0.40)
    r = px(30)
    stroke = px(40)

    # Body: inset so the rounded result keeps the intended outline.
    apex = (cx, cy + r)
    left = (cx - half + r * 1.7, cy + body_h - r)
    right = (cx + half - r * 1.7, cy + body_h - r)
    rounded_triangle(d, [apex, left, right], r, 255)

    # Hook: an open "?" that leaves the neck at its lower left, rounds the top
    # and ends in a tip at the front, well clear of the neck.
    hook_r = px(58)
    mid = hook_r - stroke / 2
    start_deg, tip_deg = 125, 385
    neck_x = cx
    hc = (neck_x - mid * math.cos(math.radians(start_deg)), cy - px(175))
    box = [hc[0] - hook_r, hc[1] - hook_r, hc[0] + hook_r, hc[1] + hook_r]
    d.arc(box, start=start_deg, end=tip_deg, fill=255, width=stroke)

    def cap(deg):
        p = (hc[0] + mid * math.cos(math.radians(deg)), hc[1] + mid * math.sin(math.radians(deg)))
        d.ellipse([p[0] - stroke / 2, p[1] - stroke / 2, p[0] + stroke / 2, p[1] + stroke / 2], fill=255)
        return p

    cap(tip_deg)
    neck_top = cap(start_deg)
    d.line([neck_top, apex], fill=255, width=stroke)
    return mask


def place(mask, angle, centre):
    rotated = mask.rotate(angle, resample=Image.BICUBIC, center=(SIZE / 2, SIZE / 2))
    out = Image.new("L", (SIZE, SIZE), 0)
    out.paste(rotated, (px(centre[0]) - SIZE // 2, px(centre[1]) - SIZE // 2))
    return out


def hanger_layer(mask, top, bottom, opacity):
    colour = vertical_gradient((SIZE, SIZE), top, bottom)
    alpha = mask.point(lambda v: int(v * opacity))
    colour.putalpha(alpha)
    # Soft inner glow along the top edge: a lighter, blurred, offset copy clipped to the shape.
    glow = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
    inner = ImageChops.subtract(mask, ImageChops.offset(mask, 0, px(14)))
    glow.putalpha(inner.filter(ImageFilter.GaussianBlur(px(10))).point(lambda v: int(v * 0.45)))
    glow.putalpha(ImageChops.multiply(glow.getchannel("A"), mask))
    return Image.alpha_composite(colour, glow)


def shadow_layer(mask, strength):
    shadow = Image.new("RGBA", (SIZE, SIZE), (70, 60, 80, 0))
    blurred = ImageChops.offset(mask, 0, px(22)).filter(ImageFilter.GaussianBlur(px(30)))
    shadow.putalpha(blurred.point(lambda v: int(v * strength)))
    return shadow


def background():
    bg = vertical_gradient((SIZE, SIZE), (250, 249, 247, 255), (233, 231, 234, 255))
    # A faint warm bloom behind the middle hanger, as frosted glass picks up colour.
    bloom = Image.new("RGBA", (SIZE, SIZE), (255, 190, 160, 0))
    m = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(m).ellipse([px(300), px(380), px(760), px(760)], fill=70)
    bloom.putalpha(m.filter(ImageFilter.GaussianBlur(px(140))))
    return Image.alpha_composite(bg, bloom)


def grain(img, amount=5, seed=7):
    rnd = random.Random(seed)
    small = Image.new("L", (1024, 1024))
    small.putdata([128 + rnd.randint(-amount, amount) for _ in range(1024 * 1024)])
    noise = small.convert("RGB")
    return ImageChops.add(img, ImageChops.subtract(noise, Image.new("RGB", noise.size, (128,) * 3)), 1, 0)


def main(out_path):
    base = hanger_mask(640)
    # (angle, centre, top colour, bottom colour, opacity) back to front.
    hangers = [
        (-26, (190, 450), (196, 232, 172, 255), (140, 200, 120, 255), 0.86),  # sage green
        (22, (860, 545), (150, 172, 240, 255), (82, 112, 222, 255), 0.86),    # cornflower blue
        (-3, (520, 470), (255, 140, 112, 255), (243, 96, 80, 255), 0.62),    # coral, the brand warmth
    ]
    canvas = background()
    for angle, centre, top, bottom, opacity in hangers:
        mask = place(base, angle, centre)
        canvas = Image.alpha_composite(canvas, shadow_layer(mask, 0.16))
        frosted = canvas.filter(ImageFilter.GaussianBlur(px(26)))
        canvas = Image.composite(frosted, canvas, mask)
        canvas = Image.alpha_composite(canvas, hanger_layer(mask, top, bottom, opacity))
    icon = canvas.convert("RGB").resize((1024, 1024), Image.LANCZOS)
    grain(icon).save(out_path, "PNG", optimize=True)


if __name__ == "__main__":
    main(sys.argv[1])
