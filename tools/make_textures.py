"""Generate BeastCommander's ring textures (256x256 32-bit TGA, written bottom row first for WoW).

usage: python -I make_textures.py <media_dir> [preview.png] [sidepane_background.tga]

Geometry is in display pixels on a 208 x 208 box (the ring frame's size at scale 1), centre (104, 104).
It must match the constants at the top of Ring.lua:
  inner fill      r <= 57          (inner.tga: the textured centre, under the portrait, health and focus)
  centre disc     r <= 44          (disc.tga: the Edit Mode overlay)
  mood ring       42.5 .. 46       (mood.tga: happiness, between the portrait (r 42) and the health ring)
  health ring     47 .. 53         (track.tga groove; healthring.tga = the whole ring, shaded, never rotated;
                                    wedges/wedge_<i>.tga = 60 masks cutting it into 6-degree pieces that
                                    overlap a little, so lit pieces read as one smooth bar)
  focus ring      54.2 .. 56.6     (focusring.tga, cut by the same wedges; track.tga's groove holds both)
  big abilities   58 .. 100        (seg_<key>_big.tga / edge_<key>_big.tga: abilities not on autocast)
  segments        58 .. 92         (seg_<key>.tga fill masks, edge_<key>.tga outlines, glow_<key>.tga autocast)
  outline         93.5 .. 96       (outline.tga: the Edit Mode overlay's border)
Also: mood_1/2/3.tga (128 px happiness icons in the classic pet frame's style: unhappy, content, happy), dot.tga, iconmask.tga.
Angles are degrees clockwise from the top.
"""
import struct
import sys
from pathlib import Path

import numpy as np

N = 256            # texture size
BOX = 208.0        # display size the texture covers
SS = 4             # supersampling
EDGE_W = 1.6       # outline width (display px)
GAP = 0.9          # half the gap between segments (display px)

SEGMENTS = {
    "growl": (-80, -40), "claw": (-40, 0), "bite": (0, 40), "dash": (40, 80),
    "move": (80, 160), "mend": (160, 200), "stance": (200, 280),
    # shown instead when the pet knows Dash but doesn't have it on its bar: a Dash slice and a shorter move
    "sprint": (80, 114), "move_short": (114, 160),
}
SEG_R0, SEG_R1 = 58.0, 92.0
SEG_R1_BIG = 100.0
DISC_R = 44.0
HEALTH_R0, HEALTH_R1 = 47.0, 53.0
INNER_R = 57.0
FOCUS_R0, FOCUS_R1 = 54.2, 56.6
GLOW_W = 6.0       # autocast glow, fading inward from the segment's edge
MOOD_R0, MOOD_R1 = 42.5, 46.0
WEDGES, WEDGE_N, WEDGE_OVERLAP = 60, 128, 1.5   # mask count, mask size (px), degrees past each side


def grid():
    """Polar coordinates of every supersample, in display px; theta clockwise from top, radians."""
    n = N * SS
    k = BOX / n
    idx = (np.arange(n) + 0.5) * k - BOX / 2
    x = idx[None, :].repeat(n, 0)
    y = -idx[:, None].repeat(n, 1)          # rows go down, y goes up
    r = np.hypot(x, y)
    th = np.arctan2(x, y)
    return r, th


R, TH = grid()


def down(a):
    """Average SS x SS blocks back to N x N."""
    return a.reshape(N, SS, N, SS).mean(axis=(1, 3))


def sector_dist(r0, r1, a0, a1, gap):
    """Signed distance-ish to a ring sector's boundary (>0 inside), and whether the nearest side is an arc."""
    a0r, a1r = np.radians(a0), np.radians(a1)
    mid = (a0r + a1r) / 2
    th = (TH - mid + np.pi) % (2 * np.pi) - np.pi + mid      # unwrap around the sector's middle
    d_in, d_out = R - r0, r1 - R
    d_s0 = R * np.sin(np.clip(th - a0r, -np.pi / 2, np.pi / 2)) - gap
    d_s1 = R * np.sin(np.clip(a1r - th, -np.pi / 2, np.pi / 2)) - gap
    d_arc = np.minimum(d_in, d_out)
    d_side = np.minimum(d_s0, d_s1)
    return np.minimum(d_arc, d_side), d_arc <= d_side, th


def shape_and_edge(dist):
    inside = dist > 0
    edge = inside & (dist < EDGE_W)
    return down(inside.astype(float)), down(edge.astype(float))


def white(alpha):
    a = np.clip(alpha, 0, 1)
    rgba = np.ones((N, N, 4))
    rgba[..., 3] = a
    return rgba


def write_tga(path, rgba):
    h, w = rgba.shape[:2]
    px = (np.clip(rgba, 0, 1) * 255 + 0.5).astype(np.uint8)
    bgra = px[::-1, :, [2, 1, 0, 3]]                      # bottom row first, BGRA
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x08)
    Path(path).write_bytes(header + bgra.tobytes())


def ring_alpha(r0, r1):
    return down(((R >= r0) & (R <= r1)).astype(float))


def shaded_ring(r0, r1):
    """A whole ring in grey, shaded like a rounded bar (bright along the middle, darker at the edges), so the
    game's colour tints it. Smooth in every direction: no grain, nothing to line up between pieces."""
    inside = (R >= r0) & (R <= r1)
    t = np.clip((R - r0) / (r1 - r0), 0, 1)
    shade = 0.6 + 0.4 * np.sin(np.pi * t) ** 0.7
    a = down(inside.astype(float))
    lum = np.clip(down(np.where(inside, shade, 0)) / np.maximum(a, 1e-6), 0, 1)
    rgba = np.ones((N, N, 4))
    rgba[..., 0] = rgba[..., 1] = rgba[..., 2] = lum
    rgba[..., 3] = a
    return rgba


def make_wedges():
    """60 pie-slice masks (white, alpha), each 6 degrees plus WEDGE_OVERLAP either side, covering the whole
    box from the centre out. Sampled on their own WEDGE_N grid; the game stretches them over the ring."""
    n, ss = WEDGE_N, 4
    k = BOX / (n * ss)
    idx = (np.arange(n * ss) + 0.5) * k - BOX / 2
    th = np.degrees(np.arctan2(idx[None, :], -idx[:, None])) % 360      # clockwise from the top
    step = 360.0 / WEDGES
    out = []
    for i in range(WEDGES):
        a0, a1 = i * step - WEDGE_OVERLAP, (i + 1) * step + WEDGE_OVERLAP
        d = (th - a0) % 360
        inside = d <= (a1 - a0)
        alpha = inside.reshape(n, ss, n, ss).mean(axis=(1, 3))
        rgba = np.ones((n, n, 4))
        rgba[..., 3] = alpha
        out.append(rgba)
    return out


def _sd_rrect(x, y, cx, cy, hw, hh, r):
    """Signed distance to a rounded rectangle (negative inside)."""
    qx = np.abs(x - cx) - (hw - r)
    qy = np.abs(y - cy) - (hh - r)
    return np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r


def _band(x, y, xs, ys, half):
    """Distance to a curve given as sampled points (for thick strokes)."""
    d = np.full(x.shape, 9.0)
    for cx, cy in zip(xs, ys):
        d = np.minimum(d, np.hypot(x - cx, y - cy))
    return d - half


def face(mood, n=128, ss=4):
    """A happiness icon in the style of the classic pet frame's: a rounded square with a bevelled gold border
    and a dark shadow; inside, on the mood's colour, a dark beast head with yellow eyes and a cream muzzle that
    grins (3, happy), lies flat (2, content) or arches into a frown under angry brows (1, unhappy). Drawn for
    Beast Commander at high resolution. Coordinates run -0.5..0.5 across the texture, y up."""
    m = n * ss
    c = (np.arange(m) + 0.5) / m - 0.5
    x = c[None, :].repeat(m, 0)
    y = -c[:, None].repeat(m, 1)
    rgb = np.zeros((m, m, 3))
    alpha = np.zeros((m, m))

    def paint(mask, col, a=1.0):
        nonlocal rgb, alpha
        col = np.asarray(col, float)
        if col.ndim == 1:
            col = np.broadcast_to(col, rgb.shape)
        w = mask.astype(float) * a
        rgb = rgb * (1 - w[..., None]) + col * w[..., None]
        alpha = np.maximum(alpha, w)

    # shadow, then the gold frame (bevel: light at the top left, dark at the bottom right), then the field
    paint(_sd_rrect(x, y, 0.015, -0.015, 0.47, 0.47, 0.13) < 0, (0.02, 0.02, 0.02), 0.75)
    frame = _sd_rrect(x, y, 0, 0, 0.44, 0.44, 0.12)
    bevel = np.clip(0.5 + (y - x) * 0.9, 0, 1)[..., None]
    gold_hi, gold_lo = np.array((0.96, 0.82, 0.32)), np.array((0.50, 0.36, 0.08))
    paint(frame < 0, gold_lo * (1 - bevel) + gold_hi * bevel)
    field = _sd_rrect(x, y, 0, 0, 0.36, 0.36, 0.08)
    paint(np.abs(frame + 0.04) < 0.012, (0.40, 0.28, 0.05), 0.8)           # the frame's inner groove
    tones = {3: ((0.08, 0.36, 0.08), (0.24, 0.62, 0.18)),
             2: ((0.44, 0.38, 0.08), (0.74, 0.64, 0.20)),
             1: ((0.38, 0.08, 0.04), (0.86, 0.26, 0.08))}
    lo, hi = (np.array(t) for t in tones[mood])
    # the field lightens towards its corners, so the dark head stands out in the middle
    edge = np.clip((np.maximum(np.abs(x), np.abs(y)) - 0.12) / 0.24, 0, 1)[..., None]
    paint(field < 0, lo * (1 - edge) + hi * edge)

    dark = (0.07, 0.09, 0.06)
    inner = field < -0.004
    # the head: a broad brow with two bumps (ears), narrowing to the jaw
    head = (_sd_rrect(x, y, 0, 0.08, 0.30, 0.17, 0.10) < 0) | (np.hypot(x - 0.19, y - 0.24) < 0.08) \
        | (np.hypot(x + 0.19, y - 0.24) < 0.08) | (_sd_rrect(x, y, 0, -0.14, 0.25, 0.12, 0.08) < 0)
    paint(head & inner, dark)
    # eyes: yellow, with a darker lower half
    for ex in (-0.12, 0.12):
        eye = _sd_rrect(x, y, ex, 0.13, 0.055, 0.045, 0.025) < 0
        paint(eye, (0.97, 0.86, 0.28))
        paint(eye & (y < 0.115), (0.70, 0.55, 0.10))
    cream, chin = (0.95, 0.90, 0.72), (0.13, 0.24, 0.13)
    xs = np.linspace(-0.27, 0.27, 140)
    if mood == 3:
        # a wide grin: a bowl of teeth under a flat upper lip
        top = -0.03
        bowl = top - 0.15 * (1 - (x / 0.27) ** 2)
        grin = (np.abs(x) < 0.27) & (y < top) & (y > bowl)
        paint(grin & inner, cream)
        paint(grin & (y < bowl + 0.03) & inner, (0.70, 0.66, 0.50))       # shade along the lower lip
        paint((np.abs(y - top) < 0.012) & (np.abs(x) < 0.27) & inner, dark)
    elif mood == 2:
        band = _sd_rrect(x, y, 0, -0.075, 0.29, 0.05, 0.04) < 0
        paint(band & inner, cream)
        paint((_sd_rrect(x, y, 0, -0.20, 0.24, 0.07, 0.05) < 0) & inner, chin)
    else:
        # angry brows over the eyes, and the mouth arched into a frown over a dark gap
        for sgn in (-1, 1):
            bx = np.linspace(0.06, 0.28, 60) * sgn
            by = 0.20 + (np.abs(bx) - 0.06) * 0.45
            paint((_band(x, y, bx, by, 0.022) < 0) & inner, (0.98, 0.55, 0.14))
        arch_y = 0.01 - 0.16 * (xs / 0.27) ** 2
        under = (np.abs(x) < 0.25) & (y < 0.01 - 0.16 * (x / 0.27) ** 2) & (y > -0.24)
        paint(under & inner, chin)
        paint((_band(x, y, xs, arch_y - 0.005, 0.028) < 0) & inner, cream)

    out = np.zeros((n, n, 4))
    a = alpha.reshape(n, ss, n, ss).mean(axis=(1, 3))
    covered = (rgb * alpha[..., None]).reshape(n, ss, n, ss, 3).mean(axis=(1, 3))
    out[..., :3] = np.clip(covered / np.maximum(a, 1e-6)[..., None], 0, 1)
    out[..., 3] = a
    return out


def main():
    media = Path(sys.argv[1])
    media.mkdir(parents=True, exist_ok=True)
    out = {}

    for key, (a0, a1) in SEGMENTS.items():
        dist, on_arc, th = sector_dist(SEG_R0, SEG_R1, a0, a1, GAP)
        fill, edge = shape_and_edge(dist)
        out["seg_" + key] = white(fill)
        out["edge_" + key] = white(edge)
        if key in ("growl", "claw", "bite", "dash"):
            # autocast: a soft glow along the inside of the outline, strongest at the edge
            glow = np.where(dist > 0, np.clip(1 - dist / GLOW_W, 0, 1) ** 1.6, 0)
            out["glow_" + key] = white(down(glow))
            dist, _, _ = sector_dist(SEG_R0, SEG_R1_BIG, a0, a1, GAP)
            fill, edge = shape_and_edge(dist)
            out["seg_" + key + "_big"] = white(fill)
            out["edge_" + key + "_big"] = white(edge)

    disc = DISC_R - R
    out["disc"] = white(down((disc > 0).astype(float)))
    out["inner"] = white(down((R <= INNER_R).astype(float)))
    out["track"] = white(ring_alpha(HEALTH_R0 - 0.5, FOCUS_R1 + 0.4))       # one groove for health + focus
    out["healthring"] = shaded_ring(HEALTH_R0, HEALTH_R1)
    out["focusring"] = shaded_ring(FOCUS_R0, FOCUS_R1)
    out["mood"] = shaded_ring(MOOD_R0, MOOD_R1)
    out["outline"] = white(ring_alpha(SEG_R1 + 1.5, SEG_R1 + 4.0))      # Edit Mode overlay's border

    for name, rgba in out.items():
        write_tga(media / (name + ".tga"), rgba)
    # small dot for stance / movement pips
    n = 16
    c = (np.arange(n) + 0.5) - n / 2
    d = np.hypot(c[None, :], c[:, None])
    dot = np.ones((n, n, 4))
    dot[..., 3] = np.clip(n / 2 - 0.5 - d + 0.5, 0, 1)
    write_tga(media / "dot.tga", dot)
    # soft round mask for icons: solid to 62% of the radius, then fading out, so icons sink into the segment
    n = 64
    c = (np.arange(n) + 0.5) - n / 2
    d = np.hypot(c[None, :], c[:, None]) / (n / 2)
    soft = np.ones((n, n, 4))
    soft[..., 3] = np.clip((1.0 - d) / 0.38, 0, 1) ** 1.5
    write_tga(media / "iconmask.tga", soft)
    # happiness faces for the bottom button and tooltips (mood_1 unhappy, mood_2 content, mood_3 happy)
    for mood in (1, 2, 3):
        write_tga(media / ("mood_%d.tga" % mood), face(mood))
    wedges = make_wedges()
    (media / "wedges").mkdir(exist_ok=True)
    for i, w in enumerate(wedges, 1):
        write_tga(media / "wedges" / ("wedge_%d.tga" % i), w)
    for old in ("tick", "rim", "disc_edge"):
        (media / (old + ".tga")).unlink(missing_ok=True)
    out["wedges"] = wedges
    print("wrote", len(out) + 2 + WEDGES - 1, "textures to", media)

    if len(sys.argv) > 2:
        preview(out, Path(sys.argv[2]), Path(sys.argv[3]) if len(sys.argv) > 3 else None)


def preview(out, path, bg_tga):
    """Composite as the game layers it: SidePane texture masked by each segment, pet tint, outline, health."""
    from PIL import Image
    base = np.zeros((N, N, 3)) + np.array([0.16, 0.17, 0.2])
    if bg_tga and bg_tga.exists():
        tex = np.asarray(Image.open(bg_tga).convert("RGB").resize((N, N)), dtype=float) / 255
    else:
        tex = np.zeros((N, N, 3)) + 0.08
    pet = np.array([0.62, 0.64, 0.70])

    def over(img, rgb, a):
        a = a[..., None]
        return img * (1 - a) + rgb * a

    img = base.copy()
    for key in SEGMENTS:
        if key in ("sprint", "move_short"):
            continue
        big = "_big" if key in ("bite", "dash") else ""      # (the preview shows two manual abilities)
        m = out["seg_" + key + big][..., 3]
        img = over(img, tex, m)
        img = over(img, pet, m * 0.2)
        if key == "dash":
            img = over(img, np.array([0.0, 0.0, 0.0]), m * 0.5)   # not enough focus: darkened
        img = over(img, pet, out["edge_" + key + big][..., 3] * 0.75)
        if key in ("growl", "claw"):
            img = over(img, np.array([0.94, 0.62, 0.15]), out["glow_" + key][..., 3] * 0.7)
    img = over(img, tex, out["inner"][..., 3])
    img = over(img, np.array([0.02, 0.02, 0.03]), out["track"][..., 3] * 0.7)
    img = over(img, np.array([0.3, 0.3, 0.32]), out["disc"][..., 3])          # (portrait goes here)
    img = over(img, np.array([0.39, 0.6, 0.13]) * out["mood"][..., :3], out["mood"][..., 3])
    ring = out["healthring"]
    for i in range(47):                       # 78% health
        w = np.asarray(Image.fromarray((out["wedges"][i][..., 3] * 255).astype(np.uint8)).resize(
            (N, N), Image.BILINEAR), dtype=float) / 255
        img = over(img, ring[..., :3] * np.array([0.55, 0.78, 0.21]), ring[..., 3] * w)
    ring = out["focusring"]
    for i in range(33):                       # 55% focus
        w = np.asarray(Image.fromarray((out["wedges"][i][..., 3] * 255).astype(np.uint8)).resize(
            (N, N), Image.BILINEAR), dtype=float) / 255
        img = over(img, ring[..., :3] * np.array([1.0, 0.5, 0.25]), ring[..., 3] * w)
    Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)).resize((N * 2, N * 2), Image.LANCZOS).save(path)
    print("preview", path)


if __name__ == "__main__":
    main()
