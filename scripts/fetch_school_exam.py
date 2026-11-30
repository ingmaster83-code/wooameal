#!/usr/bin/env python3
"""
fetch_school_exam.py - 학사일정에 시험(중간·기말·지필평가 등)이 있는 중·고등학교의 시험 기간 시간표를 NEIS에서 받아
학년·날짜·교시별 시험 과목으로 정리한다.

- 입력: _rawdata/schedule.json (시험 기간 구간), _rawdata/school_list_raw.json
- API: misTimetable(중) / hisTimetable(고)  — 시험 구간 1회 호출/구간
- 시간표 칸에 '중간고사', '중간고사-국어', '기말고사(3학년)미적분' 처럼 적힌 행만 골라 과목명을 분리한다
  (과목이 없는 '중간고사'만 적힌 학교는 과목 빈 문자열 = 시험일만 표시)
출력: _rawdata/exam.json  {학교코드: [{"n":시험명,"a":시작,"b":끝,"r":[[날짜,학년,교시,과목],...]}]}
사용법: python scripts/fetch_school_exam.py [--limit N] [--workers 6]
"""
import json, os, re, sys, time, argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import requests

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_LIST = os.path.join(ROOT, "_rawdata", "school_list_raw.json")
SCHED = os.path.join(ROOT, "_rawdata", "schedule.json")
OUT = os.path.join(ROOT, "_rawdata", "exam.json")

API_KEY = os.environ.get("NEIS_API_KEY") or sys.exit("환경변수 NEIS_API_KEY 가 필요합니다(키를 코드에 넣지 마세요).")
EP = {"중학교": "misTimetable", "고등학교": "hisTimetable"}

EXAM_RE = re.compile(r"(중간고사|기말고사|정기고사|지필평가|정기시험|학기말고사|[1-4]회고사|[1-4]차\s*고사)")
GRADE_RE = re.compile(r"(학력평가|모의평가|성취도평가|학업성취도)")
CELL_EXAM = re.compile(r"(고사|시험|지필|평가)")
# 칸 앞쪽의 시험명(+학년 표기)을 떼고 과목만 남긴다
PREFIX = re.compile(r"^\s*(?:\d\s*학기\s*)?(?:[1-4]\s*(?:차|회))?\s*(?:중간|기말|정기|학기말|지필)?\s*(?:고사|시험|평가)?\s*(?:\([^)]*\)|\[[^\]]*\])?\s*[-_:·/]*\s*")


def clean_subject(text):
    t = (text or "").strip()
    m = PREFIX.match(t)
    sub = t[m.end():].strip() if m else t
    sub = re.sub(r"^\([^)]*\)\s*", "", sub).strip(" -_:·/")
    if len(sub) > 24 or CELL_EXAM.search(sub):
        return ""
    return sub


def sem_of(d):
    return "1" if int(d[5:7]) <= 7 and int(d[5:7]) >= 3 else "2"


def fetch(school, a, b, ay):
    ep = EP[school["SCHUL_KND_SC_NM"]]
    rows, page = [], 1
    while True:
        params = {"KEY": API_KEY, "Type": "json", "pIndex": page, "pSize": 1000,
                  "ATPT_OFCDC_SC_CODE": school["ATPT_OFCDC_SC_CODE"], "SD_SCHUL_CODE": school["SD_SCHUL_CODE"],
                  "AY": str(ay), "SEM": sem_of(a), "TI_FROM_YMD": a.replace("-", ""), "TI_TO_YMD": b.replace("-", "")}
        data = None
        for attempt in range(3):
            try:
                r = requests.get("https://open.neis.go.kr/hub/" + ep, params=params, timeout=25, headers={"User-Agent": "Mozilla/5.0"})
                r.raise_for_status()
                data = r.json()
                break
            except Exception:
                time.sleep(1.5 * (attempt + 1))
        if data is None:
            return None
        body = data.get(ep)
        if not body:
            return rows
        pr = body[1]["row"] if len(body) > 1 else []
        rows += pr
        if len(rows) >= body[0]["head"][0]["list_total_count"] or not pr or page > 6:
            return rows
        page += 1


def build(rows):
    """시험 칸만 골라 (날짜, 학년, 교시) 단위로 과목을 합친다."""
    cell = {}
    for x in rows:
        t = x.get("ITRT_CNTNT") or ""
        if not CELL_EXAM.search(t):
            continue
        d = x["ALL_TI_YMD"]
        d = f"{d[:4]}-{d[4:6]}-{d[6:]}"
        key = (d, x.get("GRADE") or "", int(x["PERIO"]) if (x.get("PERIO") or "").isdigit() else 0)
        sub = clean_subject(t)
        s = cell.setdefault(key, set())
        if sub:
            s.add(sub)
    out = []
    for (d, g, p), subs in sorted(cell.items()):
        out.append([d, g, p, " · ".join(sorted(subs)[:8])])
    return out


def windows(ev):
    """학사일정 구간 중 시험 구간(연속 구간)만 뽑는다."""
    w = []
    for a, b, n in ev:
        if EXAM_RE.search(n) and not GRADE_RE.search(n):
            w.append((a, b, n))
    return w[:8]


def work(school, wins, ay):
    res = []
    for a, b, n in wins:
        rows = fetch(school, a, b, ay)
        if rows is None:
            return school["SD_SCHUL_CODE"], None
        r = build(rows)
        if r:
            res.append({"n": n, "a": a, "b": b, "r": r})
    return school["SD_SCHUL_CODE"], res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=None)
    ap.add_argument("--workers", type=int, default=6)
    args = ap.parse_args()

    schools = {s["SD_SCHUL_CODE"]: s for s in json.load(open(RAW_LIST, encoding="utf-8"))}
    sched = json.load(open(SCHED, encoding="utf-8"))
    todo = []
    for code, rec in sched.items():
        s = schools.get(code)
        if not s or s["SCHUL_KND_SC_NM"] not in EP:
            continue
        w = windows(rec.get("ev", []))
        if w:
            todo.append((s, w, rec["ay"]))
    if args.limit:
        todo = todo[:args.limit]
    print(f"대상 {len(todo):,}개교, 구간 {sum(len(t[1]) for t in todo):,}개", flush=True)

    result, fail = {}, 0
    with ThreadPoolExecutor(max_workers=args.workers) as ex:
        futs = [ex.submit(work, *t) for t in todo]
        for i, fu in enumerate(as_completed(futs), 1):
            code, rec = fu.result()
            if rec is None:
                fail += 1
            elif rec:
                result[code] = rec
            if i % 500 == 0:
                print(f"  {i:,}/{len(todo):,} (보유 {len(result):,}, 실패 {fail})", flush=True)

    if args.limit:
        subj = sum(1 for v in result.values() if any(r[3] for e in v for r in e["r"]))
        print(f"[--limit] 시험표 {len(result)}개교, 그중 과목 있음 {subj}개교 (저장 안 함)")
        for code, v in list(result.items())[:3]:
            print(code, json.dumps(v, ensure_ascii=False)[:500])
        return
    prev = json.load(open(OUT, encoding="utf-8")) if os.path.exists(OUT) else {}
    if prev and len(result) < len(prev) * 0.5:
        raise SystemExit(f"수집 {len(result):,}개교가 기존 {len(prev):,}개교의 절반 미만 — API 오류로 보고 저장 중단")
    json.dump(result, open(OUT, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    subj = sum(1 for v in result.values() if any(r[3] for e in v for r in e["r"]))
    print(f"저장: {OUT} ({len(result):,}개교, 과목 있음 {subj}개교, 실패 {fail}, {os.path.getsize(OUT)/1e6:.1f}MB)")


if __name__ == "__main__":
    main()
