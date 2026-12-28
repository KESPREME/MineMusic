import json,sys,numpy as np; from ev import *
from pathlib import Path
r=json.load(open(sys.argv[1])); R=[]
for p in Path('ballroom/ann').glob('*.beats'):
    b,d,m=ann(p); e=r.get(p.stem)
    R.append((0,0,0,m) if not e else (f1(b,np.array(e['beats'])/1000),f1(d,np.array(e['downs'])/1000),e['conf'],m))
R=np.array(R)
def rep(n,x):
    if len(x): print(f"{n:22s} n={len(x):3d} beatF {x[:,0].mean():.3f} downF {x[:,1].mean():.3f} beat-locked(>.9) {np.mean(x[:,0]>.9):.2f} bar-locked {np.mean((x[:,0]>.9)&(x[:,1]>.9)):.2f}")
rep('all',R); rep('4/4',R[R[:,3]==4]); g=R[R[:,2]>=.55]; rep('conf>=.55 (4/4)',g[g[:,3]==4]); rep('conf>=.55 (3/4)',g[g[:,3]==3])
