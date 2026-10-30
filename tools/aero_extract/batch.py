import sys, json, subprocess, os, time
from rapidocr_onnxruntime import RapidOCR
eng = RapidOCR()
first, last = int(sys.argv[1]), int(sys.argv[2])
pdf = "../tp1538/tp1538.pdf"
os.makedirs("pages", exist_ok=True)
for pg in range(first, last + 1):
    out = f"pages/p{pg:03d}.json"
    if os.path.exists(out):
        continue
    t = time.time()
    subprocess.run(["pdftoppm", "-r", "300", "-f", str(pg), "-l", str(pg), "-png", "-singlefile", pdf, f"pages/p{pg:03d}"], check=True)
    res, _ = eng(f"pages/p{pg:03d}.png")
    items = [{"text": tx, "score": float(sc), "x": float(sum(p[0] for p in b)/4), "y": float(sum(p[1] for p in b)/4),
              "x0": float(min(p[0] for p in b)), "x1": float(max(p[0] for p in b))} for b, tx, sc in (res or [])]
    json.dump(items, open(out, "w"), ensure_ascii=False)
    print(pg, len(items), f"{time.time()-t:.1f}s", flush=True)
