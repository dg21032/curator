#!/usr/bin/env python3
"""Paints the sample photos in Samples/ for the simulator, and the app icon. Needs numpy and Pillow.
They're drawn here, so nobody's photos are in the repository."""
import datetime, pathlib
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
W, H = 900, 1200
here = pathlib.Path(__file__).resolve().parent.parent

def rgb(h): return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], float) / 255
def ramp(stops, h=H):
    y = np.linspace(0, 1, h)[:, None]
    at = [s[0] for s in stops]; cs = np.array([rgb(s[1]) for s in stops])
    return np.stack([np.interp(y[:, 0], at, cs[:, i]) for i in range(3)], 1)
def noise(r, n, rough):
    x = np.arange(n); out = np.zeros(n); amp, f = 1.0, r.uniform(1.5, 2.5)
    for _ in range(8):
        out += amp * np.interp(x * f / n, np.arange(int(f) + 3), r.uniform(-1, 1, int(f) + 3)); amp *= rough; f *= 2
    return out
def clouds(r, scale=5):
    out = np.zeros((H, W)); amp = 1
    for k in range(6):
        n = scale * 2 ** k
        im = Image.fromarray((r.uniform(0, 1, (n, max(2, n // 2))) * 255).astype("uint8")).resize((W, H), Image.BICUBIC)
        out += amp * np.asarray(im, float) / 255; amp *= .55
    return (out - out.min()) / (out.max() - out.min())
def glow(img, x, y, size, color, power):
    Y, X = np.mgrid[0:H, 0:W]; d = np.hypot(X - x * W, (Y - y * H))
    return img + np.exp(-(d / size) ** 1.3)[..., None] * rgb(color) * power

def ridges(r, sky, near, far, sun=None, count=5, top=.42):
    img = np.repeat(ramp(sky)[:, None], W, 1)
    img += (clouds(r)[..., None] - .5) * .12 * np.linspace(1, 0, H)[:, None, None]
    if sun: img = glow(img, *sun)
    Y = np.arange(H)[:, None]
    for i in range(count):
        t = i / (count - 1); line = (top + t * .42 + noise(r, W, .5) * (.05 + .05 * t)) * H
        c = rgb(far) * (1 - t) + rgb(near) * t
        m = np.clip((Y - line) / 2, 0, 1)[..., None]; haze = np.clip((Y - line) / 420, 0, 1)[..., None]
        img = img * (1 - m) + (c * (1 - .25 * haze) + .03 * (clouds(r, 9)[..., None] - .5)) * m
    return img
def sea(r, sky, water, sun=None):
    hz = int(H * r.uniform(.42, .55)); img = np.repeat(ramp(sky)[:, None], W, 1); img += (clouds(r, 4)[..., None] - .5) * .18
    if sun: img = glow(img, *sun)
    body = np.repeat(ramp(water, H - hz)[:, None], W, 1); flip = img[:hz][::-1]
    flip = np.asarray(Image.fromarray((np.clip(flip, 0, 1) * 255).astype("uint8")).resize((W, H - hz)), float) / 255
    depth = np.linspace(0, 1, H - hz)[:, None]
    waves = np.sin(np.arange(W)[None] / (14 + 70 * depth) + r.uniform(0, 6, (H - hz, 1)) * .6) * r.uniform(.3, 1, (H - hz, 1))
    img[hz:] = body * .6 + flip * .4 + waves[..., None] * .045; return img
def city(r, sky, block, lights):
    img = np.repeat(ramp(sky)[:, None], W, 1); pic = Image.fromarray((np.clip(img, 0, 1) * 255).astype("uint8")); d = ImageDraw.Draw(pic)
    for layer in range(3):
        x = -20
        while x < W:
            w = int(r.uniform(60, 170)); top = int(H * r.uniform(.25 + layer * .12, .55 + layer * .1)); k = .55 + .45 * (2 - layer) / 2
            d.rectangle([x, top, x + w, H], fill=tuple((rgb(block) * 255 * k).astype(int)))
            for yy in range(top + 14, H, 26):
                for xx in range(x + 9, x + w - 12, 20):
                    if r.uniform() < .3: d.rectangle([xx, yy, xx + 8, yy + 12], fill=tuple((rgb(lights[r.integers(len(lights))]) * 255 * r.uniform(.5, 1)).astype(int)))
            x += w + int(r.uniform(-10, 16))
    return np.asarray(pic.filter(ImageFilter.GaussianBlur(1.2)), float) / 255
def bokeh(r, base, lights):
    img = np.repeat(ramp(base)[:, None], W, 1)
    for _ in range(46):
        layer = Image.new("L", (W, H)); s = r.uniform(25, 95); x, y = r.uniform(0, W), r.normal(.55, .2) * H
        ImageDraw.Draw(layer).ellipse([x - s, y - s, x + s, y + s], fill=255)
        img += (np.asarray(layer.filter(ImageFilter.GaussianBlur(3)), float) / 255)[..., None] * rgb(lights[r.integers(len(lights))]) * r.uniform(.1, .45)
    return img
def walls(r, colors, shade):
    pic = Image.new("RGB", (W, H), tuple((rgb(colors[0]) * 255).astype(int))); d = ImageDraw.Draw(pic); a = r.uniform(.3, .6) * W
    d.polygon([(a, 0), (W, 0), (W, H), (a + r.uniform(-90, 90), H)], fill=tuple((rgb(colors[1]) * 255).astype(int)))
    x, y, w = r.uniform(.15, .45) * W, r.uniform(.3, .5) * H, r.uniform(.25, .36) * W
    d.ellipse([x, y - w / 2, x + w, y + w / 2], fill=tuple((rgb(colors[2]) * 255).astype(int))); d.rectangle([x, y, x + w, H], fill=tuple((rgb(colors[2]) * 255).astype(int)))
    shadow = Image.new("L", (W, H)); k = r.uniform(.1, .5) * W
    ImageDraw.Draw(shadow).polygon([(k, 0), (k + 260, 0), (k + 260 + W * .6, H), (k + W * .6, H)], fill=150)
    m = np.asarray(shadow.filter(ImageFilter.GaussianBlur(7)), float)[..., None] / 255
    return np.asarray(pic, float) / 255 * (1 - m) + rgb(shade) * m * .9 + (clouds(r, 30)[..., None] - .5) * .05

def finish(img, r, lift=0., gray=False, fade=1.):
    if gray: img = np.repeat((img @ np.array([.3, .59, .11]))[..., None], 3, 2)
    img = lift + np.clip(img, 0, 1) * (fade - lift) + r.normal(0, .012, (H, W, 1)); return np.clip(img, 0, 1)

def main():
    looks = []
    for i in range(7): looks.append(("gold", lambda r, i=i: [ridges, sea][i % 2](r, [(0, "7d6a78"), (.3, "d98f62"), (.5, "f6c27c")], *(("3a2018", "b56a48") if i % 2 == 0 else ([(0, "c98a5c"), (1, "4a3034")],)), sun=(r.uniform(.25, .75), .38, 240, "ffd9a0", .55)), dict(lift=.05)))
    for i in range(6): looks.append(("sea", lambda r, i=i: sea(r, [(0, "8fb9cf"), (.5, "dcebea")], [(0, "5c9fb0"), (1, "17485f")]), dict(lift=.03)))
    for i in range(5): looks.append(("fog", lambda r, i=i: ridges(r, [(0, "c9d2cf"), (.5, "e5e9e4")], "2f4a3c", "b4c2ba", count=6, top=.3), dict(lift=.16, fade=.94)))
    for i in range(6): looks.append(("night", lambda r, i=i: (city(r, [(0, "0a1030"), (.6, "35265e")], "12142c", ["ffc46b", "ff7ea8", "7fd6ff"]) if i % 2 else bokeh(r, [(0, "070a1e"), (1, "1c1238")], ["ffb45a", "ff5f95", "59c8ff"])), {}))
    for i in range(5): looks.append(("wall", lambda r, i=i: walls(r, [["e7b8a2", "d98d73", "f3dccb"], ["efd2b8", "c97b63", "b3543f"], ["e9c3b0", "f2ddd0", "a9503d"]][i % 3], "6d3a35"), dict(lift=.06)))
    for i in range(5): looks.append(("mono", lambda r, i=i: [lambda: ridges(r, [(0, "6e6e6e"), (.5, "e2e2e2")], "101010", "9a9a9a"), lambda: walls(r, ["d8d8d8", "a0a0a0", "303030"], "202020")][i % 2](), dict(gray=True)))
    out = here / "Samples"; out.mkdir(exist_ok=True)
    day = datetime.datetime(2026, 5, 3, 17, 10)
    for n, (name, draw, how) in enumerate(looks):
        r = np.random.default_rng(100 + n); img = finish(draw(r), r, **how)
        pic = Image.fromarray((img * 255).astype("uint8")); when = day + datetime.timedelta(days=n * 5 if name not in ("sea", "fog") else 62 + (n % 3), hours=n % 7)
        exif = Image.Exif(); stamp = when.strftime("%Y:%m:%d %H:%M:%S"); exif[306] = stamp; exif.get_ifd(0x8769)[36867] = stamp
        lat, lon = (38.7, -9.1) if name in ("sea", "fog") else (40.7, -74.0) # one trip, and the rest at home
        gps = exif.get_ifd(0x8825); gps[1] = "N" if lat > 0 else "S"; gps[2] = (abs(lat), 0.0, 0.0); gps[3] = "E" if lon > 0 else "W"; gps[4] = (abs(lon), 0.0, 0.0)
        pic.save(out / f"{n:02d}-{name}.jpg", quality=82, exif=exif)
    icon()

def icon():
    """Loose prints over one that matches: five tones of one color, lined up."""
    S = 1024; k = 3; im = Image.new("RGB", (S * k, S * k), "#F4F4F2"); d = ImageDraw.Draw(im)
    tones = ["#4A1F16", "#8C3A22", "#C8653A", "#E59A63", "#F3CFA2"]; w, gap, x0 = 144, 20, 112
    for i, c in enumerate(tones):
        x = x0 + i * (w + gap); up = [14, -52, 38, -22, 60][i]
        d.rectangle([x * k, (196 + up) * k, (x + w) * k, (824 + up) * k], fill=c)
    im.resize((S, S), Image.LANCZOS).save(here / "App/Assets.xcassets/AppIcon.appiconset/icon.png")
main()
