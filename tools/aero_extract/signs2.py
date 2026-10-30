import sys,json
sys.argv=[sys.argv[0],sys.argv[1],sys.argv[2],sys.argv[3]]+sys.argv[4:]
sys.path.insert(0,sys.argv[3]); from geo2 import *; from cell import cellcomps
d=json.load(open(sys.argv[1])); D=sys.argv[2]
def sign_of(cell,cc):
    tall=[c for c in cc if c[3]-c[2]>=14 and c[0]>=25]
    if not tall: return 'empty',False
    xd=min(c[0] for c in tall)
    m=[c for c in cc if ((8<=c[1]-c[0]<=30 and c[3]-c[2]<=10 and (c[1]-c[0])>=1.5*(c[3]-c[2])) or (17<=c[1]-c[0]<=40 and c[3]-c[2]<=14)) and xd-45<=c[1]<=xd+2]
    if not m: return '+',False
    m=max(m,key=lambda c:c[1])
    left=int(cell[m[2]:m[3],max(0,m[0]-25):max(0,m[0]-4)].sum())
    return '-', bool(left>3 or m[0]<=1)
res={};tot=0;totc=0
for t in d['tables']:
    p=t['pdf_page']; a=load(t,D); f,pi,cols=geom(t,a)
    if len(cols)!=10: print(p,'cols',len(cols),'skip'); continue
    mm=[];n=0
    for i in range(len(t['alpha_deg'])):
        for j in range(19):
            v=t['values'][i][j]
            if v is None or v==0 or abs(v)>=1: continue
            cell,cc=cellcomps(a,f,pi,cols,i,j); s,amb=sign_of(cell,cc); n+=1
            if s=='empty': mm.append((i,j,v,s,amb)); continue
            if (v<0)!=(s=='-'): mm.append((i,j,v,s,amb))
    res[p]=mm; tot+=len(mm); totc+=n
    print(p,t['coefficient'],t['condition'],'checked',n,'mismatch',len(mm),'amb',sum(1 for x in mm if x[4]),'empty',sum(1 for x in mm if x[3]=='empty'))
print('total',tot,'of',totc)
json.dump({str(k):v for k,v in res.items()},open(D+'/../signs2.json','w'))
