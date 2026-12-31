# confidence: logistic fit of "bar-locked" (beat F and downbeat F > .9) on the decoder's own statistics. Fit on one half of Ballroom, read on the other.
import json,sys,zlib,numpy as np; from ev import *; from pathlib import Path
r=json.load(open(sys.argv[1])); X=[];Y=[];H=[];BF=[]
for p in sorted(Path('ballroom/ann').glob('*.beats')):
    b,d,m=ann(p); e=r.get(p.stem)
    if not e: continue
    s=e['st']; bf,df=f1(b,np.array(e['beats'])/1000),f1(d,np.array(e['downs'])/1000)
    X.append([s['bm'],s['dm'],s['do'],s['even'],s['glob'],min(s['jumps'],.1)*10,s['M']==3,s['off']]); Y.append(bf>.9 and df>.9); BF.append(bf>.9); H.append(zlib.crc32(p.stem.encode())&1)
X=np.array(X,float);Y=np.array(Y,float);H=np.array(H);BF=np.array(BF)
def fit(X,Y):
    m,s=X.mean(0),X.std(0)+1e-6; Z=np.c_[(X-m)/s,np.ones(len(X))]; w=np.zeros(Z.shape[1])
    for _ in range(50):
        p=1/(1+np.exp(-Z@w)); W=p*(1-p)+1e-6; R=np.diag([.5]*(len(w)-1)+[0]); w-=np.linalg.solve(Z.T@(Z*W[:,None])+R,Z.T@(p-Y)+R@w)
    c=w[:-1]/s; return c,w[-1]-(c*m).sum()
print('bar-locked overall',Y.mean().round(3),'beat-locked',BF.mean().round(3))
for h in(0,1):
    c,b=fit(X[H==h],Y[H==h]); t=H!=h; p=1/(1+np.exp(-(X[t]@c+b)))
    for q in(.4,.5,.6,.7,.8,.9): g=p>=q; print(h,'p>=',q,'kept',g.mean().round(2),'bar-locked',Y[t][g].mean().round(2),'beat-locked',BF[t][g].mean().round(2))
c,b=fit(X,Y); print('bm dm do even glob jumps10 is3 off:',c.round(3).tolist(),'bias',round(b,3))
json.dump(dict(c=c.tolist(),b=float(b)),open('coef.json','w'))
