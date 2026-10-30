import sys,numpy as np
from PIL import Image
def runs(on,minlen,gap=0):
    r=[];s=None;last=-99
    for i,v in enumerate(on):
        if v:
            if s is None: s=i
            last=i
        elif s is not None and i-last>gap:
            if last-s+1>=minlen: r.append((s,last+1))
            s=None
    if s is not None and last-s+1>=minlen: r.append((s,last+1))
    return r
for p in sys.argv[2:]:
    a=np.array(Image.open(f'{sys.argv[1]}/fix{p}.png'))<128
    lab=a[:,200:345].sum(1)
    lr=runs(lab>3,6,2)
    cols=a[350:1200,345:1550].sum(0)
    cr=runs(cols>20,30,12)
    print(p,'labels',[(s+e)//2 for s,e in lr]); print('  cols',[(s+345,e+345) for s,e in cr])
