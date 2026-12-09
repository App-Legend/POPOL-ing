"""포포(포폴링 운동장 선수): 옆모습, 오른쪽을 본다. 프레임 24x28."""
from pix import Canvas, P, hexc

FW, FH = 24, 28
OY = 2  # 머리 위 여유

P.update({'V1': hexc('#c9a2ff'), 'V2': hexc('#8a5ad8'), 'V3': hexc('#563596')})

# 머리 12x12. a·b·c 머리카락(밝음→어두움), s·S·t 피부, w·x 머리띠, e 눈, r 볼
HEAD = [
    "....bbbbb...",
    "..bbaaaaabb.",
    ".baaaaaaaab.",
    "cbaaabbaaabb",
    "cwwwwwwwwwww",
    "cbxxxxxxxxxx",
    ".cbtsSSSSSS.",
    ".cbtSSSSeSS.",
    ".cbSSSSSeSSs",
    "..bSSSSrSSS.",
    "...tSSSSSt..",
    "....tttt....",
]
# 눈 감음(조는 중·어지러움)
HEAD_SHUT = [r if i not in (7, 8) else r for i, r in enumerate(HEAD)]
HEAD_SHUT[7] = ".cbtSSSSSSS."
HEAD_SHUT[8] = ".cbSSSSeeSSs"

# 코치 머리: 모자(챙이 앞으로), 콧수염 없이 눈썹만
COACH_HEAD = [
    "....xxxxx...",
    "..xxjjjjxx..",
    ".xjjjjjjjxx.",
    "cxjjjjjjjxxx",
    "cxxxxxxxxxxxxx",
    ".cbtsSSSSSS.",
    ".cbtSSSbbSS.",
    ".cbtSSSSeSS.",
    ".cbSSSSSeSSs",
    "..bSSSSrSSS.",
    "...tSSSSSt..",
    "....tttt....",
]

TEAMS = {
    'coral': (P['J1'], P['J2'], P['J3']),
    'teal': (P['T1'], P['T2'], P['T3']),
    'gold': (P['Y1'], P['Y2'], P['Y3']),
    'violet': (P['V1'], P['V2'], P['V3']),
    'navy': (P['N1'], P['N2'], P['N3']),
}


def head_key(team):
    return {
        'a': P['H1'], 'b': P['H2'], 'c': P['H3'],
        's': P['S1'], 'S': P['S2'], 't': P['S3'],
        'w': P['W1'], 'x': team[1], 'j': team[0],
        'e': P['OUT'], 'r': P['R1'],
    }


# 몸통 5x5: j·J·K 셔츠, w 번호판 띠, N 반바지 허리
TORSO = [
    "jjJJJ",
    "jJJJJ",
    "jJwwJ",
    "JJwwK",
    "NNNNN",
]
# 코치 트레이닝 상의: 남색에 코랄 줄, 호루라기 끈(y)
JACKET = [
    "jjJyJ",
    "jJJyJ",
    "cJJYJ",
    "cJJJK",
    "KKKKK",
]


def torso_key(team):
    return {'j': team[0], 'J': team[1], 'K': team[2], 'w': P['W1'], 'N': P['N2'],
            'c': P['J2'], 'y': P['W2'], 'Y': P['Y2']}


def leg(c, hip, knee, foot, near, pants=None):
    shorts = (pants or (P['N2'], P['N3']))[0 if near else 1]
    skin = P['S2'] if near else P['S3']
    hx, hy = hip
    kx, ky = hx + knee[0], hy + knee[1]
    fx, fy = hx + foot[0], hy + foot[1]
    c.line(hx, hy, kx, ky, shorts, 2)
    c.line(kx, ky, fx, fy, pants[0 if near else 1] if pants else skin, 2)
    shoe_top = P['W1'] if near else P['W2']
    shoe_bot = P['W2'] if near else P['W3']
    for i in range(-1, 3):
        c.put(fx + i, fy, shoe_top)
        c.put(fx + i, fy + 1, shoe_bot)
    c.put(fx + 2, fy + 1, P['J2'] if near else P['J3'])


def arm(c, sh, elbow, hand, near, team, sleeve_full=False):
    skin = P['S2'] if near else P['S3']
    sleeve = team[0] if near else team[2]
    sx, sy = sh
    ex, ey = sx + elbow[0], sy + elbow[1]
    hx, hy = sx + hand[0], sy + hand[1]
    c.line(sx, sy, ex, ey, sleeve if sleeve_full else skin, 2)
    c.line(ex, ey, hx, hy, skin, 2)
    c.rect(sx - 1 if near else sx, sy - 1, 2, 2, sleeve)
    c.put(hx, hy, P['S1'] if near else P['S2'])


def body(c, dy, team, legs, arms, head=HEAD, flap=None, torso=TORSO, pants=None, sleeve_full=False, head_dx=0, head_dy=0):
    dy += OY
    hip = (11, 16 + dy)
    sh = (11, 12 + dy)
    (bk, bf), (fk, ff) = legs
    (bae, bah), (fae, fah) = arms
    arm(c, (sh[0] + 1, sh[1]), bae, bah, False, team, sleeve_full)
    leg(c, (hip[0] + 1, hip[1]), bk, bf, False, pants)
    c.sprite(9, 11 + dy, torso, torso_key(team))
    c.sprite(5 + head_dx, -1 + dy + head_dy, head, head_key(team))
    if flap is not None:  # 머리띠 끈: 뒤로 휘날린다
        tail = [(3, 4), (2, 5)] if flap else [(3, 5), (2, 4)]
        for tx, ty in tail:
            c.put(tx + 1 + head_dx, ty + dy + head_dy, team[1])
            c.put(tx + head_dx, ty + dy + head_dy, team[2])
    leg(c, (hip[0] - 1, hip[1]), fk, ff, True, pants)
    arm(c, (sh[0] - 1, sh[1]), fae, fah, True, team, sleeve_full)


# 달리기 6장: 앞다리(무릎, 발) — 엉덩이 기준. 뒷다리는 3장 뒤 모양.
RUN_LEG = [((2, 4), (5, 7)), ((1, 4), (1, 8)), ((-1, 4), (-3, 7)), ((-2, 3), (-6, 4)), ((0, 4), (-3, 5)), ((3, 2), (4, 6))]
RUN_ARM = [((-2, 3), (-4, 4)), ((-1, 3), (-1, 6)), ((1, 3), (3, 4)), ((2, 2), (4, 0)), ((1, 3), (3, 3)), ((-1, 3), (-2, 5))]
RUN_BOB = [1, 0, -1, -1, 0, 1]


def run_frame(i, team='coral'):
    t = TEAMS[team]
    c = Canvas(FW, FH)
    body(c, RUN_BOB[i], t, (RUN_LEG[(i + 3) % 6], RUN_LEG[i]), (RUN_ARM[i], RUN_ARM[(i + 3) % 6]), flap=i % 2 == 0)
    c.outline()
    return c


def idle_frame(i, team='coral'):
    """출발선 대기: 제자리에서 팔을 털며 가볍게 뛴다(2장)."""
    t = TEAMS[team]
    c = Canvas(FW, FH)
    up = i % 2
    legs = (((1, 4), (1, 8 - up)), ((0, 4), (-1, 8)))
    arms = (((1, 3), (2, 6)), ((-1, 3), (-1 - up, 6 - up)))
    body(c, -up if False else 0, t, legs, arms, flap=False if up else True, head_dy=up)
    c.outline()
    return c


def dazed_frame(i, team='coral'):
    """넘어짐: 엉덩방아를 찧고 앉아 있다. 머리 위로 별 3개가 돈다(4장)."""
    t = TEAMS[team]
    c = Canvas(FW + 6, FH)
    legs = (((4, -1), (8, 1)), ((3, -2), (6, 1)))
    arms = (((-2, 3), (-4, 7)), ((1, 3), (2, 6)))
    body(c, 6, t, legs, arms, head=HEAD_SHUT, head_dy=1, head_dx=-1)
    # 무릎 반창고
    c.put(15, 21 + OY, P['W1'])
    c.outline()
    # 별: 머리 위 타원을 돈다(테두리 없이 반짝임)
    import math
    for k in range(3):
        a = (i / 4 + k / 3) * 2 * math.pi
        x = 11 + round(6 * math.cos(a))
        y = 3 + OY + round(2 * math.sin(a))
        col = P['Y1'] if math.sin(a) > 0 else P['Y2']
        for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
            c.put(x + dx, y + dy, col if (dx, dy) != (0, 0) else P['W1'])
    # 먼지
    if i % 2 == 0:
        for x, y in ((2, 24 + OY), (3, 23 + OY), (1, 23 + OY)):
            c.put(x, y, P['W2'])
    else:
        for x, y in ((1, 24 + OY), (2, 22 + OY), (0, 23 + OY)):
            c.put(x, y, P['W3'])
    return c


def sleep_frame(i, team='coral'):
    """벤치에서 조는 중(오래됨): 고개를 떨구고 Z 가 떠오른다(3장). 벤치는 배경이 그린다."""
    t = TEAMS[team]
    c = Canvas(FW + 4, FH)
    nod = 1 if i == 1 else 0
    legs = (((4, 0), (4, 4)), ((3, 0), (3, 4)))
    arms = (((1, 3), (4, 4)), ((2, 3), (5, 4)))
    body(c, 4, t, legs, arms, head=HEAD_SHUT, head_dy=1 + nod, head_dx=1)
    c.outline()
    # Z 글자 3개가 대각선으로 떠오른다
    Z = ["eeee", "...e", "..e.", ".e..", "eeee"]
    Zs = ["eee", "..e", ".e.", "e..", "eee"]
    for k in range(2):  # 두 개만: 장면마다 한 칸씩 올라간다
        step = (i + k) % 3
        x = 20 + step * 2
        y = 5 + OY - step * 3
        if step == 2:
            c.sprite(x, y, Z, {'e': P['W1']})
        elif step == 1:
            c.sprite(x, y, Zs, {'e': P['W2']})
        else:
            c.put(x, y, P['W3'])
    return c


def coach_frame(i):
    """코치: 남색 트레이닝복, 모자, 호루라기·클립보드. 1장은 호루라기를 분다."""
    t = TEAMS['navy']
    c = Canvas(FW + 4, FH)
    blow = i % 2 == 1
    legs = (((0, 4), (0, 8)), ((1, 4), (2, 8)))
    if blow:
        arms = (((-1, 3), (-1, 6)), ((2, -1), (3, -3)))
    else:
        arms = (((-1, 3), (-1, 6)), ((2, 2), (4, 2)))
    body(c, 0, (P['N1'], P['N2'], P['N3']), legs, arms, head=COACH_HEAD, torso=JACKET,
         pants=(P['N2'], P['N3']), sleeve_full=True)
    # 클립보드(앞손)
    if not blow:
        c.rect(15, 13 + OY, 3, 4, P['B2'])
        c.rect(15, 13 + OY, 3, 1, P['W3'])
        c.rect(16, 14 + OY, 1, 2, P['W1'])
    c.outline()
    if blow:  # 호루라기 소리
        for x, y in ((18, 6 + OY), (20, 5 + OY), (19, 3 + OY), (21, 8 + OY)):
            c.put(x, y, P['W1'])
        c.put(16, 9 + OY, P['Y1'])
    return c


def strip(frames):
    w = max(f.w for f in frames)
    s = Canvas(w * len(frames), FH)
    for i, f in enumerate(frames):
        s.paste(f, i * w, 0)
    return s
