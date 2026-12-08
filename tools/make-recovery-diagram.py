#!/usr/bin/env python3
"""Draw the JIDU6811 UBI / recovery layout diagram."""

from PIL import Image, ImageDraw, ImageFont
from pathlib import Path

W, H = 1800, 1180
BG = "#F4F7FB"
INK = "#16202E"
MUTED = "#5B6B7F"
LINE = "#D7DFEA"
WHITE = "#FFFFFF"

BLUE = "#3E6FA8"
GREEN = "#4E8F5A"
ORANGE = "#D98A2B"
RED = "#C94F4F"
GRAY = "#DCE3EC"
DARK = "#263445"

FONT_DIR = Path(r"C:\Windows\Fonts")
def font(name, size):
    return ImageFont.truetype(str(FONT_DIR / name), size)

F_TITLE = font("segoeuib.ttf", 44)
F_SUB = font("segoeui.ttf", 22)
F_H2 = font("segoeuib.ttf", 29)
F_BODY = font("segoeui.ttf", 22)
F_SMALL = font("segoeui.ttf", 19)
F_BOLD = font("segoeuib.ttf", 22)
F_MONO = font("consola.ttf", 19)
F_BAR = font("segoeuib.ttf", 21)
F_BAR_SMALL = font("segoeui.ttf", 18)

img = Image.new("RGB", (W, H), BG)
d = ImageDraw.Draw(img)

def rr(xy, r, fill, outline=None, width=1):
    d.rounded_rectangle(xy, radius=r, fill=fill, outline=outline, width=width)

def text(xy, s, f, fill=INK, anchor="la", spacing=4):
    d.multiline_text(xy, s, font=f, fill=fill, anchor=anchor, spacing=spacing)

def center(xy, s, f, fill=INK, spacing=4):
    d.multiline_text(xy, s, font=f, fill=fill, anchor="mm", spacing=spacing)

def arrow(x1, y1, x2, y2, color=MUTED, width=3, head=12):
    d.line((x1, y1, x2, y2), fill=color, width=width)
    if y2 > y1:
        d.polygon([(x2, y2), (x2 - head // 2, y2 - head), (x2 + head // 2, y2 - head)], fill=color)
    elif y2 < y1:
        d.polygon([(x2, y2), (x2 - head // 2, y2 + head), (x2 + head // 2, y2 + head)], fill=color)
    else:
        d.polygon([(x2, y2), (x2 - head, y2 - head // 2), (x2 - head, y2 + head // 2)], fill=color)

# Header
text((80, 54), "JIDU6811 OpenWrt — recovery layout after overlay", F_TITLE, INK)
text((80, 116), "225 MiB merged UBI (mtd23 = 235,929,600 bytes)  ·  schematic, not to scale", F_SUB, MUTED)

# UBI bar
bar_y = 190
bar_h = 96
bar_x = 80
bar_w = W - 160
segments = [
    ("kernel", "~4.9 MiB", 220, BLUE),
    ("rootfs", "squashfs ~11.5 MiB", 270, GREEN),
    ("rootfs_data", "overlay · 64 MiB max", 380, ORANGE),
    ("recovery", "initramfs · 19 MiB", 310, RED),
    ("free", "~113 MiB", bar_w - 220 - 270 - 380 - 310, GRAY),
]
gap = 6
x = bar_x
for name, size, w, color in segments:
    fg = DARK if color == GRAY else WHITE
    rr((x, bar_y, x + w, bar_y + bar_h), 10, color)
    center((x + w / 2, bar_y + 34), name, F_BAR, fg)
    center((x + w / 2, bar_y + 66), size, F_BAR_SMALL, fg)
    x += w + gap

# Annotations under the bar
note_y = bar_y + bar_h + 18
text((bar_x + 220 + 270 + 380 / 2, note_y), "your config, packages,\nrestore-stock, /etc/recovery.md5", F_SMALL, MUTED, anchor="ma", spacing=3)
text((bar_x + 220 + 270 + 380 + 310 / 2, note_y), "OpenWrt initramfs kernel\nboots entirely from RAM", F_SMALL, MUTED, anchor="ma", spacing=3)
text((bar_x + 220 + 270 + 380 + 310 + (bar_w - 220 - 270 - 380 - 310) / 2, note_y), "room for future\nUBI volumes", F_SMALL, MUTED, anchor="ma", spacing=3)

# Panels
panel_top = 370
panel_h = 700
left = (80, panel_top, 870, panel_top + panel_h)
right = (930, panel_top, 1720, panel_top + panel_h)
rr(left, 18, WHITE, LINE)
rr(right, 18, WHITE, LINE)

# Panel headers
rr((left[0], left[1], left[2], left[1] + 66), 18, "#EAF1FA")
rr((left[0], left[1] + 48, left[2], left[1] + 66), 0, "#EAF1FA")
text((left[0] + 28, left[1] + 18), "Normal boot — default", F_H2, BLUE)

rr((right[0], right[1], right[2], right[1] + 66), 18, "#FBEDED")
rr((right[0], right[1] + 48, right[2], right[1] + 66), 0, "#FBEDED")
text((right[0] + 28, right[1] + 18), "Recovery boot — stock restore", F_H2, RED)

def flow_box(x, y, w, h, title, sub=None, accent=BLUE, mono=False):
    rr((x, y, x + w, y + h), 12, "#F8FAFD", LINE)
    rr((x, y, x + 7, y + h), 3, accent)
    f = F_MONO if mono else F_BOLD
    text((x + 24, y + 12), title, f, INK)
    if sub:
        text((x + 24, y + 42), sub, F_SMALL, MUTED)

# Left flow
lx = left[0] + 40
lw = left[2] - left[0] - 80
y = left[1] + 94
flow_box(lx, y, lw, 76, "U-Boot", "bootcmd = ubi part ubi; ubi read ... kernel; bootm", BLUE, mono=False)
arrow(lx + lw / 2, y + 76, lx + lw / 2, y + 108, BLUE)
y += 108
flow_box(lx, y, lw, 76, "kernel volume", "community OpenWrt kernel", BLUE)
arrow(lx + lw / 2, y + 76, lx + lw / 2, y + 108, BLUE)
y += 108
flow_box(lx, y, lw, 76, "rootfs + rootfs_data", "squashfs + 64 MiB overlay", BLUE)
arrow(lx + lw / 2, y + 76, lx + lw / 2, y + 108, BLUE)
y += 108
flow_box(lx, y, lw, 76, "OpenWrt LuCI", "192.168.1.1  ·  normal web UI", BLUE)
text((lx, y + 110), "Backup / reset / sysupgrade keep working here.", F_SMALL, MUTED)

# Right flow
rx = right[0] + 40
rw = right[2] - right[0] - 80
y = right[1] + 92
flow_box(rx, y, rw, 64, "SSH: restore-stock", "checks recovery volume, saves normal boot env", RED, mono=True)
arrow(rx + rw / 2, y + 64, rx + rw / 2, y + 90, RED)
y += 90
flow_box(rx, y, rw, 64, "bootcmd → recovery volume", "reboot into the 19 MiB initramfs", RED, mono=True)
arrow(rx + rw / 2, y + 64, rx + rw / 2, y + 90, RED)
y += 90
flow_box(rx, y, rw, 64, "RAM initramfs", "recovery system, 192.168.1.1", RED)
arrow(rx + rw / 2, y + 64, rx + rw / 2, y + 90, RED)
y += 90
flow_box(rx, y, rw, 64, "LuCI — bare OpenWrt", "no Jio stock button; normal LuCI only", RED)
arrow(rx + rw / 2, y + 64, rx + rw / 2, y + 90, RED)
y += 90
flow_box(rx, y, rw, 64, "Laptop: stock.img + restore.sh", "225 MiB image served over HTTP", RED, mono=True)
arrow(rx + rw / 2, y + 64, rx + rw / 2, y + 90, RED)
y += 90
flow_box(rx, y, rw, 64, "write /dev/mtd23 → stock Jio", "192.168.31.1 after reboot", RED)

# Footer note
fy = panel_top + panel_h + 24
rr((80, fy, W - 80, fy + 92), 14, "#FFF8E8", "#E8C77A")
text((108, fy + 16), "What the recovery LuCI does not have", F_BOLD, "#7A5410")
text((108, fy + 48), "There is no “Restore Jio stock” button in LuCI. The stock image stays on the laptop; the write is triggered by restore-stock + restore.sh (or RESTORE.cmd on Windows).", F_SMALL, "#6B4A10")

out = Path(__file__).resolve().parent.parent / "docs" / "images" / "recovery-layout.png"
out.parent.mkdir(parents=True, exist_ok=True)
img.save(out, "PNG")
print(out)
