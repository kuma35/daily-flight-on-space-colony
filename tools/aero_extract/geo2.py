import json,numpy as np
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
def load(t,D):
    p=t['pdf_page'];im=Image.open(f'{D}/hi{p}.png').convert('L')
    if t['rotated_scan']: im=im.rotate(180)
    im=im.rotate(t['deskew_deg'],resample=Image.BICUBIC,fillcolor=255)
    return np.array(im)<128
def geom(t,a):
    N=len(t['alpha_deg'])
    lr=runs(a[:,690:3100].sum(1)>16,10,2); cen=[(s+e)/2 for s,e in lr]
    dd=np.diff(cen); pitch=float(np.median(dd[dd>30])); last=cen[-1]; first=last-(2*N-1)*pitch
    y0=int(first-pitch); y1=int(last+pitch)
    cr=runs(a[y0:y1,600:3200].sum(0)>40,60,24); cols=[(s+600,e+600) for s,e in cr]
    return first,pitch,cols
