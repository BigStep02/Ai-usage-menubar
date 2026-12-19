#!/usr/bin/env python3
"""지휘자가 클로드 앱의 공식 사용률을 메뉴바용으로 기록한다. 로그인 정보는 쓰지 않는다.

사용법: python3 사용량기록.py 5시간% 5시간초기화(ISO) 주간% 주간초기화(ISO)
예:     python3 사용량기록.py 17 2026-12-19T20:10:00Z 6 2026-12-24T15:00:00Z
"""
import json, sys, time
from datetime import datetime
from pathlib import Path

LOG = Path(__file__).resolve().parent / "사용량" / "클로드공식.jsonl"


def epoch(text):
    t = datetime.fromisoformat(text.replace("Z", "+00:00"))
    if t.tzinfo is None:
        raise ValueError("초기화 시각에 시간대가 필요합니다")
    return round(t.timestamp())


def make(five, five_reset, week, week_reset, now):
    row = {"t": round(now), "five": float(five), "fiveReset": epoch(five_reset),
           "week": float(week), "weekReset": epoch(week_reset)}
    if not (0 <= row["five"] <= 100 and 0 <= row["week"] <= 100):
        raise ValueError("사용률은 0~100이어야 합니다")
    if not (0 < row["fiveReset"] - now <= 5 * 3600 + 60 and 0 < row["weekReset"] - now <= 7 * 86400 + 60):
        raise ValueError("초기화 시각이 5시간/7일 범위를 벗어났습니다")
    return row


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    row = make(*sys.argv[1:], time.time())
    LOG.parent.mkdir(exist_ok=True)
    with LOG.open("a") as f:
        f.write(json.dumps(row) + "\n")
    print("기록했습니다:", row)
