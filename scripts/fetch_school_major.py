#!/usr/bin/env python3
"""
fetch_school_major.py - NEIS 학교학과정보(schoolMajorinfo)를 고등학교별로 수집한다.

출력: _rawdata/major.json  {학교코드: {"c":[[주야, 계열(일반계/특성화 등), 학과명], ...]}} → 간단히 [[주야, 계열, 학과명], ...]
사용법: python scripts/fetch_school_major.py [--workers 6]
"""
import json, os, sys, time, argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import requests

sys.stdout.reconfigure(encoding="utf-8")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_LIST = os.path.join(ROOT, "_rawdata", "school_list_raw.json")
OUT = os.path.join(ROOT, "_rawdata", "major.json")
API_KEY = os.environ.get("NEIS_API_KEY") or sys.exit("환경변수 NEIS_API_KEY 가 필요합니다(키를 코드에 넣지 마세요).")
BASE = "https://open.neis.go.kr/hub/schoolMajorinfo"


def fetch(s):
    params = {"KEY": API_KEY, "Type": "json", "pIndex": 1, "pSize": 100,
              "ATPT_OFCDC_SC_CODE": s["ATPT_OFCDC_SC_CODE"], "SD_SCHUL_CODE": s["SD_SCHUL_CODE"]}
    for attempt in range(3):
        try:
            r = requests.get(BASE, params=params, timeout=25, headers={"User-Agent": "Mozilla/5.0"})
            r.raise_for_status()
            body = r.json().get("schoolMajorinfo")
            if not body:
                return s["SD_SCHUL_CODE"], []
            seen, out = set(), []
            for x in body[1]["row"]:
                row = [x.get("DGHT_CRSE_SC_NM") or "", x.get("ORD_SC_NM") or "", (x.get("DDDEP_NM") or "").strip()]
                if row[2] and tuple(row) not in seen:
                    seen.add(tuple(row))
                    out.append(row)
            return s["SD_SCHUL_CODE"], out
        except Exception:
            time.sleep(1.5 * (attempt + 1))
    return s["SD_SCHUL_CODE"], None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--limit", type=int, default=None)
    args = ap.parse_args()
    schools = [s for s in json.load(open(RAW_LIST, encoding="utf-8")) if s.get("SCHUL_KND_SC_NM") == "고등학교"]
    if args.limit:
        schools = schools[:args.limit]
    print(f"고등학교 {len(schools):,}곳 조회", flush=True)
    res, fail = {}, 0
    with ThreadPoolExecutor(max_workers=args.workers) as ex:
        for fu in as_completed([ex.submit(fetch, s) for s in schools]):
            code, rows = fu.result()
            if rows is None:
                fail += 1
            elif rows:
                res[code] = rows
    if args.limit:
        print(f"[--limit] {len(res)}곳 (저장 안 함)")
        return
    prev = json.load(open(OUT, encoding="utf-8")) if os.path.exists(OUT) else {}
    if prev and len(res) < len(prev) * 0.5:
        raise SystemExit(f"수집 {len(res)}곳이 기존 {len(prev)}곳의 절반 미만 — 저장 중단")
    json.dump(res, open(OUT, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    print(f"저장 {len(res):,}곳 (실패 {fail}, {os.path.getsize(OUT)/1e6:.1f}MB)")


if __name__ == "__main__":
    main()
