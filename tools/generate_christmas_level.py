#!/usr/bin/env python3
"""Generate a Geometry Dash Christmas level synced to Last Christmas (4:24, 107 BPM)."""

from __future__ import annotations

import base64
import gzip
import math
import random
from pathlib import Path

BPM = 107.0
BEAT = 60.0 / BPM
SONG_SECONDS = 264.0  # 4:24
SPEED_1X = 311.58  # units per second
BLOCK = 30.0
END_X = SONG_SECONDS * SPEED_1X

# Newgrounds placeholder so the level can load in vanilla GD.
# Intended playback song is Wham! - Last Christmas via Jukebox.
SONG_ID = 559131

OUT_DIR = Path(__file__).resolve().parents[1] / "levels"


def tx(seconds: float) -> float:
    return seconds * SPEED_1X


def fmt(value: float) -> str:
    text = f"{value:.3f}".rstrip("0").rstrip(".")
    return text if text else "0"


class LevelBuilder:
    def __init__(self) -> None:
        self.objects: list[str] = []
        self.rng = random.Random(20261225)

    def add(self, oid: int, x: float, y: float, **props: object) -> None:
        parts = ["1", str(oid), "2", fmt(x), "3", fmt(y)]
        for key, value in props.items():
            if value is None:
                continue
            parts.append(str(key))
            if isinstance(value, bool):
                parts.append("1" if value else "0")
            elif isinstance(value, float):
                parts.append(fmt(value))
            else:
                parts.append(str(value))
        self.objects.append(",".join(parts))

    @property
    def count(self) -> int:
        return len(self.objects)


def color_channel(channel: int, r: int, g: int, b: int, blending: bool = False, opacity: float = 1.0) -> str:
    blend = "_5_1" if blending else ""
    return (
        f"1_{r}_2_{g}_3_{b}_11_255_12_255_13_255_4_-1"
        f"{blend}_6_{channel}_7_{fmt(opacity)}_15_1_18_0_8_1"
    )


def build_header() -> str:
    colors = "|".join(
        [
            color_channel(1000, 8, 14, 42),
            color_channel(1001, 214, 230, 242),
            color_channel(1009, 176, 204, 224),
            color_channel(1002, 255, 255, 255, blending=True),
            color_channel(1013, 8, 14, 42),
            color_channel(1014, 8, 14, 42),
            color_channel(1005, 255, 92, 92, blending=True),
            color_channel(1006, 255, 214, 92, blending=True),
            color_channel(1, 18, 72, 48),
            color_channel(2, 255, 196, 92, blending=True),
            color_channel(3, 236, 244, 252),
            color_channel(4, 72, 196, 186, blending=True, opacity=0.75),
            color_channel(5, 46, 72, 122),
            color_channel(6, 255, 255, 255, blending=True, opacity=0.85),
            color_channel(7, 255, 236, 170, blending=True),
            color_channel(8, 92, 28, 36),
            color_channel(9, 120, 168, 214),
        ]
    )
    # Beat guidelines for the editor, every beat across the song.
    guidelines = []
    t = 0.0
    while t <= SONG_SECONDS:
        guidelines.append(f"{t:.3f}~0.9")
        t += BEAT
    guide = "~".join(guidelines)
    return (
        f"kS38,{colors},kA13,0,kA15,0,kA16,1,kA14,{guide},"
        "kA6,5,kA7,1,kA25,1,kA17,1,kA18,0,kS39,0,"
        "kA2,0,kA3,0,kA8,0,kA4,0,kA9,0,kA10,0,kA22,0,kA23,0,kA24,0,"
        "kA27,1,kA40,1,kA41,1,kA42,1,kA28,0,kA29,0,kA31,1,kA32,1,"
        "kA36,0,kA43,0,kA44,0,kA45,1,kA46,0,kA33,1,kA34,1,kA35,0,"
        "kA37,1,kA38,1,kA39,1,kA19,0,kA26,0,kA20,0,kA21,0,kA11,0,kA47,0,kA48,1"
    )


def section_at(seconds: float) -> str:
    if seconds < 53.0:
        return "cube"
    if seconds < 72.0:
        return "ship"
    if seconds < 107.8:
        return "ball"
    if seconds < 143.9:
        return "cube"
    if seconds < 162.1:
        return "ufo"
    if seconds < 197.9:
        return "ball"
    return "cube"


def add_color_trigger(level: LevelBuilder, seconds: float, channel: int, rgb: tuple[int, int, int], duration: float = 1.2) -> None:
    r, g, b = rgb
    level.add(899, tx(seconds), 15, **{"7": r, "8": g, "9": b, "10": duration, "23": channel})


def add_ground_column(level: LevelBuilder, x: float, mode: str) -> None:
    # Solid snow ground.
    level.add(1, x, 15, **{"21": 3, "24": 3})
    level.add(1, x, -15, **{"21": 3, "24": 1})
    # Soft snow lip.
    level.add(40, x, 37.5, **{"21": 3, "24": 5, "32": 0.7, "103": True, "121": True})

    if mode in {"ship", "ball"}:
        level.add(1, x, 285, **{"21": 5, "24": 3})
        level.add(1, x, 315, **{"21": 5, "24": 1})
        level.add(40, x, 262.5, **{"21": 3, "24": 5, "32": 0.7, "5": True, "103": True, "121": True})


def add_tree(level: LevelBuilder, x: float, base_y: float, scale: float, z: int) -> None:
    # Pine made from stacked triangles and a trunk.
    level.add(1, x, base_y + 15, **{"21": 8, "24": z, "32": 0.45 * scale, "128": 0.35 * scale, "129": 0.7 * scale, "103": True, "121": True})
    heights = (48, 78, 108)
    widths = (1.7, 1.35, 0.95)
    for height, width in zip(heights, widths):
        level.add(
            371,
            x,
            base_y + height * scale,
            **{
                "21": 1,
                "24": z,
                "32": scale,
                "128": width * scale,
                "129": 1.15 * scale,
                "103": True,
                "121": True,
            },
        )
        level.add(
            371,
            x,
            base_y + height * scale,
            **{
                "21": 1,
                "24": z,
                "32": scale,
                "128": width * scale,
                "129": 1.15 * scale,
                "4": True,
                "103": True,
                "121": True,
            },
        )
    # Snow caps.
    level.add(1887, x, base_y + 128 * scale, **{"21": 6, "24": z + 1, "32": 0.55 * scale, "103": True})


def add_house(level: LevelBuilder, x: float, base_y: float, scale: float) -> None:
    w = 70 * scale
    h = 54 * scale
    # Body
    for dx in (-w / 2, 0, w / 2):
        for dy in (18 * scale, 18 * scale + 30 * scale):
            level.add(1, x + dx, base_y + dy, **{"21": 8, "24": -1, "32": scale, "103": True, "121": True})
    # Roof
    level.add(371, x - 18 * scale, base_y + h + 18 * scale, **{"21": 3, "24": -1, "32": 1.3 * scale, "103": True, "121": True})
    level.add(371, x + 18 * scale, base_y + h + 18 * scale, **{"21": 3, "24": -1, "32": 1.3 * scale, "4": True, "103": True, "121": True})
    # Warm windows
    level.add(1887, x - 16 * scale, base_y + 28 * scale, **{"21": 2, "24": 1, "32": 0.7 * scale, "103": True})
    level.add(1887, x + 16 * scale, base_y + 28 * scale, **{"21": 2, "24": 1, "32": 0.7 * scale, "103": True})
    # Door glow
    level.add(1292, x, base_y + 16 * scale, **{"21": 7, "24": 1, "32": 0.8 * scale, "103": True})


def add_mountain_band(level: LevelBuilder, x: float) -> None:
    peak = 150 + 40 * math.sin(x / 420.0) + 18 * math.sin(x / 170.0)
    level.add(
        371,
        x,
        70 + peak * 0.15,
        **{"21": 5, "24": -3, "32": 2.4, "128": 3.2, "129": 2.2, "103": True, "121": True},
    )
    level.add(
        371,
        x + 40,
        70 + peak * 0.15,
        **{"21": 5, "24": -3, "32": 2.4, "128": 3.2, "129": 2.2, "4": True, "103": True, "121": True},
    )
    level.add(1887, x + 20, 118 + peak * 0.18, **{"21": 6, "24": -3, "32": 1.1, "103": True})


def add_scenery(level: LevelBuilder) -> None:
    # Stars and aurora fill the sky densely enough to pass 100k objects,
    # while remaining high-detail so Low Detail Mode can hide them.
    x = -300.0
    while x <= END_X + 600:
        for row in range(28):
            y = 120 + row * 18 + (8 if row % 2 == 0 else 0)
            jitter_x = level.rng.uniform(-10, 10)
            jitter_y = level.rng.uniform(-6, 6)
            scale = level.rng.choice((0.18, 0.22, 0.28, 0.34))
            channel = 6 if level.rng.random() > 0.18 else 4
            level.add(
                1887,
                x + jitter_x,
                y + jitter_y,
                **{"21": channel, "24": -3, "32": scale, "103": True},
            )
        # Extra snow flecks.
        for _ in range(8):
            level.add(
                1887,
                x + level.rng.uniform(-20, 20),
                level.rng.uniform(50, 520),
                **{"21": 3, "24": -1, "32": level.rng.uniform(0.12, 0.28), "103": True},
            )
        x += 24.0

    # Distant mountains, trees, houses, and village lights.
    x = 0.0
    house_toggle = False
    while x <= END_X + 300:
        add_mountain_band(level, x)
        if int(x / 30) % 3 == 0:
            add_tree(level, x + 10, 30, 0.85 + (int(x) % 5) * 0.05, -1)
        if int(x / 30) % 7 == 0:
            add_tree(level, x + 22, 30, 1.15, 1)
        if int(x / 30) % 11 == 0:
            add_house(level, x + 40, 30, 0.9 if house_toggle else 1.05)
            house_toggle = not house_toggle
        # Aurora ribbons.
        if int(x / 30) % 2 == 0:
            level.add(
                1011,
                x,
                430 + 25 * math.sin(x / 260.0),
                **{"21": 4, "24": -3, "32": 1.6, "6": 12 * math.sin(x / 300.0), "103": True},
            )
        x += 30.0

    # Foreground fence posts and warm lamps, kept off the hit path.
    x = 60.0
    while x <= END_X:
        level.add(1, x, 8, **{"21": 8, "24": 7, "32": 0.35, "128": 0.25, "129": 1.1, "103": True, "121": True})
        if int(x / 30) % 6 == 0:
            level.add(1886, x + 15, 70, **{"21": 7, "24": 7, "32": 0.7, "103": True})
            level.add(1292, x + 15, 48, **{"21": 2, "24": 7, "32": 0.9, "103": True})
        x += 45.0


def add_portal(level: LevelBuilder, seconds: float, oid: int, free_mode: bool = False) -> None:
    props: dict[str, object] = {"24": 5}
    if free_mode:
        props["111"] = True
    level.add(oid, tx(seconds), 105, **props)
    # Clear approach markers.
    level.add(1887, tx(seconds) - 40, 105, **{"21": 7, "24": 5, "32": 0.8})


def add_coin(level: LevelBuilder, seconds: float, y: float, coin_id: int) -> None:
    level.add(1329, tx(seconds), y, **{"12": coin_id, "24": 5})


def add_cube_pattern(level: LevelBuilder, start: float, end: float, intensity: int) -> None:
    # intensity 0 = easy intro, 1 = normal, 2 = chorus.
    t = start + 3.0
    step = 4 * BEAT if intensity == 0 else (3 * BEAT if intensity == 1 else 2 * BEAT)
    toggle = 0
    while t < end - 2.2:
        x = tx(t)
        kind = toggle % (4 if intensity < 2 else 3)
        if kind == 0:
            level.add(8, x, 15, **{"24": 5})
        elif kind == 1:
            level.add(8, x, 15, **{"24": 5})
            level.add(35, x - 55, 22.5, **{"24": 5})
        elif kind == 2:
            level.add(36, x, 75, **{"24": 5})
            level.add(8, x + 70, 15, **{"24": 5})
        else:
            level.add(103, x, 12, **{"24": 5})
            level.add(103, x + 30, 12, **{"24": 5})
        toggle += 1
        t += step


def add_ship_pattern(level: LevelBuilder, start: float, end: float) -> None:
    t = start + 1.4
    up = True
    while t < end - 1.2:
        x = tx(t)
        # Wide gates, alternating high and low, still readable at Normal.
        if up:
            for i in range(4):
                level.add(1, x + i * 30, 75, **{"21": 5, "24": 3})
            level.add(8, x + 45, 105, **{"24": 5, "6": 180})
        else:
            for i in range(4):
                level.add(1, x + i * 30, 225, **{"21": 5, "24": 3})
            level.add(8, x + 45, 195, **{"24": 5})
        up = not up
        t += 4 * BEAT


def add_ball_pattern(level: LevelBuilder, start: float, end: float) -> None:
    t = start + 1.6
    ceiling = False
    while t < end - 1.5:
        x = tx(t)
        # Gravity swap on the beat, with a spike on the surface being left.
        level.add(10 if ceiling else 11, x, 150, **{"24": 5})
        if ceiling:
            level.add(8, x + 80, 255, **{"24": 5})
        else:
            level.add(8, x + 80, 45, **{"24": 5, "6": 180})
        ceiling = not ceiling
        t += 4 * BEAT


def add_ufo_pattern(level: LevelBuilder, start: float, end: float) -> None:
    t = start + 1.5
    high = False
    while t < end - 1.4:
        x = tx(t)
        y = 165 if high else 75
        for i in range(3):
            level.add(1, x + i * 30, y, **{"21": 9, "24": 3})
        level.add(36, x + 30, y + 55, **{"24": 5})
        high = not high
        t += 4 * BEAT


def build_gameplay(level: LevelBuilder) -> None:
    # Continuous terrain for the whole song, plus a short lead-in and finish.
    x = -300.0
    while x <= END_X + 450:
        mode = section_at(max(0.0, x / SPEED_1X))
        add_ground_column(level, x, mode)
        x += BLOCK

    # Opening runway.
    add_cube_pattern(level, 4.0, 16.8, 0)
    add_cube_pattern(level, 17.4, 52.2, 2)

    add_portal(level, 53.0, 13, free_mode=True)
    add_ship_pattern(level, 53.0, 71.2)

    add_portal(level, 72.0, 47)
    add_ball_pattern(level, 72.0, 106.8)

    add_portal(level, 107.8, 12)
    add_cube_pattern(level, 108.4, 142.8, 2)

    add_portal(level, 143.9, 111)
    add_ufo_pattern(level, 143.9, 161.2)

    add_portal(level, 162.1, 47)
    add_ball_pattern(level, 162.1, 196.8)

    add_portal(level, 197.9, 12)
    add_cube_pattern(level, 198.5, 232.5, 1)
    add_cube_pattern(level, 233.6, 258.0, 0)

    # Coins on optional routes that stay reachable.
    add_coin(level, 36.5, 105, 1)
    add_coin(level, 62.0, 210, 2)
    add_coin(level, 176.0, 240, 3)

    # Section color shifts on the song form.
    add_color_trigger(level, 0.0, 1000, (8, 14, 42), 0.1)
    add_color_trigger(level, 17.4, 1000, (16, 22, 58), 1.5)
    add_color_trigger(level, 53.0, 1000, (10, 28, 52), 1.5)
    add_color_trigger(level, 72.0, 1000, (14, 18, 48), 1.5)
    add_color_trigger(level, 107.8, 1000, (22, 16, 46), 1.5)
    add_color_trigger(level, 143.9, 1000, (12, 30, 50), 1.5)
    add_color_trigger(level, 162.1, 1000, (18, 14, 40), 1.5)
    add_color_trigger(level, 197.9, 1000, (28, 18, 42), 1.5)
    add_color_trigger(level, 233.6, 1000, (8, 12, 32), 2.0)
    add_color_trigger(level, 17.4, 2, (255, 210, 110), 1.0)
    add_color_trigger(level, 107.8, 2, (255, 180, 80), 1.0)
    add_color_trigger(level, 197.9, 2, (255, 230, 150), 1.0)

    # Title card.
    title = base64.b64encode(b"Last Christmas").decode()
    level.add(914, 180, 165, **{"31": title, "21": 7, "32": 1.1, "24": 7})

    # Finish wall.
    finish_x = END_X + 180
    for y in range(15, 316, 30):
        level.add(1, finish_x, y, **{"21": 3, "24": 5})


def encode_level_string(raw: str) -> str:
    return base64.urlsafe_b64encode(gzip.compress(raw.encode("utf-8"), mtime=0)).decode("ascii")


def xml_escape(text: str) -> str:
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def build_plist(level_string: str, object_count: int) -> str:
    description = (
        "Christmas night level synced to Last Christmas 4:24 / 107 BPM. "
        "Use Jukebox to swap in Wham! Last Christmas. "
        "Placeholder song: Waterflame -Snow!-."
    )
    desc_b64 = base64.b64encode(description.encode("utf-8")).decode("ascii")
    k4 = encode_level_string(level_string)
    # kCEK 4 marks a GJGameLevel. Binary version 49 targets GD 2.209+.
    return f"""<?xml version="1.0"?>
<plist version="1.0" gjver="2.0">
<dict>
	<k>kCEK</k>
	<i>4</i>
	<k>k2</k>
	<s>Last Christmas</s>
	<k>k3</k>
	<s>{desc_b64}</s>
	<k>k4</k>
	<s>{k4}</s>
	<k>k5</k>
	<s>Gunny</s>
	<k>k7</k>
	<i>20</i>
	<k>k8</k>
	<i>0</i>
	<k>k13</k>
	<t />
	<k>k14</k>
	<t />
	<k>k16</k>
	<i>1</i>
	<k>k17</k>
	<i>22</i>
	<k>k21</k>
	<i>2</i>
	<k>k23</k>
	<i>4</i>
	<k>k45</k>
	<i>{SONG_ID}</i>
	<k>k46</k>
	<i>1</i>
	<k>k47</k>
	<t />
	<k>k48</k>
	<i>{object_count}</i>
	<k>k50</k>
	<i>49</i>
	<k>k64</k>
	<i>3</i>
	<k>k66</k>
	<i>3</i>
	<k>k69</k>
	<t />
	<k>k72</k>
	<t />
	<k>k93</k>
	<t />
</dict>
</plist>
"""


def decode_k4(k4: str) -> str:
    padded = k4 + "=" * ((4 - len(k4) % 4) % 4)
    return gzip.decompress(base64.urlsafe_b64decode(padded.encode("ascii"))).decode("utf-8")


def validate(gmd_path: Path, gdlvl_path: Path) -> None:
    xml = gmd_path.read_text(encoding="utf-8")
    assert "<k>k4</k>" in xml
    start = xml.index("<k>k4</k>")
    s0 = xml.index("<s>", start) + 3
    s1 = xml.index("</s>", s0)
    raw = decode_k4(xml[s0:s1])
    header, *objects = raw.split(";")
    objects = [obj for obj in objects if obj]
    assert header.startswith("kS38,")
    assert len(objects) >= 100_000, len(objects)
    ids = []
    for obj in objects:
        parts = obj.split(",")
        mapping = dict(zip(parts[0::2], parts[1::2]))
        ids.append(int(mapping["1"]))
        assert "2" in mapping and "3" in mapping
    for needed in (8, 12, 13, 47, 111, 1329, 899):
        assert needed in ids, needed
    assert ids.count(1329) == 3

    packed = gdlvl_path.read_bytes()
    padded = packed + b"=" * ((4 - len(packed) % 4) % 4)
    decoded = gzip.decompress(base64.urlsafe_b64decode(padded)).decode("utf-8")
    assert decoded == xml
    print(f"validated objects={len(objects)} gmd={gmd_path.stat().st_size} gdlvl={gdlvl_path.stat().st_size}")


def main() -> None:
    level = LevelBuilder()
    add_scenery(level)
    build_gameplay(level)
    raw = build_header() + ";" + ";".join(level.objects)
    plist = build_plist(raw, level.count)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    gmd_path = OUT_DIR / "Last Christmas.gmd"
    gdlvl_path = OUT_DIR / "Last Christmas.gdlvl"
    gmd_path.write_text(plist, encoding="utf-8", newline="\n")
    gdlvl_path.write_bytes(base64.urlsafe_b64encode(gzip.compress(plist.encode("utf-8"), mtime=0)))
    validate(gmd_path, gdlvl_path)
    print(f"wrote {gmd_path}")
    print(f"wrote {gdlvl_path}")
    print(f"end_x={END_X:.2f} beat={BEAT:.6f}s")


if __name__ == "__main__":
    main()
