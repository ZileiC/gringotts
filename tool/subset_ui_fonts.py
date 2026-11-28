"""Build the two UI font subsets Gringotts bundles.

Inter carries the Latin UI text; Noto Serif SC carries the Chinese serif
headings and the AI lead sentences. Both upstream files are variable fonts
from the Google Fonts repository (SIL Open Font License 1.1). This script pins
the weights the app actually uses and keeps only the glyphs the app can show,
so the fonts stay small enough to bundle.

Inputs (download once into --src, keeping these names):

    Inter[opsz,wght].ttf          -> save as Inter-VF.ttf
    NotoSerifSC[wght].ttf         -> save as NotoSerifSC-VF.ttf

    https://raw.githubusercontent.com/google/fonts/main/ofl/inter/Inter%5Bopsz,wght%5D.ttf
    https://raw.githubusercontent.com/google/fonts/main/ofl/notoserifsc/NotoSerifSC%5Bwght%5D.ttf

Outputs (into --out, referenced by pubspec.yaml):

    Inter-Regular.ttf / Inter-Medium.ttf / Inter-SemiBold.ttf
    NotoSerifSC-Medium.ttf

Rebuild:

    python tool/subset_ui_fonts.py --src tool/fonts-src --out fonts
"""

from __future__ import annotations

import argparse
import os

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

# Latin UI: printable ASCII plus the money marks the redesign uses.
LATIN_CHARS = "".join(chr(c) for c in range(0x20, 0x7F)) + "\u00a5\u00b7\u2212"

def gb2312_chars() -> str:
    """All GB2312 hanzi (level 1 + level 2) plus its symbol rows."""
    chars: list[str] = []
    for hi in range(0xA1, 0xF8):
        for lo in range(0xA1, 0xFF):
            try:
                ch = bytes((hi, lo)).decode("gb2312")
            except UnicodeDecodeError:
                continue
            chars.append(ch)
    return "".join(chars)


def pin_axis(font: TTFont, axes: dict[str, float]) -> TTFont:
    return instancer.instantiateVariableFont(
        font, axes, inplace=True, updateFontNames=True
    )


def subset_font(font: TTFont, text: str) -> TTFont:
    options = subset.Options()
    options.layout_features = ["*"]
    options.name_IDs = ["*"]
    options.name_languages = ["*"]
    options.notdef_outline = True
    options.recalc_bounds = True
    options.retain_gids = False
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(text=text)
    subsetter.subset(font)
    return font


def save(font: TTFont, path: str) -> None:
    font.flavor = None
    font.save(path)
    print(f"{os.path.basename(path)}: {os.path.getsize(path):,} bytes")


def build_inter(src: str, out: str) -> None:
    for weight, name in ((400, "Regular"), (500, "Medium"), (600, "SemiBold")):
        font = TTFont(os.path.join(src, "Inter-VF.ttf"))
        pin_axis(font, {"wght": weight, "opsz": 14})
        subset_font(font, LATIN_CHARS)
        save(font, os.path.join(out, f"Inter-{name}.ttf"))


def build_noto_serif(src: str, out: str) -> None:
    font = TTFont(os.path.join(src, "NotoSerifSC-VF.ttf"))
    pin_axis(font, {"wght": 500})
    subset_font(font, gb2312_chars() + LATIN_CHARS)
    save(font, os.path.join(out, "NotoSerifSC-Medium.ttf"))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", default="tool/fonts-src")
    parser.add_argument("--out", default="fonts")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    build_inter(args.src, args.out)
    build_noto_serif(args.src, args.out)


if __name__ == "__main__":
    main()
