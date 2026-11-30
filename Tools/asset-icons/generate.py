#!/usr/bin/env python3
"""Döviz rozetlerini (yuvarlak bayrak) SVG olarak çizer (specs/06 §5). Özgün çizim; yazı tipi kullanılmaz.

    python3 Tools/asset-icons/generate.py

Çıktı: App/Resources/Assets.xcassets/Varlik/<ad>.imageset
"""
import json
import math
import os

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..", "App/Resources/Assets.xcassets/Varlik")
C = 32


def pt(angle, r, cx=C, cy=C):
    a = math.radians(angle)
    return cx + r * math.cos(a), cy + r * math.sin(a)


def star(r, n=5, inner=0.382, cx=C, cy=C, rot=-90, fill="#FFF"):
    points = [pt(rot + i * 180 / n, r if i % 2 == 0 else r * inner, cx, cy) for i in range(2 * n)]
    return '<path d="M' + " L".join(f"{x:.2f} {y:.2f}" for x, y in points) + f' Z" fill="{fill}"/>'


def flag(content):
    return (f'<defs><clipPath id="c"><circle cx="32" cy="32" r="29"/></clipPath></defs><g clip-path="url(#c)">{content}</g>'
            '<circle cx="32" cy="32" r="28.4" fill="none" stroke="#000" stroke-opacity="0.14" stroke-width="1.2"/>')


def usd():
    h = 58 / 9
    out = '<rect x="3" y="3" width="58" height="58" fill="#F7F7F5"/>'
    out += "".join(f'<rect x="3" y="{3 + i * h:.2f}" width="58" height="{h:.2f}" fill="#C8102E"/>' for i in range(0, 9, 2))
    out += f'<rect x="3" y="3" width="31" height="{5 * h:.2f}" fill="#0A3161"/>'
    return flag(out + "".join(star(2.7, cx=x, cy=y, fill="#FFF") for x, y in
                              [(19, 9.5), (28, 9.5), (14.5, 16), (23.5, 16), (10, 22.5), (19, 22.5), (28, 22.5), (14.5, 29), (23.5, 29)]))


def eur():
    return flag('<rect x="3" y="3" width="58" height="58" fill="#003399"/>'
                + "".join(star(3.9, cx=pt(a, 18)[0], cy=pt(a, 18)[1], fill="#FFCC00") for a in range(0, 360, 30)))


def gbp():
    line = lambda d, w, c: f'<path d="{d}" stroke="{c}" stroke-width="{w}" fill="none"/>'
    x = "M3 3 L61 61 M61 3 L3 61"
    return flag('<rect x="3" y="3" width="58" height="58" fill="#012169"/>' + line(x, 12, "#FFF")
                # Kırmızı çapraz, gerçek bayraktaki gibi kollarda kaydırılmış.
                + line("M32 35.4 L60 63.4 M32 28.6 L4 0.6 M28.6 32 L0.6 60 M35.4 32 L63.4 4", 4.2, "#C8102E")
                + line("M32 3 V61 M3 32 H61", 15, "#FFF") + line("M32 3 V61 M3 32 H61", 9, "#C8102E"))


def chf():
    return flag('<rect x="3" y="3" width="58" height="58" fill="#D52B1E"/><path d="M26 16 H38 V26 H48 V38 H38 V48 H26 V38 H16 V26 H26 Z" fill="#FFF"/>')


FX = {"USD": usd(), "EUR": eur(), "GBP": gbp(), "CHF": chf()}


def write(name, body):
    folder = os.path.join(ROOT, f"{name}.imageset")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, f"{name}.svg"), "w") as file:
        file.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">{body}</svg>\n')
    contents = {"images": [{"filename": f"{name}.svg", "idiom": "universal"}], "info": {"author": "xcode", "version": 1},
                "properties": {"preserves-vector-representation": True, "template-rendering-intent": "original"}}
    with open(os.path.join(folder, "Contents.json"), "w") as file:
        json.dump(contents, file, indent=2)
        file.write("\n")


if __name__ == "__main__":
    os.makedirs(ROOT, exist_ok=True)
    with open(os.path.join(ROOT, "Contents.json"), "w") as file:
        json.dump({"info": {"author": "xcode", "version": 1}}, file, indent=2)
        file.write("\n")
    for key, body in FX.items():
        write(f"varlik-fx-{key}", body)
