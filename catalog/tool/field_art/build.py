"""개발 홈 운동장 그림(낮 경기장, #216)을 catalog/assets/field/ 에 다시 만든다.

쓰는 법: 이 폴더에서 `python -B build.py` (Pillow 가 필요하다: `pip install pillow`).

- 그림 1칸 = 논리 1칸. 배경은 6레인 106x296(가장 작을 때)이고, 앱이 패널 크기에 맞춰 늘린다.
  패널이 길면 잔디 조각(grass.png)을 출발 대기 자리와 벤치 사이에 이어 붙이고, 짧으면 양옆을 배경 맨 가장자리 줄로 채운다.
- 선수 그림은 한 장 높이 28칸이고, 동작 장면을 가로로 이어 붙인다.
- 배경에는 허들·그림자를 넣지 않는다. 선수가 서는 자리는 앱이 프로젝트 상태로 정하고, 그림자도 앱이 그린다.
- 장면 수·자리는 catalog/lib/src/field/field_art.dart 와 맞아야 한다.
"""
import os

from pix import Canvas
from runner import coach_frame, dazed_frame, idle_frame, run_frame, sleep_frame
from scene import DAY, W, background, grass_tile, speed_tile

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'field')


def save(c, name):
    c.image(1).save(os.path.join(OUT, f'{name}.png'), optimize=True)


def crop(c, x, y, w, h):
    o = Canvas(w, h)
    for j in range(h):
        for i in range(w):
            o.put(i, j, c.get(x + i, y + j))
    return o


def hstrip(frames):
    w = frames[0].w
    s = Canvas(w * len(frames), frames[0].h)
    for i, f in enumerate(frames):
        s.paste(f, i * w, 0)
    return s


def main():
    os.makedirs(OUT, exist_ok=True)
    save(background(DAY, 0, with_props=False), 'bg')
    save(grass_tile(), 'grass')
    # 관중석(y 16~35) 두 장면: 손을 든 관중이 바뀐다
    save(hstrip([crop(background(DAY, f, with_props=False), 0, 16, W, 20) for f in (0, 1)]), 'crowd')
    for team in ('coral', 'teal', 'gold', 'violet'):
        save(hstrip([run_frame(i, team) for i in range(6)]), f'run_{team}')
    save(hstrip([dazed_frame(i) for i in range(4)]), 'dazed')
    for team in ('coral', 'teal'):
        save(hstrip([idle_frame(i, team) for i in range(2)]), f'idle_{team}')
    save(hstrip([sleep_frame(i) for i in range(3)]), 'sleep')
    save(hstrip([coach_frame(i) for i in range(2)]), 'coach')
    save(speed_tile(), 'speed')


if __name__ == '__main__':
    main()
