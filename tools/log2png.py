#!/usr/bin/env python3
"""Render a slice of a results/*.log file as a terminal-style PNG (via headless Microsoft Edge).

python tools/log2png.py results/02-deploy-and-infer.log screenshots/01-isvc-ready.png \
    --start "Deploy InferenceService" --end "SERVICE_HOSTNAME" --title "kubectl get isvc"
"""
import argparse
import html
import math
import os
import re
import subprocess
import tempfile

EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
ANSI = re.compile(r"\x1b\[([0-9;]*)m")
COLORS = {"33": "#e5c07b", "36": "#56b6c2", "32": "#98c379", "31": "#e06c75"}
WIDTH, CHAR_W, LINE_H = 1400, 8.25, 19  # px, Consolas 15px (width: --width)


def to_html(line: str) -> str:
    out, pos, open_span = [], 0, False
    for m in ANSI.finditer(line):
        out.append(html.escape(line[pos:m.start()]))
        if open_span:
            out.append("</span>")
            open_span = False
        codes = m.group(1).split(";")
        color = next((COLORS[c] for c in codes if c in COLORS), None)
        if color:
            weight = "bold" if "1" in codes else "normal"
            out.append(f'<span style="color:{color};font-weight:{weight}">')
            open_span = True
        pos = m.end()
    out.append(html.escape(line[pos:]))
    if open_span:
        out.append("</span>")
    return "".join(out)


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("log")
    p.add_argument("png")
    p.add_argument("--start", help="first line containing this text")
    p.add_argument("--end", help="stop before the first later line containing this text")
    p.add_argument("--title", default="ecl@LAPTOP: ~/kserve-lab2")
    p.add_argument("--width", type=int, default=WIDTH)
    a = p.parse_args()

    lines = open(a.log, encoding="utf-8").read().rstrip("\n").split("\n")
    plain = [ANSI.sub("", ln) for ln in lines]
    s = next((i for i, ln in enumerate(plain) if a.start and a.start in ln), 0)
    e = next((i for i in range(s + 1, len(plain)) if a.end and a.end in plain[i]), len(lines))
    lines, plain = lines[s:e], plain[s:e]
    while lines and not plain[-1].strip():
        lines.pop(); plain.pop()

    width = a.width
    cols = int((width - 48) / CHAR_W)
    rows = sum(max(1, math.ceil(len(ln) / cols)) for ln in plain)
    height = rows * LINE_H + 90

    body = "\n".join(to_html(ln) for ln in lines)
    page = f"""<!doctype html><meta charset="utf-8"><style>
html,body{{margin:0;background:#1e1e1e}}
.bar{{height:30px;background:#2d2d2d;color:#bbb;font:13px Segoe UI,sans-serif;display:flex;align-items:center;padding:0 12px;gap:8px}}
.dot{{width:12px;height:12px;border-radius:50%;display:inline-block}}
pre{{margin:0;padding:14px 24px;color:#d4d4d4;font:15px/{LINE_H}px Consolas,'MingLiU',monospace;white-space:pre-wrap;word-break:break-all}}
</style><div class="bar"><span class="dot" style="background:#ff5f56"></span><span class="dot" style="background:#ffbd2e"></span><span class="dot" style="background:#27c93f"></span>&nbsp;{html.escape(a.title)}</div><pre>{body}</pre>"""

    with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as f:
        f.write(page)
        src = f.name
    out = os.path.abspath(a.png)
    subprocess.run([EDGE, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                    f"--window-size={width},{height}", f"--screenshot={out}", "file:///" + src.replace("\\", "/")],
                   check=True, capture_output=True)
    os.unlink(src)
    print(f"{out}  ({width}x{height}, {len(lines)} lines)")


if __name__ == "__main__":
    main()
