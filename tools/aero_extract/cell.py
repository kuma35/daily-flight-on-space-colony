import sys,json
from scipy import ndimage
sys.path.insert(0,sys.argv[3]); from geo2 import *
d=json.load(open(sys.argv[1])); D=sys.argv[2]
def cellcomps(a,first,pitch,cols,i,j):
    line=2*i+(0 if j<9 else 1); c=j if j<9 else j-9
    y=int(round(first+line*pitch)); x0=cols[c][0]-40; x1=cols[c][1]+5
    import numpy as np
    prof=a[y-20:y+21,x0+40:x1].sum(1)
    if prof.sum()>0:
        ys=np.arange(-20,21); 
        on=prof>3
        # 最も y に近いインクの塊の中心へ
        best=None;s=None
        for k,v in enumerate(list(on)+[False]):
            if v and s is None: s=k
            if not v and s is not None:
                cc=(s+k-1)/2-20
                if k-s>=8 and (best is None or abs(cc)<abs(best)): best=cc
                s=None
        if best is not None: y=int(round(y+best))
    cell=a[y-17:y+17,x0:x1]
    lab,n=ndimage.label(cell); objs=ndimage.find_objects(lab)
    return cell,[(sl[1].start,sl[1].stop,sl[0].start,sl[0].stop,int((lab[sl]==k+1).sum())) for k,sl in enumerate(objs)]
if __name__=='__main__':
    p=int(sys.argv[4]); t=[x for x in d['tables'] if x['pdf_page']==p][0]; a=load(t,D); f,pi,cols=geom(t,a)
    for ij in sys.argv[5:]:
        i,j=map(int,ij.split(','))
        cell,cc=cellcomps(a,f,pi,cols,i,j); print(i,j,t['values'][i][j],cell.shape,cc)
        from PIL import Image; Image.fromarray((~cell*255).astype('uint8')).resize((cell.shape[1]*3,cell.shape[0]*3)).save(f'{D}/../cell_{p}_{i}_{j}.png')
