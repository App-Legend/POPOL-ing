"""포폴링 운동장 3차 시안: 손으로 찍는 도트 그림 도구."""
from PIL import Image

def hexc(h, a=255):
    h = h.lstrip('#')
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)

# 한 팔레트로 통일한다(밝은 쪽은 왼쪽 위에서 빛).
P = {
    'OUT': hexc('#1a1c2c'),
    'S1': hexc('#ffe2c6'), 'S2': hexc('#f4b88e'), 'S3': hexc('#cf8360'),
    'H1': hexc('#6e4a3c'), 'H2': hexc('#4a2e2a'), 'H3': hexc('#2c1b1e'),
    'J1': hexc('#ff8c5e'), 'J2': hexc('#e4572e'), 'J3': hexc('#a6392a'),
    'N1': hexc('#4d6fd6'), 'N2': hexc('#2f3f86'), 'N3': hexc('#1f275a'),
    'W1': hexc('#ffffff'), 'W2': hexc('#c3cbd8'), 'W3': hexc('#8b95a8'),
    'Y1': hexc('#ffe08a'), 'Y2': hexc('#f2b84b'), 'Y3': hexc('#b9782c'),
    'G1': hexc('#a7f070'), 'G2': hexc('#38b764'), 'G3': hexc('#257164'),
    'T1': hexc('#73eff7'), 'T2': hexc('#41a6f6'), 'T3': hexc('#3b5dc9'),
    'R1': hexc('#ff8a80'), 'R2': hexc('#e5484d'), 'R3': hexc('#9a2b3a'),
    'K1': hexc('#94b0c2'), 'K2': hexc('#566c86'), 'K3': hexc('#333c57'),
    'B1': hexc('#c08a5a'), 'B2': hexc('#8c5a3c'), 'B3': hexc('#5c3a2e'),
}
CLEAR = (0, 0, 0, 0)


class Canvas:
    def __init__(self, w, h, bg=CLEAR):
        self.w, self.h = w, h
        self.px = [[bg for _ in range(w)] for _ in range(h)]

    def put(self, x, y, c):
        if c is None:
            return
        x, y = int(round(x)), int(round(y))
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = c

    def get(self, x, y):
        if 0 <= x < self.w and 0 <= y < self.h:
            return self.px[y][x]
        return CLEAR

    def rect(self, x, y, w, h, c):
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.put(xx, yy, c)

    def sprite(self, x, y, rows, key, flip=False):
        for j, row in enumerate(rows):
            if flip:
                row = row[::-1]
            for i, ch in enumerate(row):
                if ch in '. ':
                    continue
                self.put(x + i, y + j, key[ch])

    def line(self, x0, y0, x1, y1, c, width=1):
        x0, y0, x1, y1 = round(x0), round(y0), round(x1), round(y1)
        dx, dy = abs(x1 - x0), -abs(y1 - y0)
        sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
        err = dx + dy
        while True:
            for ox in range(width):
                for oy in range(width):
                    self.put(x0 + ox - (width - 1) // 2, y0 + oy - (width - 1) // 2, c)
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    def outline(self, c=None, diag=False):
        """빈 칸 중 그림과 닿은 칸을 테두리로(바깥 선)."""
        c = c or P['OUT']
        mark = []
        for y in range(self.h):
            for x in range(self.w):
                if self.px[y][x][3]:
                    continue
                nb = [(1, 0), (-1, 0), (0, 1), (0, -1)]
                if diag:
                    nb += [(1, 1), (-1, -1), (1, -1), (-1, 1)]
                if any(self.get(x + a, y + b)[3] and self.get(x + a, y + b) != c for a, b in nb):
                    mark.append((x, y))
        for x, y in mark:
            self.px[y][x] = c

    def paste(self, other, x, y):
        for j in range(other.h):
            for i in range(other.w):
                c = other.px[j][i]
                if c[3]:
                    self.put(x + i, y + j, c)

    def image(self, scale=1):
        im = Image.new('RGBA', (self.w, self.h))
        im.putdata([c for row in self.px for c in row])
        if scale != 1:
            im = im.resize((self.w * scale, self.h * scale), Image.NEAREST)
        return im
