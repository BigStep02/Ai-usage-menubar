#!/usr/bin/env python3
"""가짜 기록으로 메뉴바 앱의 계산을 시험한다. 실제 기록은 건드리지 않는다."""
import json, subprocess, tempfile
from datetime import datetime, timezone
from pathlib import Path

BIN = Path(__file__).resolve().parent / "AI 사용량.app/Contents/MacOS/AIUsage"
T0 = datetime(2026, 12, 19, 15, 10, tzinfo=timezone.utc).timestamp()      # 5시간 구간 시작
WEEK_RESET = datetime(2026, 12, 24, 15, 0, tzinfo=timezone.utc).timestamp()
H = 3600


def line(t, id, inp, model="claude-opus-5-5", hit=0):
    ts = datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
    return json.dumps({"type": "assistant", "timestamp": ts, "requestId": "r" + id, "message": {
        "id": id, "model": model, "usage": {"input_tokens": inp, "output_tokens": 0, "cache_read_input_tokens": hit}}})


def run(claude, official, now, workers=(), tail=""):
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp); (tmp / "c/p").mkdir(parents=True); (tmp / "사용량").mkdir()
        (tmp / "c/p/a.jsonl").write_text("\n".join(claude) + "\n" + tail)
        (tmp / "사용량/클로드공식.jsonl").write_text("".join(json.dumps(o) + "\n" for o in official))
        (tmp / "사용량/직원.jsonl").write_text("".join(json.dumps(o) + "\n" for o in workers))
        out = subprocess.run([BIN, "--dump", "--root", tmp, "--claude", tmp / "c", "--now", str(now)],
                             capture_output=True, text=True, check=True, timeout=30).stdout
        return json.loads(out)


def official(t, five, week, reset=T0 + 5 * H):
    return {"t": t, "five": five, "fiveReset": reset, "week": week, "weekReset": WEEK_RESET}


def near(a, b): assert a is not None and abs(a - b) < 0.01, (a, b)


a, b = line(T0 + 60, "1", 1000), line(T0 + 2 * H, "2", 500)
s = run([a, a, b], [official(T0 + H, 10, 4)], T0 + 3 * H)
near(s["five"]["percent"], 15); near(s["week"]["percent"], 6); assert s["five"]["estimated"]
assert s["five"]["fresh"] == 1500
print("통과: 공식 값 이후 증가분 계산, 중복 줄 제거")

s = run([a], [official(T0 + H, 10, 4)], T0 + 2 * H)
near(s["five"]["percent"], 10); assert not s["five"]["estimated"]
print("통과: 추가 사용이 없으면 공식 값 그대로")

s = run([a], [official(T0 + H, 10, 4)], T0 + 6 * H)
near(s["five"]["percent"], 0); assert s["five"].get("reset") is None
print("통과: 초기화 뒤 미사용이면 0%")

s = run([a, line(T0 + 6 * H + 300, "3", 2000)], [official(T0 + H, 10, 4)], T0 + 6.5 * H)
near(s["five"]["percent"], 20); near(s["five"]["reset"], T0 + 11 * H); assert s["five"]["stale"] is False
print("통과: 새 5시간 구간 추정")

s = run([a, line(WEEK_RESET + 60, "4", 500)], [official(T0 + H, 10, 4)], WEEK_RESET + H)
near(s["week"]["percent"], 2); near(s["week"]["reset"], WEEK_RESET + 7 * 86400); assert s["week"]["stale"]
print("통과: 금요일 초기화와 '확인 필요' 전환")

s = run([a], [], T0 + H)
assert s["five"].get("percent") is None and s["five"]["stale"] and s["week"].get("percent") is None
print("통과: 공식 기록이 없으면 추정하지 않음")

s = run([a, line(T0 + 70, "5", 1000, "claude-haiku-5-5")], [official(T0 + 65, 10, 4)], T0 + H, tail='{"type":"assistant","usage"')
near(s["five"]["percent"], 12)
print("통과: 가벼운 모델 가중치, 쓰다 만 줄 무시")

day = datetime(2026, 12, 20, 8, 0, tzinfo=timezone.utc).timestamp()       # 태평양 시간 0시
w = [{"t": day - 60, "worker": "gemini", "fresh": 5, "cached": 0}, {"t": day + 60, "worker": "gemini", "fresh": 7, "cached": 0}]
s = run([a], [], day + H, w)
assert (s["geminiToday"], s["geminiWeek"], s["geminiReset"]) == (7, 12, day + 86400), s
print("통과: 제미나이 일일 초기화")
