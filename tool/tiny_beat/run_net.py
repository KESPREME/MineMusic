# run a checkpoint on Ballroom: args ckpt C out.json [bias dbias] ; also writes out.npz-like st for calibration
import sys,json,numpy as np
from pathlib import Path; from multiprocessing import Pool
def g(a):
    from decode import decode
    s,pb,pd,b,d=a; r=decode(pb,pd,b,d)
    return s,None if r is None else dict(bpm=r['bpm'],conf=1.,beats=(r['beats']*1000).tolist(),downs=(r['downs']*1000).tolist(),st=r['st'])
def act(ck,C,L=9):
    import torch; from net import Tiny; from feat import NB
    dev='cuda' if torch.cuda.is_available() else 'cpu'; n=Tiny(2*NB,C,L); n.load_state_dict(torch.load(ck,map_location='cpu')); n.eval().to(dev)
    z=np.load('ballroom/L_all.npz'); X=torch.from_numpy(z['x']).to(dev).float(); A=[]; at=0
    with torch.no_grad():
        for k,s in zip(z['n'],z['s']):
            l=X[at:at+k]; at+=k; d=torch.zeros_like(l); d[1:]=(l[1:]-l[:-1]).clamp(min=0)
            o=torch.sigmoid(n(torch.cat([(l-l.mean(0))*.5,d],1).T[None])[0]).cpu().numpy(); A.append((str(s),o[0],o[1],o[2]))
    return A
if __name__=='__main__':
    b,d=(float(sys.argv[4]),float(sys.argv[5])) if len(sys.argv)>5 else (-.4,0.)
    A=act(sys.argv[1],int(sys.argv[2]))
    R=dict(map(g,[(s,x,y,b,d) for s,x,y,_ in A]))
    json.dump(R,open(sys.argv[3],'w'))
