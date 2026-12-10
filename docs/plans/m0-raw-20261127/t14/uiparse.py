#!/usr/bin/env python3
"""解析 uiautomator dump XML，列出可交互/有文本节点：class|text|resource-id|bounds"""
import re, sys
xml = open(sys.argv[1], encoding="utf-8").read()
nodes = re.findall(r"<node[^>]*>", xml)
for n in nodes:
    t = re.search(r'text="([^"]*)"', n)
    rid = re.search(r'resource-id="([^"]*)"', n)
    cl = re.search(r'class="([^"]*)"', n)
    b = re.search(r'bounds="([^"]*)"', n)
    clickable = 'clickable="true"' in n
    txt = t.group(1) if t else ""
    cls = cl.group(1) if cl else "?"
    keep = (txt.strip() or clickable or (cls.endswith("Button")))
    if keep:
        print(f"{cls} | clickable={clickable} | text={txt!r} | rid={rid.group(1) if rid else ''} | {b.group(1) if b else ''}")
