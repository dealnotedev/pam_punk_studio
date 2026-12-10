def draw(font):
    cap = font.cap
    xheight = font.xheight
    stem = font.stem
    bar = font.bar
    side = font.side
    lower_stem = font.lower_stem
    lower_bar = font.lower_bar
    lower_side = font.lower_side
    upright_width = font.width('H')
    lower_width = font.width('n')

    def gamma(letter, hook, advance, left, right, height, vertical, horizontal):
        parts = [
            font.rect(left, 0, left + vertical, height),
            font.rect(left, height - horizontal, right, height),
        ]
        if hook:
            parts.append(
                font.rect(right - vertical, height - horizontal, right, height + height * 0.17)
            )
        font.glyph(letter, advance, *parts)

    gamma('Г', False, font.width('F'), side, font.box('F')[2], cap, stem, bar)
    gamma('Ґ', True, font.width('F'), side, font.box('F')[2], cap, stem, bar)
    gamma_width = lower_width * 0.74
    gamma_right = gamma_width - lower_side * 0.56
    gamma('г', False, gamma_width, lower_side, gamma_right, xheight, lower_stem, lower_bar)
    gamma('ґ', True, gamma_width, lower_side, gamma_right, xheight, lower_stem, lower_bar)

    right = upright_width - side
    lower_right = lower_width - lower_side
    font.glyph(
        'П', upright_width,
        font.rect(side, 0, side + stem, cap),
        font.rect(side, cap - bar, right, cap),
        font.rect(right - stem, 0, right, cap),
    )
    outer_corner = 92 + (lower_stem - 74) * 0.32
    inner_corner = outer_corner - lower_stem * 0.58
    font.glyph(
        'п', lower_width,
        font.poly(
            (lower_side, 0), (lower_side, xheight),
            (lower_right - outer_corner, xheight), (lower_right, xheight - outer_corner),
            (lower_right, 0), (lower_right - lower_stem, 0),
            (lower_right - lower_stem, xheight - lower_bar - inner_corner),
            (lower_right - lower_stem - inner_corner, xheight - lower_bar),
            (lower_side + lower_stem, xheight - lower_bar), (lower_side + lower_stem, 0),
        ),
    )

    n_left, n_bottom, n_right, n_top = font.box('N')
    font.glyph('И', font.width('N'), font.fit('N', n_left, n_bottom, n_right, n_top, mirror=True))
    diagonal = lower_stem - 2
    diagonal_rise = lower_bar * 1.42 + 10
    font.glyph(
        'и', lower_width,
        font.poly(
            (lower_side, 0), (lower_side, xheight),
            (lower_side + lower_stem, xheight), (lower_side + lower_stem, diagonal_rise),
            (lower_right - diagonal, xheight), (lower_right, xheight),
            (lower_right, 0), (lower_right - lower_stem, 0),
            (lower_right - lower_stem, xheight - diagonal_rise), (lower_side + diagonal, 0),
        ),
    )

    def el_outline(left, right, height, vertical, horizontal):
        shoulder = left + (right - left) * 0.29
        return font.poly(
            (left, 0), (left, horizontal),
            (left + vertical * 0.35, horizontal), (shoulder, height),
            (right, height), (right, 0),
            (right - vertical, 0), (right - vertical, height - horizontal),
            (shoulder + vertical * 0.78, height - horizontal),
            (left + vertical * 1.15, horizontal * 0.55),
            (left + vertical * 0.67, 0),
        )

    lower_foot = max(24, round(lower_side * 0.55))
    upper_foot = max(22, round(side * 0.50))
    font.glyph('Л', upright_width, el_outline(upper_foot, right, cap, stem, bar))
    font.glyph('л', lower_width, el_outline(lower_foot, lower_right, xheight, lower_stem, lower_bar))

    def de(letter, advance, foot, height, vertical, horizontal, drop):
        left = foot
        right_edge = advance - foot
        # Leave room for the leftward descender of Latin j in mixed filenames.
        right_bearing = max(foot, 12 - font.box('j')[0])
        font.glyph(
            letter, right_edge + right_bearing,
            el_outline(left + vertical * 0.56, right_edge - vertical * 0.56, height, vertical, horizontal),
            font.rect(left, 0, right_edge, horizontal),
            font.rect(left, -drop, left + vertical * 0.88, horizontal),
            font.rect(right_edge - vertical * 0.88, -drop, right_edge, horizontal),
        )

    de('Д', upright_width + 66, upper_foot, cap, stem, bar, cap * 0.20)
    de('д', lower_width + 58, lower_foot, xheight, lower_stem, lower_bar, xheight * 0.25)

    def zhe(letter, source, advance, edge, height, vertical):
        middle = advance / 2
        font.glyph(
            letter, advance,
            font.fit(source, edge, 0, middle + vertical / 2, height, mirror=True),
            font.fit(source, middle - vertical / 2, 0, advance - edge, height),
            font.rect(middle - vertical / 2, 0, middle + vertical / 2, height),
        )

    zhe('Ж', 'K', font.width('M') + 116, font.box('V')[0] + 10, cap, stem)

    ka_right = font.box('k')[2]
    ka_inner = lower_side + lower_stem
    ka_reach = ka_right - ka_inner
    ka_middle = xheight * 0.52
    arm_join = ka_inner + ka_reach * (0.33 - (lower_stem - 74) * 0.00164)
    font.glyph(
        'к', font.width('k'),
        font.poly(
            (lower_side, xheight), (ka_inner, xheight),
            (ka_inner, ka_middle + lower_bar / 2), (arm_join, ka_middle + lower_bar / 2),
            (ka_right - 10 - lower_stem * 1.10, xheight), (ka_right - 10, xheight),
            (ka_inner + ka_reach * 0.52, ka_middle), (ka_right, 0),
            (ka_right - lower_stem * 1.10, 0), (arm_join, ka_middle - lower_bar / 2),
            (ka_inner, ka_middle - lower_bar / 2), (ka_inner, 0), (lower_side, 0),
        ),
    )
    zhe('ж', 'к', font.width('w') + 65, max(7, font.box('v')[0] + 5), xheight, lower_stem)

    def lower_join(letter, advance, edge, height, vertical, horizontal, middle=False, tail=False):
        right_edge = advance - edge
        parts = [
            font.rect(edge, 0, edge + vertical, height),
            font.rect(edge, 0, right_edge, horizontal),
            font.rect(right_edge - vertical, 0, right_edge, height),
        ]
        if middle:
            center = advance / 2
            parts.append(font.rect(center - vertical / 2, 0, center + vertical / 2, height))
        if tail:
            extension = vertical * 0.34
            drop = 128 if height == cap else 116
            parts.append(
                font.rect(right_edge - vertical + extension, -drop, right_edge + extension, horizontal)
            )
            advance += extension
        font.glyph(letter, advance, *parts)

    lower_join('Ц', upright_width, side, cap, stem, bar, tail=True)
    lower_join('ц', lower_width, lower_side, xheight, lower_stem, lower_bar, tail=True)
    sha_width = font.width('W') + 52
    lower_sha_width = font.width('w') + 46
    lower_join('Ш', sha_width, side, cap, stem, bar, middle=True)
    lower_join('ш', lower_sha_width, lower_side, xheight, lower_stem, lower_bar, middle=True)
    lower_join('Щ', sha_width, side, cap, stem, bar, middle=True, tail=True)
    lower_join('щ', lower_sha_width, lower_side, xheight, lower_stem, lower_bar, middle=True, tail=True)

    def che(letter, advance, edge, height, vertical, horizontal, corner):
        right_edge = advance - edge
        inner_corner = corner - vertical * 0.57
        crossbar = height * 0.50 - horizontal / 2
        font.glyph(
            letter, advance,
            font.poly(
                (edge, height), (edge + vertical, height),
                (edge + vertical, crossbar + horizontal + inner_corner),
                (edge + vertical + inner_corner, crossbar + horizontal),
                (right_edge - vertical, crossbar + horizontal), (right_edge - vertical, height),
                (right_edge, height), (right_edge, 0), (right_edge - vertical, 0),
                (right_edge - vertical, crossbar), (edge + corner, crossbar),
                (edge, crossbar + corner),
            ),
        )

    che('Ч', upright_width - 16, side, cap, stem, bar, 110 + (stem - 76) / 12)
    che('ч', lower_width - 15, lower_side, xheight, lower_stem, lower_bar, outer_corner)
