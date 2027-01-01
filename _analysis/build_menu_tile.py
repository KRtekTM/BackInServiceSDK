"""Makes both tiles of the dispatcher's hall for the level selection of the game: the one in colour,
and the locked one for an SDK without the hall.

usage: python _analysis/build_menu_tile.py <gray picture 1280x710> <the same in colour> ; needs ffmpeg

The game stretches a picture over the whole tile, and the strip with the name covers its
lower part. So the picture has that part black. The padlock is drawn here; the words under
it come from the game, because they are in the language of the player.
"""
import subprocess
import sys
from pathlib import Path

WIDTH, HEIGHT, SEEN = 544, 364, 304   # twice the size of the tile on a 1080p screen
DIM, LOCK = 0.5, 235
OUT = Path(__file__).parents[1] / "src/bis_telemetry/static/menu"


def in_lock(x: float, y: float) -> bool:
    x = abs(x - WIDTH / 2)
    top, bottom, half, corner = 108, 158, 33, 6
    if top <= y <= bottom and x <= half:
        dx, dy = max(0, x - half + corner), max(0, top + corner - y, y - bottom + corner)
        keyhole = x * x + (y - 128) ** 2 < 6.5 ** 2 or x < 2.8 and 128 < y < 145
        return dx * dx + dy * dy <= corner * corner and not keyhole
    if y < 88:
        return 15 <= (x * x + (y - 88) ** 2) ** 0.5 <= 24
    return y < top and 15 <= x <= 24


def main() -> None:
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", sys.argv[1], "-vf", f"scale={WIDTH}:{SEEN}:flags=area,format=gray",
                          "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    assert len(raw) == WIDTH * SEEN
    pixels = bytearray(round(value * DIM) for value in raw) + bytearray(WIDTH * (HEIGHT - SEEN))
    steps = [(i + 0.5) / 4 for i in range(4)]
    for y in range(60, 162):
        for x in range(230, 314):
            part = sum(in_lock(x + a, y + b) for a in steps for b in steps) / 16
            if part:
                pixels[y * WIDTH + x] = round(pixels[y * WIDTH + x] * (1 - part) + LOCK * part)
    OUT.mkdir(exist_ok=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "gray", "-s", f"{WIDTH}x{HEIGHT}", "-i", "-",
                    "-pix_fmt", "rgb24", "-frames:v", "1", str(OUT / "dispecink-zamceny.png")], input=bytes(pixels), check=True)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", sys.argv[2], "-vf",
                    f"scale={WIDTH}:{SEEN}:flags=area,pad={WIDTH}:{HEIGHT}:0:0:black,format=rgb24", "-frames:v", "1", str(OUT / "dispecink.png")], check=True)


if __name__ == "__main__":
    main()
