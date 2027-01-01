#!/usr/bin/env python3
"""將 McBopomofo 純文字詞庫轉為 TryInput 使用的 phrases.tsv。

格式：key<TAB>text<TAB>score
其中 key 以 '-' 分隔正規化單音節注音（一聲不標調，輕聲 ˙ 統一置尾）。
"""
import math
import os
import sys
from collections import defaultdict

if len(sys.argv) < 4:
    print("Usage: build_dict.py <BPMFBase.txt> <BPMFMappings.txt> <phrase.occ> [out.tsv]", file=sys.stderr)
    sys.exit(2)

BASE_PATH = sys.argv[1]
MAP_PATH = sys.argv[2]
OCC_PATH = sys.argv[3]
OUT_PATH = sys.argv[4] if len(sys.argv) > 4 else "Resources/phrases.tsv"


def normalize_syllable(s: str) -> str:
    s = s.strip()
    if not s:
        return s
    # 若輕聲 ˙ 在開頭，統一移到結尾
    if s.startswith("˙") and len(s) > 1:
        return s[1:] + "˙"
    return s


def load_occ(path: str) -> dict[str, int]:
    occ: dict[str, int] = {}
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) >= 2:
                try:
                    val = int(parts[1])
                    if val >= 0:
                        occ[parts[0]] = min(val, 1_000_000_000)
                except ValueError:
                    continue
    return occ


def main() -> None:
    occ = load_occ(OCC_PATH)
    # 計算總出現次數作為 log 機率基準
    total = sum(v for v in occ.values() if v > 0) or 1

    # key -> {text: score}
    entries: dict[str, dict[str, float]] = defaultdict(dict)

    # 1. 單字（來自 BPMFBase.txt）
    with open(BASE_PATH, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) < 2:
                continue
            char, raw_bpmf = parts[0], parts[1]
            charset = parts[4] if len(parts) >= 5 else ""
            # 只收錄 big5 常用字或在語料出現過的字
            count = occ.get(char, 0)
            if count == 0 and charset != "big5":
                continue
            key = normalize_syllable(raw_bpmf)
            # 單字平滑分數
            score = math.log((count + 0.5) / total)
            prev = entries[key].get(char)
            if prev is None or score > prev:
                entries[key][char] = score

    # 2. 多字詞（來自 BPMFMappings.txt，只取語料有出現的常用詞以控制體積與雜訊）
    with open(MAP_PATH, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) < 3:
                continue
            phrase = parts[0]
            if len(phrase) > 6:
                continue
            count = occ.get(phrase, 0)
            if count < 2:
                continue
            syllables = [normalize_syllable(p) for p in parts[1:]]
            if len(syllables) != len(phrase):
                continue
            key = "-".join(syllables)
            # 給予多字詞輕微正向加成，讓 Viterbi 偏好自然斷詞
            score = math.log((count + 0.5) / total) + 0.35 * (len(syllables) - 1)
            prev = entries[key].get(phrase)
            if prev is None or score > prev:
                entries[key][phrase] = score

    os.makedirs(os.path.dirname(OUT_PATH) or ".", exist_ok=True)
    written = 0
    with open(OUT_PATH, "w", encoding="utf-8") as out:
        for key in sorted(entries.keys()):
            items = sorted(entries[key].items(), key=lambda kv: kv[1], reverse=True)
            # 單音節多留候選字供手動選字；多音節詞留前 8 名
            limit = 40 if "-" not in key else 8
            for text, score in items[:limit]:
                out.write(f"{key}\t{text}\t{score:.4f}\n")
                written += 1

    print(f"Done: {len(entries)} unique keys, {written} entries -> {OUT_PATH}")


if __name__ == "__main__":
    main()
