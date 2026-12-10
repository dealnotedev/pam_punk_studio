def _bowl(font, left, bottom, right, top, stem, bar, *, mirror=False):
    """Build a straight spine and a bowl with the original face's diagonal cuts."""
    cut = min(76 + 0.22 * stem, (top - bottom) * 0.33)
    inside_cut = min(max(8, cut - 0.29 * (stem + bar)), (top - bottom - 2 * bar) * 0.4)
    outer = [
        (left, bottom), (right - cut, bottom), (right, bottom + cut),
        (right, top - cut), (right - cut, top), (left, top),
    ]
    inner = [
        (left + stem, bottom + bar),
        (right - stem - inside_cut, bottom + bar),
        (right - stem, bottom + bar + inside_cut),
        (right - stem, top - bar - inside_cut),
        (right - stem - inside_cut, top - bar),
        (left + stem, top - bar),
    ]
    if mirror:
        outer = [(left + right - x, y) for x, y in outer]
        inner = [(left + right - x, y) for x, y in inner]
    return tuple(
        font.poly(outer[i - 1], outer[i], inner[i], inner[i - 1])
        for i in range(len(outer))
    )


def _fit_bounds(font, letter, *, mirror=False):
    return font.fit(letter, *font.box(letter), mirror=mirror)


def _barred_c(font, letter, source, bar, *, mirror=False):
    left, bottom, right, top = font.box(source)
    span = right - left
    middle = (top + bottom) / 2
    start, end = (left + 0.34 * span, right) if mirror else (left, right - 0.34 * span)
    font.glyph(
        letter, font.width(source),
        _fit_bounds(font, source, mirror=mirror),
        font.rect(start, middle - bar / 2, end, middle + bar / 2),
    )


def _lower_ze(font):
    left, bottom, right, top = font.box('c')
    stem, bar = font.lower_stem, font.lower_bar
    span = right - left
    height = top - bottom
    cut = min(76 + 0.22 * stem, height * 0.19)
    inside = max(18, cut - 0.29 * (stem + bar))
    waist = bottom + 0.50 * height
    join = min(0.55 * stem, 0.10 * height)
    start = left + 0.29 * span
    tail = bottom + bar + inside + 0.53 * stem
    head = top - bar - inside - 0.53 * stem
    font.glyph(
        'з', font.width('c'),
        font.poly(
            (left, bottom + cut), (left, tail), (left + stem, tail),
            (left + stem, bottom + bar + inside), (left + stem + inside, bottom + bar),
            (right - stem - inside, bottom + bar), (right - stem, bottom + bar + inside),
            (right - stem, waist - bar / 2 - inside), (right - stem - inside, waist - bar / 2),
            (start, waist - bar / 2), (start, waist + bar / 2),
            (right - stem - inside, waist + bar / 2), (right - stem, waist + bar / 2 + inside),
            (right - stem, top - bar - inside), (right - stem - inside, top - bar),
            (left + stem + inside + 4, top - bar), (left + stem + 4, top - bar - inside),
            (left + stem + 4, head), (left + 4, head), (left + 4, top - cut),
            (left + 4 + cut, top), (right - cut, top), (right, top - cut),
            (right, waist + join), (right - join, waist), (right, waist - join),
            (right, bottom + cut), (right - cut, bottom), (left + cut, bottom),
        ),
    )


def _phi(font, letter, source, stem, baseline, ascender, bowl_bottom, bowl_top):
    left, _, native_right, _ = font.box(source)
    right = left + 1.17 * (native_right - left)
    center = (left + right) / 2
    font.glyph(
        letter, right + font.width(source) - native_right,
        font.fit(source, left, bowl_bottom, right, bowl_top),
        font.rect(center - stem / 2, baseline, center + stem / 2, ascender),
    )


def _yu(font, letter, source, height, stem, bar, side, gap):
    native_left, bottom, native_right, top = font.box(source)
    left = side + stem + gap
    right = left + (native_right - native_left) * 0.91
    font.glyph(
        letter, right + font.width(source) - native_right,
        font.fit(source, left, bottom, right, top),
        font.rect(side, 0, side + stem, height),
        font.rect(side, height / 2 - bar / 2, left + stem * 0.78, height / 2 + bar / 2),
    )


def _signs(font, letters, height, stem, bar, left, right, advance):
    soft, hard, yery = letters
    bowl_top = height * 0.60 + bar * 0.18
    bowl = _bowl(font, left, 0, right, bowl_top, stem, bar)
    spine = font.rect(left, 0, left + stem, height)
    font.glyph(soft, advance, spine, *bowl)

    arm = 0.18 * height
    font.glyph(
        hard, advance + arm * 0.70,
        font.rect(left + arm, 0, left + arm + stem, height),
        font.rect(left - arm * 0.30, height - bar, left + arm + stem, height),
        *_bowl(font, left + arm, 0, right + arm * 0.70, bowl_top, stem, bar),
    )

    second_side = right + 0.12 * height
    font.glyph(
        yery, advance + second_side + stem - right,
        spine, *bowl, font.rect(second_side, 0, second_side + stem, height),
    )


def _ya(font, letter, height, stem, bar, left, right, advance):
    bowl_bottom = height * 0.45 - bar * 0.18
    bowl_span = right - left
    join = bowl_bottom + bar * 0.75
    lower_left = left - 0.045 * bowl_span
    font.glyph(
        letter, advance,
        font.rect(right - stem, 0, right, height),
        *_bowl(font, left, bowl_bottom, right, height, stem, bar, mirror=True),
        font.poly(
            (lower_left, 0), (lower_left + stem * 1.12, 0),
            (left + 0.46 * bowl_span + stem * 0.77, join),
            (left + 0.46 * bowl_span - stem * 0.30, join),
        ),
    )


def draw(font):
    cap, x = font.cap, font.xheight
    stem, bar, side = font.stem, font.bar, font.side
    small_stem, small_bar, small_side = font.lower_stem, font.lower_bar, font.lower_side
    cap_right = font.box('B')[2]
    lower_right = font.box('h')[2] + 0.022 * x
    lower_advance = font.width('h') + 0.022 * x

    font.glyph(
        'Б', font.width('B'),
        font.rect(side, 0, side + stem, cap),
        font.rect(side, cap - bar, cap_right - 0.055 * cap, cap),
        *_bowl(font, side, 0, cap_right, 0.61 * cap, stem, bar),
    )

    lo, _, hi, _ = font.box('o')
    span = hi - lo
    end = hi - 0.02 * span
    lift = cap - x
    font.glyph(
        'б', font.width('o'), _fit_bounds(font, 'o'),
        font.poly(
            (lo, 0.48 * x), (lo, x - 0.52 * small_stem),
            (lo + 0.52 * small_stem, x + 0.30 * lift),
            (lo + 0.31 * span, x + 0.62 * lift),
            (end - 0.17 * span, cap - 0.16 * lift), (end, cap + 0.04 * lift),
            (end, cap + 0.04 * lift - 0.91 * small_bar),
            (end - 0.12 * span, cap - 0.11 * lift - 0.91 * small_bar),
            (lo + 0.34 * span, x + 0.62 * lift - 0.92 * small_bar),
            (lo + small_stem, x - 0.48 * small_stem), (lo + small_stem, 0.48 * x),
        ),
    )

    waist = 0.52 * x
    font.glyph(
        'в', lower_advance,
        *_bowl(font, small_side, 0, lower_right, waist + small_bar / 2, small_stem, small_bar),
        *_bowl(font, small_side, waist - small_bar / 2, lower_right - 0.035 * x, x,
               small_stem, small_bar),
    )

    l3, b3, r3, t3 = font.box('3')
    font.glyph('З', font.width('3') + 0.034 * cap, font.fit('3', l3, b3, r3 + 0.034 * cap, t3))
    _lower_ze(font)

    _barred_c(font, 'Э', 'C', bar, mirror=True)
    _barred_c(font, 'э', 'c', small_bar, mirror=True)
    _barred_c(font, 'Є', 'C', bar)
    _barred_c(font, 'є', 'c', small_bar)

    _phi(font, 'Ф', 'O', stem, 0, cap, 0.14 * cap, 0.86 * cap)
    _phi(font, 'ф', 'o', small_stem, -0.425 * x, cap - 0.08 * lift, 0, x)

    _yu(font, 'Ю', 'O', cap, stem, bar, side, 0.19 * cap)
    _yu(font, 'ю', 'o', x, small_stem, small_bar, small_side, 0.20 * x)

    _signs(font, 'ЬЪЫ', cap, stem, bar, side, cap_right, font.width('B'))
    _signs(font, 'ьъы', x, small_stem, small_bar, small_side, lower_right, lower_advance)

    _ya(font, 'Я', cap, stem, bar, font.box('O')[0], font.width('R') - side, font.width('R'))
    _ya(font, 'я', x, small_stem, small_bar, font.box('o')[0], lower_right, lower_advance)
