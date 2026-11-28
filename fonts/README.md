# Bundled fonts

Three families ship with the app. The Inter and Noto Serif SC subsets add about
3.6 MB; with the existing MiSans and Playfair faces the whole set is about
4.1 MB, and every face is SIL OFL 1.1 or covered by its own licence file.

## MiSans (subset) - bottom tab labels

This project uses the MiSans font / 本软件使用了 MiSans 字体 - the attribution
the official MiSans FAQ asks for when the font is embedded in software.

- Font page: https://hyperos.mi.com/font/
- Archive: https://hyperos.mi.com/font-download/MiSans.zip
  - SHA-256: `b6aa1fc827035922612df8edf36e5609bca1c5441e25cd57572204569b7b81d9`
  - size: 227,880,072 bytes
- License: `MiSans-LICENSE.pdf` (《MiSans字体知识产权许可协议》, official
  PDF served next to the archive at
  https://hyperos.mi.com/font-download/MiSans字体知识产权许可协议.pdf)
  - SHA-256: `4a93a27cd2bd81b3b5ecfd0a853144a876fa26938a93a68443c67d74172fcb86`
- Build: `python tool/subset_misans.py --src <unzipped>/MiSans/ttf --out fonts`

| file | pubspec weight | used by |
|---|---|---|
| MiSans-Regular.ttf | 400 | - (reserved) |
| MiSans-Medium.ttf | 500 | unselected bottom tab label |
| MiSans-Demibold.ttf | 600 | selected bottom tab label |

Glyphs kept: `0-9`, space, `年 月 分 析 资 产 统 计`.

## Inter (subset) - Latin UI

The UI rework moved the Latin interface text from MiSans to Inter; Chinese text
falls through to the system Noto Sans CJK, so no 2 MB CJK sans face is bundled.

- Source: https://github.com/google/fonts/tree/main/ofl/inter
  (`Inter[opsz,wght].ttf`, variable)
- License: `Inter-OFL.txt` (SIL Open Font License 1.1)
- Pinned instances: wght 400 / 500 / 600 at opsz 14
- Glyphs kept: printable ASCII plus `¥ · −`
- Used by: analysis page, month popover, top bar, AI body text

| file | pubspec weight |
|---|---|
| Inter-Regular.ttf | 400 |
| Inter-Medium.ttf | 500 |
| Inter-SemiBold.ttf | 600 |

## Noto Serif SC (subset) - Chinese serif

Section headings (`今日支出`, `AI 建议`, `本月实际存款`), the month popover year
and the AI lead sentences are set in a Chinese serif. The lead sentences are
model output, so the subset cannot be a short static string list: it keeps the
full GB2312 set (6763 hanzi plus the symbol rows) so ordinary generated Chinese
renders as designed instead of dropping to a sans fallback mid-sentence.

- Source: https://github.com/google/fonts/tree/main/ofl/notoserifsc
  (`NotoSerifSC[wght].ttf`, variable)
- License: `NotoSerifSC-OFL.txt` (SIL Open Font License 1.1)
- Pinned instance: wght 500
- Glyphs kept: GB2312 hanzi + symbol rows, ASCII, `¥ · −`
- Size: 3.4 MB. This is the one deliberate size cost of the serif treatment.

| file | pubspec weight |
|---|---|
| NotoSerifSC-Medium.ttf | 500 |

## Rebuild

```sh
# 1. download the two variable fonts (URLs in the script docstring) into tool/fonts-src
# 2. pin the weights and subset
python tool/subset_ui_fonts.py --src tool/fonts-src --out fonts
```

Needs `fontTools` (with `brotli` for WOFF2 input; plain TTF input works without
it). The source archive is not committed; only the subsets are.
