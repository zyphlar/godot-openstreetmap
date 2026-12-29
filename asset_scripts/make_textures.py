#!/usr/bin/env python3
"""Paints the textures of the vehicle demo from random numbers. Needs numpy, scipy and Pillow, and only has to run again after a change here.

Pass the names of textures to paint only those. All of them repeat without a seam."""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy.spatial import cKDTree

FOLDER = Path(__file__).parents[1] / "openstreetmap_demos" / "car" / "materials"
LUMINANCE = np.array([0.2126, 0.7152, 0.0722])


def noise(size, detail, seed):
    """Returns soft noise from -1 to 1, and a higher detail gives smaller spots."""
    random = np.random.default_rng(seed)
    x, y = np.meshgrid(np.fft.rfftfreq(size) * size, np.fft.fftfreq(size) * size)
    result = np.fft.irfft2(np.fft.rfft2(random.standard_normal((size, size))) * np.exp(-((np.hypot(x, y) / detail) ** 2)), (size, size))
    return result / np.abs(result).max()


def to_linear(color):
    return np.where(color <= 0.04045, color / 12.92, ((color + 0.055) / 1.055) ** 2.4)


def set_brightness(color, brightness):
    """Scales a picture to the average linear brightness that its material expects."""
    low, high = 0.0, 4.0
    for _ in range(30):
        middle = 0.5 * (low + high)
        is_darker = (to_linear(np.clip(color * middle, 0, 1)) @ LUMINANCE).mean() < brightness
        low, high = (middle, high) if is_darker else (low, middle)
    return color * low


def save(name, color):
    mode = "RGBA" if color.shape[2] == 4 else "RGB"
    Image.fromarray((np.clip(color, 0, 1) * 255 + 0.5).astype(np.uint8), mode).save(FOLDER / name, **({"quality": 88} if name.endswith(".jpg") else {"optimize": True}))


def save_normals(name, height, strength):
    """Turns heights into directions for the light, with green pointing up."""
    across = np.roll(height, -1, 1) - np.roll(height, 1, 1)
    down = np.roll(height, -1, 0) - np.roll(height, 1, 0)
    normal = np.dstack([-strength * across, strength * down, np.ones_like(height)])
    save(name, normal / np.linalg.norm(normal, axis=2, keepdims=True) * 0.5 + 0.5)


def cells(size, columns, rows, shift):
    """Returns the place in a pattern of shifted blocks from 0 to 1 in both directions, and the number of the block."""
    y, x = np.mgrid[0:size, 0:size] / size
    row = np.floor(y * rows)
    along = x * columns + shift * (row % 2)
    return along % 1, y * rows % 1, (np.floor(along) % columns + row * columns).astype(int)


def bricks():
    """Covers 1.4 meters of a wall in width and 3 meters in height."""
    size, columns, rows = 1024, 6, 24
    u, v, number = cells(size, columns, rows, 0.5)
    random = np.random.default_rng(1)
    rough = noise(size, 180, 2)
    edge = np.minimum(np.minimum(u, 1 - u) * 1.4 / columns, np.minimum(v, 1 - v) * 3.0 / rows)
    brick = np.clip((edge - 0.005 - 0.002 * noise(size, 60, 3)) / 0.005, 0, 1)
    shade = random.uniform(0.9, 1.07, columns * rows)[number] * (1 + 0.12 * rough + 0.07 * noise(size, 20, 4))
    warm = random.uniform(-0.015, 0.015, columns * rows)[number]
    stone = np.dstack([0.72 + warm, 0.7 + 0 * warm, 0.63 - warm]) * shade[..., None]
    mortar = np.array([0.5, 0.49, 0.46]) * (1 + 0.15 * noise(size, 250, 5))[..., None]
    save("bricks.jpg", set_brightness(mortar + (stone - mortar) * brick[..., None], 0.419))
    save_normals("bricks_normal.jpg", brick + 0.25 * rough, 1.6)


def draw_blades(draw, size, blades, seed, wrap):
    """Draws curved blades of grass, each as foot, direction, length, width and color."""
    random = np.random.default_rng(seed)
    for x, y, angle, length, width, color in blades:
        bend = random.uniform(-0.7, 0.7)
        steps = np.linspace(0, 1, 6)
        turn = angle + bend * steps
        middle = np.cumsum(np.column_stack([np.cos(turn), np.sin(turn)]) * length / 6, axis=0)
        half = 0.5 * width * (1 - steps**2)[:, None] * np.column_stack([-np.sin(turn), np.cos(turn)])
        outline = np.concatenate([middle + half, (middle - half)[::-1]]) + [x, y]
        for dx in (-size, 0, size) if wrap else (0,):
            for dy in (-size, 0, size) if wrap else (0,):
                shifted = outline + [dx, dy]
                if shifted.max(0).min() > 0 and shifted.min(0).max() < size:
                    draw.polygon([tuple(p) for p in shifted], fill=color)


def lawn():
    size = 1024
    random = np.random.default_rng(6)
    image = Image.new("RGB", (2 * size, 2 * size), (52, 74, 28))
    blades = []
    for i in range(26000):
        depth = i / 26000
        color = np.array([95, 150, 45]) * (0.45 + 0.75 * depth) * random.uniform(0.8, 1.2) + random.uniform(0, 34) * np.array([1, 0.7, 0.1])
        blades.append((*random.uniform(0, 2 * size, 2), random.uniform(0, 2 * np.pi), random.uniform(50, 130), random.uniform(5, 10), tuple(np.clip(color, 0, 255).astype(int))))
    draw_blades(ImageDraw.Draw(image), 2 * size, blades, 7, True)
    color = np.asarray(image.resize((size, size), Image.LANCZOS)) / 255
    save("lawn.jpg", color * (1 + 0.1 * noise(size, 5, 8))[..., None] * AVERAGE_LAWN / color.mean((0, 1)))


def water():
    """Light that bends in small waves gathers in a net of bright lines."""
    size = 1024
    random = np.random.default_rng(9)
    y, x = np.mgrid[0:size, 0:size] / size
    light = 0
    for layer, count in enumerate((90, 210)):
        points = random.uniform(0, 1, (count, 2))
        moved = np.dstack([x + 0.035 * noise(size, 7, 10 + layer), y + 0.035 * noise(size, 7, 20 + layer)]) % 1
        near = cKDTree(points, boxsize=1).query(moved.reshape(-1, 2), k=2)[0]
        gap = (near[:, 1] - near[:, 0]).reshape(size, size) * np.sqrt(count)
        light = light + np.exp(-gap * 9) / (layer + 1)
    shade = 0.92 + 0.08 * noise(size, 6, 30)
    color = np.array([0.09, 0.55, 0.86]) * shade[..., None] + np.array([0.5, 0.36, 0.12]) * light[..., None] * 0.6
    save("water.jpg", color * AVERAGE_WATER / color.mean((0, 1)))


def flat_roof():
    """Shows gravel on a flat roof, with the seams of the sheets below it."""
    size = 256
    y, x = np.mgrid[0:size, 0:size] / size
    seam = np.exp(-((np.minimum(x, 1 - x) * size / 1.5) ** 2)) + np.exp(-((np.minimum(y, 1 - y) * size / 1.5) ** 2))
    gray = (0.72 + 0.09 * noise(size, 90, 11) + 0.05 * noise(size, 5, 12)) * (1 - 0.18 * np.clip(seam, 0, 1))
    save("flat_roof.png", set_brightness(gray[..., None] * np.array([0.98, 1.0, 1.02]), 0.491))


def roof_tiles():
    """Shows rows of round tiles, and each row lies on top of the one below it."""
    size, columns, rows = 512, 6, 6
    y, x = np.mgrid[0:size, 0:size] / size
    shade = np.zeros((size, size))
    random = np.random.default_rng(13)
    tone = random.uniform(0.86, 1.12, (rows, columns))
    # Starts at the bottom, because every row covers the upper ends of the one below it
    for order in range(rows, -2, -1):
        along = x * columns + 0.5 * (order % 2)
        across = along % 1 - 0.5
        down = y * rows - order
        end = 1.0 + 0.32 * np.sqrt(np.clip(1 - (2.02 * across) ** 2, 0, 1))
        gap = 1 - 0.45 * np.exp(-(((0.5 - np.abs(across)) / 0.03) ** 2))
        rim = 1 - 0.5 * np.exp(-(((end - down) / 0.05) ** 2))
        value = tone[order % rows, (np.floor(along) % columns).astype(int)] * (0.78 + 0.26 * np.clip(down, 0, 1.3)) * rim * gap
        shade = np.where((down > -0.3) & (down < end), value, shade)
    shade *= 1 + 0.06 * noise(size, 120, 14)
    save("roof_tiles.png", set_brightness(shade[..., None] * np.array([0.80, 0.52, 0.42]), 0.331))


def grass_blades():
    """Only the brightness and the outline count, because the material colors the blades."""
    size = 1024
    random = np.random.default_rng(15)
    image = Image.new("RGBA", (size, size), (70, 70, 50, 0))
    blades = []
    for i in range(60):
        lean = random.normal(0, 0.2)
        x = 0.5 * size + 0.42 * size * random.uniform(-1, 1)
        length = size * random.uniform(0.35, 0.92) * (1 - 0.5 * abs(x / size - 0.5))
        tone = random.uniform(0.6, 1.15)
        blades.append((x, size + 50, -0.5 * np.pi + lean, length, random.uniform(16, 30), (*(int(c * tone) for c in (74, 74, 52)), 255)))
    draw_blades(ImageDraw.Draw(image), size, blades, 16, False)
    color = np.asarray(image.resize((512, 512), Image.LANCZOS)) / 255
    color = color.copy()
    # Blades are darker near the ground
    color[..., :3] *= np.linspace(1.25, 0.5, 512)[:, None, None]
    save("grass_blades.png", color)


ROOM = 256


def rooms():
    """Paints five rooms, one in each row, with the left wall, the back wall, the right wall, the ceiling and the floor. The wall color shows through everywhere else."""
    scale = 3
    size = ROOM * scale
    sheet = Image.new("RGBA", (5 * size, 5 * size), (0, 0, 0, 0))
    random = np.random.default_rng(17)
    woods = [(118, 78, 46), (92, 60, 40), (150, 110, 70), (70, 62, 58), (196, 188, 176)]
    tones = [(170, 60, 50), (50, 90, 150), (60, 120, 80), (200, 150, 60), (110, 80, 130), (220, 215, 200), (50, 55, 65)]

    def tone():
        return tones[random.integers(len(tones))]

    def dark(color, share):
        return tuple(int(c * share) for c in color)

    for row in range(5):
        wood = woods[row]
        cell = [Image.new("RGBA", (size, size), (0, 0, 0, 0)) for _ in range(5)]
        pens = [ImageDraw.Draw(image) for image in cell]

        def box(wall, x, y, width, height, color):
            pens[wall].rectangle([x * size, y * size, (x + width) * size, (y + height) * size], fill=(*color, 255))

        def picture(wall, x, y, width, height):
            box(wall, x, y, width, height, dark(wood, 0.7))
            box(wall, x + 0.015, y + 0.015, width - 0.03, height - 0.03, (225, 220, 205))
            sky = tone()
            box(wall, x + 0.035, y + 0.035, width - 0.07, height - 0.07, sky)
            box(wall, x + 0.035, y + 0.6 * height, width - 0.07, 0.4 * height - 0.035, dark(sky, 0.6))

        def door(wall, x):
            box(wall, x - 0.02, 0.28, 0.34, 0.72, dark(wood, 0.75))
            box(wall, x, 0.3, 0.3, 0.7, wood)
            for y in (0.36, 0.68):
                box(wall, x + 0.05, y, 0.2, 0.25, dark(wood, 0.85))
            box(wall, x + 0.255, 0.64, 0.025, 0.02, (200, 180, 110))

        def shelf(wall, x, width, top):
            box(wall, x, top, width, 1 - top, dark(wood, 0.8))
            levels = int((1 - top) / 0.15)
            for level in range(levels):
                y = top + 0.02 + level * (1 - top) / levels
                height = (1 - top) / levels - 0.03
                box(wall, x + 0.015, y, width - 0.03, height, dark(wood, 0.45))
                place = x + 0.02
                while place < x + width - 0.05:
                    thick = random.uniform(0.012, 0.03)
                    if random.random() < 0.85:
                        tall = height * random.uniform(0.6, 0.95)
                        box(wall, place, y + height - tall, thick * 0.9, tall, tone())
                    place += thick

        def desk(wall, x, width):
            box(wall, x, 0.74, width, 0.03, wood)
            for leg in (x + 0.01, x + width - 0.035):
                box(wall, leg, 0.77, 0.025, 0.23, dark(wood, 0.7))
            box(wall, x + 0.36 * width, 0.56, 0.3, 0.16, (28, 30, 34))
            box(wall, x + 0.36 * width + 0.012, 0.572, 0.276, 0.13, (120, 165, 205))
            box(wall, x + 0.36 * width + 0.13, 0.72, 0.04, 0.02, (28, 30, 34))
            box(wall, x + 0.3 * width, 0.8, 0.2, 0.05, (45, 48, 55))
            box(wall, x + 0.3 * width + 0.09, 0.85, 0.02, 0.15, (45, 48, 55))

        def sofa(wall, x, width, color):
            box(wall, x, 0.68, width, 0.26, dark(color, 0.8))
            box(wall, x - 0.03, 0.74, 0.08, 0.2, color)
            box(wall, x + width - 0.05, 0.74, 0.08, 0.2, color)
            for i in range(2):
                box(wall, x + 0.055 + i * (width - 0.11) / 2, 0.8, (width - 0.11) / 2 - 0.01, 0.11, color)
            box(wall, x + 0.02, 0.94, 0.03, 0.06, dark(wood, 0.5))
            box(wall, x + width - 0.05, 0.94, 0.03, 0.06, dark(wood, 0.5))

        def plant(wall, x):
            box(wall, x - 0.045, 0.88, 0.09, 0.12, (165, 95, 65))
            for i in range(26):
                angle, length = random.uniform(-2.7, -0.45), random.uniform(0.1, 0.28)
                foot = np.array([x, 0.88])
                tip = foot + length * np.array([np.cos(angle), np.sin(angle)])
                green = (int(random.uniform(40, 80)), int(random.uniform(95, 150)), 50)
                pens[wall].line([*(foot * size), *(tip * size)], fill=(*green, 255), width=int(0.014 * size))

        def lamp(wall, x):
            box(wall, x - 0.006, 0.5, 0.012, 0.48, (60, 60, 62))
            box(wall, x - 0.05, 0.98, 0.1, 0.02, (60, 60, 62))
            pens[wall].polygon([(p[0] * size, p[1] * size) for p in ((x - 0.04, 0.38), (x + 0.04, 0.38), (x + 0.08, 0.52), (x - 0.08, 0.52))], fill=(250, 235, 190, 255))

        side = 0 if row % 2 else 2
        door(side, 0.32)
        if row == 0:
            sofa(1, 0.2, 0.6, (90, 110, 140)); picture(1, 0.32, 0.3, 0.34, 0.24); lamp(1, 0.9); shelf(2 - side, 0.25, 0.45, 0.3)
        elif row == 1:
            desk(1, 0.14, 0.7); picture(1, 0.12, 0.28, 0.18, 0.22); plant(1, 0.92); picture(2 - side, 0.3, 0.32, 0.36, 0.26)
        elif row == 2:
            shelf(1, 0.08, 0.5, 0.22); plant(1, 0.76); sofa(2 - side, 0.22, 0.55, (150, 85, 60)); picture(2 - side, 0.36, 0.34, 0.26, 0.2)
        elif row == 3:
            box(1, 0.16, 0.8, 0.68, 0.2, wood); box(1, 0.26, 0.46, 0.48, 0.29, (20, 22, 26)); box(1, 0.275, 0.475, 0.45, 0.26, (70, 90, 120)); lamp(1, 0.08); shelf(2 - side, 0.3, 0.4, 0.5); picture(2 - side, 0.38, 0.2, 0.22, 0.2)
        else:
            picture(1, 0.1, 0.32, 0.2, 0.26); picture(1, 0.4, 0.28, 0.2, 0.3); picture(1, 0.7, 0.32, 0.2, 0.26); box(1, 0.2, 0.8, 0.6, 0.04, wood); box(1, 0.24, 0.84, 0.04, 0.16, wood); box(1, 0.72, 0.84, 0.04, 0.16, wood); plant(2 - side, 0.5)
        # A round or a long light on the ceiling
        if row % 2:
            box(3, 0.2, 0.42, 0.6, 0.12, (255, 250, 235))
        else:
            pens[3].ellipse([0.38 * size, 0.38 * size, 0.62 * size, 0.62 * size], fill=(255, 245, 215, 255))
        floor = floors(row, wood)
        cell[4].paste(floor.resize((size, size), Image.NEAREST))
        for column, image in enumerate(cell):
            sheet.paste(image, (column * size, row * size))
    sheet = sheet.resize((5 * ROOM, 5 * ROOM), Image.BOX)
    save("rooms.png", np.asarray(sheet) / 255)


def floors(row, wood):
    """Returns boards, tiles, a carpet or a pattern for the floor of a room."""
    size = ROOM
    if row in (0, 3):
        u, v, number = cells(size, 2, 8, 0.5)
        shade = np.random.default_rng(18 + row).uniform(0.8, 1.1, 16)[number] * np.where((v < 0.05) | (u < 0.01), 0.6, 1) * (1 + 0.1 * noise(size, 40, 19))
        color = np.array(woods_floor[row]) * shade[..., None]
    elif row == 1:
        color = np.array([112, 118, 126]) * (1 + 0.25 * noise(size, 110, 20))[..., None]
    else:
        u, v, number = cells(size, 6, 6, 0)
        y, x = np.mgrid[0:size, 0:size] * 6 // size
        light = np.array([205, 200, 190]) if row == 2 else np.array([175, 105, 80])
        other = np.array([80, 82, 86]) if row == 2 else np.array([160, 92, 70])
        color = np.where(((x + y) % 2)[..., None] == 1, light, other) * np.where((u < 0.05) | (v < 0.05), 0.7, 1)[..., None]
    return Image.fromarray(np.clip(color, 0, 255).astype(np.uint8), "RGB")


woods_floor = {0: (165, 112, 68), 3: (125, 88, 60)}
# The materials of the ground are made for these average colors
AVERAGE_LAWN = np.array([0.477, 0.7, 0.349])
AVERAGE_WATER = np.array([0.156, 0.658, 0.913])

if __name__ == "__main__":
    PAINTERS = {function.__name__: function for function in (bricks, lawn, water, flat_roof, roof_tiles, grass_blades, rooms)}
    for name in sys.argv[1:] or PAINTERS:
        PAINTERS[name]()
        print("painted", name)
