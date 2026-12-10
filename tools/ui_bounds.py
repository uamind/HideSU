#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""解析 uiautomator dump，输出 文本→屏幕中心坐标。"""
import re
import sys

xml = open(sys.argv[1], encoding="utf-8").read()
rows = []
for m in re.finditer(r"<node[^>]*?/?>", xml):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not t or not b:
        continue
    txt = t.group(1).strip()
    if not txt:
        continue
    x1, y1, x2, y2 = map(int, b.groups())
    rows.append(((x1 + x2) // 2, (y1 + y2) // 2, txt))

for x, y, txt in rows:
    print(f"{x:4d} {y:4d}  {txt[:60]}")
