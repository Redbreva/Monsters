#!/usr/bin/env python3
"""Converts Mark's green-screen sprite sheets into the Hi-Res sprites.

Reads the 1024x1024 sheets in the repo root (2x2 grids of 512x512 cells), keys out the green with a soft alpha
and despills the fringe, trims grid lines, places each animation at one common scale on one baseline, and writes
the results into Sources/MonstersApp/SpriteBankData.swift as base64 PNGs:

  space_miner_sprite_sheet*.jpg          miner idle, walk, dig and fill
  eva_space_miner_climb_dig_sheet_v3*    miner climbing (top row), legs recoloured to the navy suit
  crimson_alien_sprite_sheet_2x2_v2*     red monster walk, trapped, falling (and stunned); green and blue tiers
                                         are the same frames with the body hue-shifted

    python3 tools/convert_sprite_sheets.py [--preview DIR]

Needs Pillow. Running it again regenerates the same sprites.
"""
import base64, io, re, sys
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SAMPLE = ROOT / "SampleImages"
SHEET_V1 = SAMPLE / "space_miner_sprite_sheet_1796676231151.jpg"   # idle, stride A, stride B, lunge (strike)
SHEET_V2 = SAMPLE / "space_miner_sprite_sheet_v2_1796676248487.jpg"  # idle, stride A, stride B, shovel overhead
SHEET_ALIEN = SAMPLE / "crimson_alien_sprite_sheet_2x2_v2_1796676250462.jpg"
V2_CUT = SAMPLE / "sprites_v2" / "cutouts"
BANK = ROOT / "Sources/MonstersApp/SpriteBankData.swift"
import colorsys

BASELINE = 276        # feet sit on this row of the 288-row canvas
FIGURE_H = 262        # idle height (helmet light to soles) in canvas pixels; the same scale is used for every pose
PASSING_RISE = 4      # passing frames sit this much higher


def cell(sheet, col, row, inset=0):
    """One 512x512 cell; inset trims the black grid lines some sheets draw between cells."""
    return sheet.crop((col * 512 + inset, row * 512 + inset, col * 512 + 512 - inset, row * 512 + 512 - inset))


def fit(img, canvas_size, box, scale=None):
    """Scales the figure (keeping its proportions) so it fills box's height (or uses the given scale), then puts
    it bottom-centred on box. Returns the canvas and the scale used, so other frames can share it."""
    fb = figure_box(img)
    fig = img.crop(fb)
    if scale is None:
        scale = min((box[3] - box[1]) / fig.height, (box[2] - box[0]) / fig.width)
    fig = fig.resize((max(1, round(fig.width * scale)), max(1, round(fig.height * scale))), Image.LANCZOS)
    canvas = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    canvas.alpha_composite(fig, (round((box[0] + box[2]) / 2 - fig.width / 2), box[3] - fig.height))
    return canvas, scale


def cut_painted_hole(img):
    """The trapped pose stands in a painted black hole; the game draws its own, so cut the figure off at its rim."""
    px = img.load()
    w, h = img.size
    for y in range(int(h * 0.6), h):          # the hole is painted round the feet
        dark = [x for x in range(w) if px[x, y][3] > 200 and sum(px[x, y][:3]) < 90]
        # the rim shows as dark pixels on both sides of the body, well apart
        if len(dark) > w * 0.12 and dark[-1] - dark[0] > w * 0.4:
            out = img.copy()
            out.paste((0, 0, 0, 0), (0, y, w, h))
            return out
    return img


def hue_shift(img, target_hue, sat_scale=1.0, val_scale=1.0):
    """Recolours the red body to another hue; horns, teeth, claws and the orange eyes (other hues or low
    saturation) keep their colours. A soft hue window avoids hard seams at the eye rims."""
    out = img.copy()
    px = out.load()
    w, h = out.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            hh, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
            d = min(abs(hh - 0.0), abs(hh - 1.0)) * 360          # degrees away from pure red
            if s < 0.10 or d > 26:
                continue
            k = 1.0 if d < 16 else (26 - d) / 10
            k *= min(1.0, (s - 0.10) / 0.12)
            nr, ng, nb = colorsys.hsv_to_rgb(target_hue, min(1.0, s * sat_scale), min(1.0, v * val_scale))
            px[x, y] = (round(r + (nr * 255 - r) * k), round(g + (ng * 255 - g) * k), round(b + (nb * 255 - b) * k), a)
    return out


def navy_legs(img):
    """The climbing sheet's miner has light-blue trousers; the walking art's suit is navy. Darken and deepen
    the blue so he doesn't change clothes on the ladder."""
    out = img.copy()
    px = out.load()
    w, h = out.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            hh, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
            if 0.53 < hh < 0.68 and s > 0.18 and v > 0.2:
                nr, ng, nb = colorsys.hsv_to_rgb(0.62, min(1.0, 0.35 + s * 0.6), v * 0.52)
                px[x, y] = (round(nr * 255), round(ng * 255), round(nb * 255), a)
    return out


def key_out(img):
    """Soft chroma key with green despill."""
    img = img.convert("RGB")
    out = Image.new("RGBA", img.size)
    src, dst = img.load(), out.load()
    w, h = img.size
    for y in range(h):
        for x in range(w):
            r, g, b = src[x, y]
            spill = g - max(r, b)              # how much greener than it should be
            if spill <= 18:
                a = 255
            elif spill >= 70:
                a = 0
            else:
                a = int(255 * (70 - spill) / 52)
            if spill > 0:                      # despill: no pixel may be greener than its red or blue
                g = max(r, b) + (min(spill, 10) if a == 255 else 0)
            dst[x, y] = (r, g, b, a)
    # erode the 1-pixel green halo the JPEG leaves round the figure
    a = out.getchannel("A")
    from PIL import ImageFilter
    a = a.filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(0.6))
    out.putalpha(a)
    return out


def figure_box(img):
    a = img.getchannel("A").point(lambda v: 255 if v > 128 else 0)
    return a.getbbox()


def visor_x(img):
    """x of the gold visor's centre: the anchor that keeps the miner from sliding between poses."""
    px = img.load()
    xs = [x for y in range(img.size[1]) for x in range(img.size[0])
          if px[x, y][3] > 200 and px[x, y][0] > 150 and 90 < px[x, y][1] < 200 and px[x, y][2] < 70]
    return (sum(xs) / len(xs)) if xs else (img.width * 0.5)


def place(img, scale, canvas_w, anchor_x, rise=0, squash=1.0):
    box = figure_box(img)
    fig = img.crop(box)
    eff_scale = min(scale, (canvas_w - 8) / fig.width, (BASELINE - 4) / (fig.height * squash))
    fig = fig.resize((max(1, round(fig.width * eff_scale)), max(1, round(fig.height * eff_scale * squash))), Image.LANCZOS)
    vx = (visor_x(img) - box[0]) * eff_scale
    px = max(2, min(canvas_w - fig.width - 2, round(anchor_x - vx)))
    py = max(2, min(288 - fig.height - 2, BASELINE - fig.height - rise))
    canvas = Image.new("RGBA", (canvas_w, 288), (0, 0, 0, 0))
    canvas.alpha_composite(fig, (px, py))
    return canvas


def clean_cutout(img):
    """Trim faint Vision cutout noise (< 18 alpha) and clamp outer fringe without dark halo."""
    img = img.convert("RGBA")
    px = img.load()
    w, h = img.size
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < 18:
                px[x, y] = (0, 0, 0, 0)
            elif a < 245:
                na = round((a - 18) / (245 - 18) * 255)
                px[x, y] = (r, g, b, na)
            else:
                px[x, y] = (r, g, b, 255)
    return img


def helmet_width(img):
    """Width of the round white helmet near the horizontal centre, ignoring raised arms."""
    box = figure_box(img)
    cx = (box[0] + box[2]) // 2
    half = int((box[2] - box[0]) * 0.24)
    y0 = box[1] + int((box[3] - box[1]) * 0.04)
    y1 = box[1] + int((box[3] - box[1]) * 0.30)
    px = img.load()
    row_widths = []
    for y in range(y0, y1):
        xs = [x for x in range(max(box[0], cx - half), min(box[2], cx + half)) if px[x, y][3] > 128]
        if xs:
            row_widths.append(xs[-1] - xs[0] + 1)
    return max(row_widths) if row_widths else (box[2] - box[0])


def place_climb_centered(img, scale, canvas_size=(256, 288), baseline=BASELINE):
    box = figure_box(img)
    fig = img.crop(box)
    scale = min(scale, (canvas_size[0] - 8) / fig.width, (baseline - 4) / fig.height)
    fig = fig.resize((max(1, round(fig.width * scale)), max(1, round(fig.height * scale))), Image.LANCZOS)
    canvas = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    canvas.alpha_composite(fig, ((canvas_size[0] - fig.width) // 2, baseline - fig.height))
    return canvas


def main():
    preview = Path(sys.argv[sys.argv.index("--preview") + 1]) if "--preview" in sys.argv else None
    v1 = Image.open(SHEET_V1)
    idle = key_out(cell(v1, 0, 0))
    stride_a = key_out(cell(v1, 1, 0))
    walk1_v2 = clean_cutout(Image.open(V2_CUT / "heroWalk1.png"))
    walk2_v2 = clean_cutout(Image.open(V2_CUT / "heroWalk2.png"))
    walk3_v2 = clean_cutout(Image.open(V2_CUT / "heroWalk3.png"))
    dig0_v2 = clean_cutout(Image.open(V2_CUT / "heroDig0.png"))
    dig1_v2 = clean_cutout(Image.open(V2_CUT / "heroDig1.png"))
    hit_v2 = clean_cutout(Image.open(V2_CUT / "heroHit.png"))
    # Complete lineless 3D PBR EVA Space Miner suite:
    #   Walk: stride A (near leg fwd), passing A, stride B (TRUE opposite far leg fwd), passing B.
    #   Dig:  two-hand wind-up over shoulder -> two-hand strike down/fwd.
    #   Fill: two-hand forward press -> crouched tamp (squash=0.93).
    #   Hit:  recoil/knockback with arms raised.

    box = figure_box(idle)
    scale = FIGURE_H / (box[3] - box[1])
    w1_box = figure_box(walk1_v2)
    walk1_scale = FIGURE_H / (w1_box[3] - w1_box[1])
    stand_x = 138                       # visor x on the 256-wide standing canvas (body centred at 128)
    # Dig and fill sprites are 320 wide and drawn 13 points ahead of the miner, so their anchor sits further left.
    work_x = 88 + (stand_x - 128)

    sprites = {
        "heroIdle": place(idle, scale, 256, stand_x),
        "heroWalk0": place(stride_a, scale, 256, stand_x),
        "heroWalk1": place(walk1_v2, walk1_scale, 256, stand_x, PASSING_RISE),
        "heroWalk2": place(walk2_v2, walk1_scale, 256, stand_x),
        "heroWalk3": place(walk3_v2, walk1_scale, 256, stand_x, PASSING_RISE),
        "heroDig0": place(dig0_v2, walk1_scale, 320, work_x),
        "heroDig1": place(dig1_v2, walk1_scale, 320, work_x),
        "heroFill0": place(dig1_v2, walk1_scale, 320, work_x),
        "heroFill1": place(dig1_v2, walk1_scale, 320, work_x, squash=0.93),
        "heroHit": place(hit_v2, walk1_scale, 256, stand_x),
    }

    # 4-frame matching dark-navy EVA suit climb (from behind):
    #   0: left high reach, 1: pull-up/passing, 2: right high reach (flipped 0), 3: mirrored pull-up (flipped 1)
    climb0_raw = clean_cutout(Image.open(V2_CUT / "heroClimb0.png"))
    climb1_raw = clean_cutout(Image.open(V2_CUT / "heroClimb1.png"))
    c0_box = figure_box(climb0_raw)
    c0_scale = min(FIGURE_H / (c0_box[3] - c0_box[1]), (256 - 12) / (c0_box[2] - c0_box[0]))
    c0_hw = helmet_width(climb0_raw) * c0_scale
    c1_scale = c0_hw / max(1, helmet_width(climb1_raw))
    c0 = place_climb_centered(climb0_raw, c0_scale)
    c1 = place_climb_centered(climb1_raw, c1_scale)
    sprites["heroClimb0"] = c0
    sprites["heroClimb1"] = c1
    sprites["heroClimb2"] = c0.transpose(Image.FLIP_LEFT_RIGHT)
    sprites["heroClimb3"] = c1.transpose(Image.FLIP_LEFT_RIGHT)

    # Monsters: 240x220 canvases, boxes matching the previous sprites so the game's offsets still line up.
    al = Image.open(SHEET_ALIEN)
    walk = [key_out(cell(al, c, 0, inset=12)) for c in (0, 1)]
    trapped = cut_painted_hole(key_out(cell(al, 0, 1, inset=12)))
    tumble = key_out(cell(al, 1, 1, inset=12))
    red = {}
    red["0"], s_walk = fit(walk[0], (240, 220), (28, 14, 213, 210))
    red["1"], _ = fit(walk[1], (240, 220), (28, 14, 213, 210), s_walk)
    red["Trapped"], _ = fit(trapped, (240, 220), (16, 14, 224, 216))
    red["Fall"], _ = fit(tumble, (240, 220), (19, 10, 221, 207))
    red["Stun"], _ = fit(walk[0], (240, 220), (22, 46, 218, 210))
    tiers = {"red": lambda im: im,
             "green": lambda im: hue_shift(im, 0.36, 0.9, 0.95),
             "blue": lambda im: hue_shift(im, 0.61, 0.95, 1.05)}
    for tag, recolour in tiers.items():
        for pose, im in red.items():
            sprites[tag + pose] = recolour(im)

    text = BANK.read_text()
    for name, img in sprites.items():
        buf = io.BytesIO()
        img.save(buf, "PNG", optimize=True)
        b64 = base64.b64encode(buf.getvalue()).decode()
        entry = f'        "{name}": "{b64}",\n'
        pattern = re.compile(r'        "' + name + r'": "[^"]*",\n')
        if pattern.search(text):
            text = pattern.sub(lambda _: entry, text)
        else:
            text = text.replace("    ]\n}", entry + "    ]\n}")
        if preview:
            preview.mkdir(parents=True, exist_ok=True)
            img.save(preview / f"{name}.png")
    BANK.write_text(text)
    if preview:
        from PIL import ImageDraw
        order = [
            "heroIdle", "heroWalk0", "heroWalk1", "heroWalk2", "heroWalk3",
            "heroClimb0", "heroClimb1", "heroClimb2", "heroClimb3", "heroHit",
            "heroDig0", "heroDig1", "heroFill0", "heroFill1",
            "red0", "red1", "redTrapped", "redFall", "redStun",
        ]
        cols, cw, ch, pad = 5, 190, 210, 12
        rows = (len(order) + cols - 1) // cols
        sheet = Image.new("RGB", (cols * cw + pad * 2, rows * ch + 40), (22, 26, 36))
        dr = ImageDraw.Draw(sheet)
        dr.text((12, 10), "Monsters Complete EVA Space Miner Suite + Alien Tiers", fill=(255, 220, 100))
        for i, name in enumerate(order):
            r, c = divmod(i, cols)
            x0, y0 = pad + c * cw, 34 + r * ch
            dr.rectangle([x0 + 2, y0 + 2, x0 + cw - 4, y0 + ch - 24], fill=(42, 48, 64), outline=(80, 92, 114))
            im = sprites[name]
            sc = min((cw - 16) / im.width, (ch - 34) / im.height)
            sm = im.resize((max(1, round(im.width * sc)), max(1, round(im.height * sc))), Image.LANCZOS)
            sheet.paste(sm, (x0 + (cw - sm.width) // 2, y0 + ch - 26 - sm.height), sm)
            dr.text((x0 + 8, y0 + ch - 20), name, fill=(230, 236, 245))
        sheet.save(preview / "contact_sheet.png")
    print("wrote", ", ".join(sprites))


if __name__ == "__main__":
    main()
