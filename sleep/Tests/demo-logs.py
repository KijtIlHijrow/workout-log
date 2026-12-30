"""Writes made-up logs for the iPhone pictures: a night, a nap, an alarm test and a broken file. Usage: demo-logs.py <folder>"""
import random
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

folder = Path(sys.argv[1])
random.seed(4)


def write(start, name, goal, spans, minutes, reason):
    """spans: (from, to) minutes asleep after the start."""
    def line(at, text):
        t = start + timedelta(minutes=at)
        return at, f"{t.hour}:{t:%M:%S} {text}"

    def since(at):
        t = start + timedelta(minutes=at)
        return f"{t.hour}:{t:%M:%S}"

    lines = [line(0, f"start {name} goal={goal}s latest=36000s early=1800s watchOS=26.6.2 battery=60")]
    for i in range(1, int(minutes * 2)):
        at = i / 2
        asleep = any(a <= at <= b for a, b in spans)
        active = random.choice([0] * 12 + [1, 3]) if asleep else random.randint(4, 25)
        pulse = round((62 if asleep else 76) + 5 * random.random() - 4 * (at / minutes) + (4 if asleep and at % 90 > 70 else 0))
        lines.append(line(at, f"block active={active} widest=0.050 samples=311 pulse={pulse} light=false battery=50 app=1"))
    for a, b in spans:
        lines.append(line(a + 6.1, f"asleep since {since(a)}"))
        if b < minutes:
            lines.append(line(b + 1.1, f"awake since {since(b)}"))
    slept = int(sum(b - a for a, b in spans) * 60)
    lines.append(line(minutes, f"alarm reason={reason} slept={slept}s goal={goal}s pulse=60"))
    lines.append(line(minutes + 0.2, f"end Alarm stopped after 12 taps slept={slept}s battery=25"))
    text = "\n".join(t for _, t in sorted(lines, key=lambda x: x[0]))
    (folder / f"sleep-{int(start.timestamp())}.txt").write_text(text + "\n")


malta = timezone(timedelta(hours=1))
write(datetime(2026, 12, 20, 23, 12, 5, tzinfo=malta), "night", 28800,
      [(21, 98), (112, 205), (207, 290), (309, 402), (404, 455), (463, 530)], 530, "light")
write(datetime(2026, 12, 20, 15, 2, 5, tzinfo=malta), "nap", 1200, [(7, 27)], 27, "goal")
write(datetime(2026, 12, 19, 23, 40, 5, tzinfo=malta), "night", 28800, [(15, 240), (260, 500)], 500, "goal")
write(datetime(2026, 12, 18, 12, 0, 5, tzinfo=malta), "alarm test", 3600, [], 2, "latest")
(folder / "sleep-1700000000.txt").write_text("not a log\n")
