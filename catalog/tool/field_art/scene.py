"""운동장 배경(옆에서 본 경기장). 논리 크기 106x296(가장 작을 때). 앱이 패널에 맞춰 늘리고, 길면 잔디를 이어 붙인다."""
import random
from pix import Canvas, P, hexc
import runner  # noqa: F401  (보라 팔레트 등록)

W, H = 106, 296
LANE_TOP, LANE_H, LANES = 44, 28, 6
TRACK_BOTTOM = LANE_TOP + LANE_H * LANES  # 212

FONT = {  # 3x5 글자
    'P': ["ee.", "e.e", "ee.", "e..", "e.."],
    'O': [".e.", "e.e", "e.e", "e.e", ".e."],
    'L': ["e..", "e..", "e..", "e..", "eee"],
    'I': ["eee", ".e.", ".e.", ".e.", "eee"],
    'N': ["e.e", "eee", "eee", "e.e", "e.e"],
    'G': [".ee", "e..", "e.e", "e.e", ".ee"],
    '-': ["...", "...", "eee", "...", "..."],
    '1': [".e.", "ee.", ".e.", ".e.", "eee"],
    '2': ["ee.", "..e", ".e.", "e..", "eee"],
    '3': ["ee.", "..e", ".e.", "..e", "ee."],
    '4': ["e.e", "e.e", "eee", "..e", "..e"],
    '5': ["eee", "e..", "ee.", "..e", "ee."],
    '6': [".ee", "e..", "ee.", "e.e", ".e."],
}


def text(c, x, y, s, col):
    for ch in s:
        if ch == ' ':
            x += 2
            continue
        c.sprite(x, y, FONT[ch], {'e': col})
        x += 4
    return x


DAY = {
    'sky': [hexc('#41a6f6'), hexc('#5cc4f8'), hexc('#73eff7')],
    'cloud': (P['W1'], P['W2']),
    'stand': (hexc('#566c86'), hexc('#333c57'), hexc('#262b44')),
    'board': (hexc('#1a1c2c'), hexc('#0e0f1a'), hexc('#24273c')),
    'track': (hexc('#4d6fd6'), hexc('#3b5dc9'), hexc('#30489e')),
    'line': P['W1'],
    'grass': (hexc('#5ac96e'), hexc('#38b764'), hexc('#2a9a5a'), hexc('#257164')),
    'wall': (P['J2'], hexc('#29366f')),
    'crowd': [P['S2'], P['S3'], P['H2'], P['J2'], P['T2'], P['Y2'], P['V2'], P['W1'], P['G2'], P['J1']],
    'light': None,
}

NIGHT = {
    'sky': [hexc('#0e0f1f'), hexc('#161a33'), hexc('#1f2547')],
    'cloud': (hexc('#2b3157'), hexc('#232849')),
    'stand': (hexc('#2b3350'), hexc('#1d2238'), hexc('#141829')),
    'board': (hexc('#07080f'), hexc('#05060b'), hexc('#141629')),
    'track': (hexc('#2c4590'), hexc('#213574'), hexc('#18275a')),
    'line': hexc('#e8ecf6'),
    'grass': (hexc('#2f7d4a'), hexc('#22653d'), hexc('#1a5233'), hexc('#123c29')),
    'wall': (hexc('#c9472a'), hexc('#1c2452')),
    'crowd': [hexc('#c99a7a'), hexc('#9a6a52'), hexc('#3a2626'), hexc('#b94a2a'), hexc('#3486c4'), hexc('#c49440'), hexc('#6a4aa8'), hexc('#c9cfe0'), hexc('#2c8a50')],
    'light': (hexc('#fff6c8'), hexc('#ffe08a')),
}


def background(pal, crowd_frame=0, seed=7, board=True, with_props=True):
    rnd = random.Random(seed)
    c = Canvas(W, H)
    # 하늘: 세 띠, 경계는 바둑판 디더
    bands = [(0, 6), (6, 11), (11, 16)]
    for k, (a, b) in enumerate(bands):
        c.rect(0, a, W, b - a, pal['sky'][k])
        if k:
            for x in range(0, W, 2):
                c.put(x + (a % 2), a, pal['sky'][k - 1])
    if pal['light'] is None:  # 구름
        for cx, cy, w in ((14, 6, 12), (70, 3, 16), (92, 12, 9)):
            c.rect(cx, cy, w, 3, pal['cloud'][0])
            c.rect(cx + 2, cy - 2, w - 6, 2, pal['cloud'][0])
            c.rect(cx + 1, cy + 3, w - 2, 1, pal['cloud'][1])
    else:  # 밤: 별
        for _ in range(26):
            x, y = rnd.randrange(W), rnd.randrange(16)
            c.put(x, y, P['W1'] if rnd.random() < .35 else hexc('#8b95c9'))
    # 관중석: 지붕 → 계단식 관중 → 난간
    top = 16
    c.rect(0, top, W, 2, pal['stand'][2])
    c.rect(0, top + 2, W, 18, pal['stand'][1])
    for r in range(4):
        y = top + 3 + r * 4
        c.rect(0, y + 3, W, 1, pal['stand'][0])  # 계단 앞턱
        for x in range(1 + (r % 2), W - 1, 3):
            if rnd.random() < .12:
                continue
            col = rnd.choice(pal['crowd'])
            head = pal['crowd'][rnd.choice([0, 0, 1, 2])]
            lift = 1 if (crowd_frame and (x // 3 + r) % 3 == 0) else 0
            c.put(x, y - lift, head)
            c.put(x, y + 1 - lift, col)
            c.put(x + 1, y + 1 - lift, col)
            if lift:  # 손을 든 관중
                c.put(x + 1, y - 2, head)
    # 경기장 조명 탑(밤에는 켜짐)
    for lx in (4, 99):
        c.rect(lx, 2, 3, 22, pal['stand'][2])
        c.rect(lx - 2, 1, 7, 3, pal['stand'][2])
        lamp = pal['light'][0] if pal['light'] else hexc('#c3cbd8')
        for i in range(3):
            c.put(lx - 1 + i * 2, 2, lamp)
    # 전광판(가운데 위). 글자는 화면이 HTML 로 얹는다.
    bx, by, bw, bh = 23, 2, 60, 22
    if not board:
        bw = 0
    if bw:
        c.rect(bx + 6, by + bh, 2, 6, pal['stand'][2])
        c.rect(bx + bw - 8, by + bh, 2, 6, pal['stand'][2])
        c.rect(bx - 1, by - 1, bw + 2, bh + 2, P['OUT'])
        c.rect(bx, by, bw, bh, pal['board'][0])
        c.rect(bx + 2, by + 2, bw - 4, bh - 4, pal['board'][1])
        for y in range(by + 2, by + bh - 2, 2):
            for x in range(bx + 2 + (y // 2) % 2, bx + bw - 2, 2):
                c.put(x, y, pal['board'][2])
        c.rect(bx, by + bh - 1, bw, 1, hexc('#e4572e'))
    # 광고판 벽: 코랄 판에 POPOLING
    wy = top + 20
    c.rect(0, wy, W, 7, pal['wall'][1])
    for px in (-14, 38, 90):
        c.rect(px, wy, 36, 7, pal['wall'][0])
        c.rect(px, wy, 36, 1, P['J1'] if not pal['light'] else hexc('#e0623e'))
        text(c, px + 3, wy + 1, 'POPOLING', P['W1'])
    # 맨 가장자리 줄은 글자 없이 판 색만: 앱이 패널 양옆을 이 줄로 늘려 채운다(글자가 가로줄로 늘어나지 않게)
    for ex in (0, W - 1):
        c.rect(ex, wy + 1, 1, 5, pal['wall'][0])
    c.rect(0, wy + 7, W, 1, P['OUT'])
    # 트랙 6레인
    for i in range(LANES):
        y0 = LANE_TOP + i * LANE_H
        c.rect(0, y0, W, LANE_H, pal['track'][1])
        c.rect(0, y0 + 1, W, 2, pal['track'][0])
        c.rect(0, y0 + LANE_H - 3, W, 3, pal['track'][2])
        for _ in range(70):  # 고무 바닥 알갱이. 맨 가장자리 줄은 비운다(앱이 양옆을 그 줄로 늘려 채운다)
            x, y = rnd.randrange(1, W - 1), y0 + 3 + rnd.randrange(LANE_H - 6)
            c.put(x, y, pal['track'][rnd.choice([0, 2])])
        c.rect(0, y0, W, 1, pal['line'])
        # 출발 상자와 레인 번호
        c.rect(1, y0 + 4, 7, 9, pal['track'][2])
        text(c, 3, y0 + 6, str(i + 1), pal['line'])
        c.rect(10, y0 + 1, 1, LANE_H - 1, pal['line'])  # 출발선
        for yy in range(y0 + 1, y0 + LANE_H):  # 결승선 체크무늬
            for xx in (W - 5, W - 4, W - 3, W - 2):
                c.put(xx, yy, P['W1'] if (xx + yy) % 2 else P['OUT'])
    c.rect(0, TRACK_BOTTOM, W, 1, pal['line'])
    c.rect(0, TRACK_BOTTOM + 1, W, 2, hexc('#c3cbd8') if not pal['light'] else hexc('#8b95a8'))
    # 잔디: 깎은 줄무늬 + 잎 점
    gy = TRACK_BOTTOM + 3
    for x in range(0, W):
        band = (x // 12) % 2
        c.rect(x, gy, 1, H - gy, pal['grass'][1 if band else 2])
    for _ in range(140):  # 맨 가장자리 줄은 비운다(위와 같은 까닭)
        x, y = rnd.randrange(1, W - 1), gy + rnd.randrange(H - gy)
        c.put(x, y, pal['grass'][0] if rnd.random() < .6 else pal['grass'][3])
    # 출발 대기 구역: 흰 선과 콘
    c.rect(6, gy + 30, 46, 1, hexc('#e8f5e8'))
    for cx in (8, 50):
        c.sprite(cx - 2, gy + 24, ["..o..", ".oJo.", ".oWo.", "oJJJo", "ooooo"], {'o': P['OUT'], 'J': P['J2'], 'W': P['W1']})
    # 벤치(오래된 프로젝트가 쉰다)
    bench_y = H - 22
    c.rect(54, bench_y, 44, 3, P['B1'])
    c.rect(54, bench_y + 3, 44, 1, P['B3'])
    c.rect(54, bench_y - 6, 44, 2, P['B2'])  # 등받이
    c.rect(54, bench_y - 6, 44, 1, P['B1'])
    for lx in (57, 74, 94):
        c.rect(lx, bench_y + 4, 2, 6, P['B3'])
        c.rect(lx, bench_y - 4, 2, 4, P['B3'])
    # 물통·수건
    c.sprite(99, bench_y - 3, [".oo.", "oTTo", "oTto", "oTTo", "oooo"], {'o': P['OUT'], 'T': P['T2'], 't': P['T1']})
    c.rect(60, bench_y - 1, 6, 1, P['W1'])
    if with_props:
        props(c, pal)
    if pal['light']:
        glow(c, pal)
    return c


# 장면 배치(논리 좌표). 화면 HTML 도 같은 값을 쓴다.
def feet_top(lane):
    """레인 [lane] 에 선 선수 그림(높이 28)의 맨 위 y."""
    return LANE_TOP + lane * LANE_H + LANE_H - 2 - 27


GY = TRACK_BOTTOM + 3
LAYOUT = {
    'dazed': (12, feet_top(0)),
    'run': (26, feet_top(1)),
    'hurdle': (30, LANE_TOP + 2 * LANE_H + 12),
    'crowd': [(14, feet_top(3) - 2, 'violet'), (21, feet_top(3) - 1, 'gold'), (28, feet_top(3), 'teal')],
    'idle': [(14, GY + 4, 'coral'), (28, GY + 4, 'teal')],
    'sleep': (58, H - 44),
    'coach': (2, H - 30),
}


def shadow(c, cx, y, w, pal):
    dark = pal['track'][2] if y < TRACK_BOTTOM else pal['grass'][3]
    for x in range(cx - w // 2, cx + w // 2 + 1):
        c.put(x, y, dark)
    for x in range(cx - w // 2 + 2, cx + w // 2 - 1):
        c.put(x, y + 1, dark)


def props(c, pal):
    """허들·그림자처럼 장면마다 고정된 것."""
    hx, hy = LAYOUT['hurdle']
    c.sprite(hx, hy, ["oooooooo", "oWWJJWWo", "oooooooo", "o......o", "o......o", "o......o", "o......o", "oo....oo"],
             {'o': P['OUT'], 'W': P['W1'], 'J': P['J2']})
    shadow(c, hx + 4, hy + 8, 10, pal)
    x, y = LAYOUT['dazed']
    shadow(c, x + 14, y + 27, 18, pal)
    x, y = LAYOUT['run']
    shadow(c, x + 12, y + 27, 9, pal)
    for x, y, _ in LAYOUT['crowd']:
        shadow(c, x + 12, feet_top(3) + 27, 9, pal)
    for x, y, _ in LAYOUT['idle']:
        shadow(c, x + 11, y + 27, 9, pal)
    x, y = LAYOUT['coach']
    shadow(c, x + 11, y + 27, 9, pal)


def glow(c, pal):
    """밤: 조명 탑 둘레 빛무리, 내려오는 빛줄기(디더), 트랙 위 빛웅덩이."""
    lit = pal['light'][1]

    def mix(x, y, k):
        base = c.get(x, y)
        if base[3]:
            c.put(x, y, tuple(min(255, int(base[i] * (1 - k) + lit[i] * k)) for i in range(3)) + (255,))
    for lx in (5, 100):
        for y in range(0, 7):  # 빛무리
            for x in range(lx - 6, lx + 7):
                d = abs(x - lx) + abs(y - 2) * 2
                if d < 7 and (x + y) % 2 == 0:
                    mix(x, y, .45 - d * .05)
        for y in range(6, LANE_TOP - 8):  # 빛줄기: 관중석까지만(트랙은 빛웅덩이로)
            spread = 2 + (y - 6) // 3
            toward = 1 if lx < W // 2 else -1
            cx = lx + toward * (y - 6) // 2
            for x in range(cx - spread, cx + spread + 1):
                if 0 <= x < W and (x * 3 + y) % 5 == 0:
                    mix(x, y, .22)
    for cx, cy, rx, ry in ((30, 70, 30, 14), (78, 120, 30, 16), (40, 200, 36, 20)):  # 빛웅덩이
        for y in range(cy - ry, cy + ry):
            for x in range(cx - rx, cx + rx):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 < 1:
                    d = ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2
                    if d < .55 or (d < .8 and (x + y) % 2 == 0):
                        mix(x, y, .14 if d < .55 else .08)


def speed_tile():
    """달리는 레인에 겹쳐 흘려 보낼 속도선(투명 바탕). 32x28, 가로로 이어진다."""
    c = Canvas(32, LANE_H)
    for x0, y, w in ((2, 7, 6), (18, 12, 9), (9, 18, 5), (25, 21, 4)):
        for i in range(w):
            c.put(x0 + i, y, (255, 255, 255, 110 if i < w - 2 else 60))
    return c


def grass_tile(pal=None, seed=11, h=24):
    """잔디 조각(106x24). 패널이 길면 앱이 출발 대기 자리와 벤치 사이에 이어 붙여 늘린다.
    줄무늬는 배경과 같은 자리라 위아래로 이어 붙여도 끊기지 않는다. 잎 점은 배경과 같은 밀도."""
    pal = pal or DAY
    rnd = random.Random(seed)
    c = Canvas(W, h)
    for x in range(W):
        c.rect(x, 0, 1, h, pal['grass'][1 if (x // 12) % 2 else 2])
    for _ in range(round(140 * h / (H - TRACK_BOTTOM - 3))):
        x, y = rnd.randrange(1, W - 1), rnd.randrange(h)
        c.put(x, y, pal['grass'][0] if rnd.random() < .6 else pal['grass'][3])
    return c
