import json, sys
real = json.load(open("artifacts/t10/real-config.json"))
scope = real["scope"]
src = list(scope.items())
base = dict(real)
out_scope = {}
i = 0
while True:
    k, v = src[i % len(src)]
    out_scope["com.synthetic.app%05d" % i] = v
    i += 1
    if i % 50 == 0:
        base["scope"] = out_scope
        s = json.dumps(base, separators=(",", ":"), ensure_ascii=False)
        if len(s.encode()) >= 700000:
            break
    if i > 20000:
        break
base["scope"] = out_scope
txt = json.dumps(base, separators=(",", ":"), ensure_ascii=False)
open("artifacts/t10/synthetic-700k.json", "w").write(txt)
print("entries=%d bytes=%d" % (len(out_scope), len(txt.encode())))
