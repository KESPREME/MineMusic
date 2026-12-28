# octave study: teacher-labelled validation clips + full songs. args ckpt C cache.npz
import sys,random,pickle,os,numpy as np; from pathlib import Path; from multiprocessing import Pool
def acts(ck,C,out):
    import torch; from net import Tiny; from feat import NB,inputs
    n=Tiny(2*NB,C,9); n.load_state_dict(torch.load(ck,map_location='cpu')); n.eval(); torch.set_num_threads(3)
    stems=[]
    for D in('d_fma','d_corpus'):
        for p in sorted(Path(D).glob('*.npz')):
            z=np.load(p); stems.append((p,float(z['q']),len(z['L']),float(z['v'][0])))
    S=sorted({p.stem for p,q,l,v in stems if l>=1278 and (q>.7 or v>=0)}); random.seed(1); random.shuffle(S); nv=set(S[:max(60,len(S)//20)])
    A=[]
    for p,q,l,v in stems:
        full=p.parent.name=='d_corpus'
        if not(full or (p.stem in nv and q>.7)): continue
        z=np.load(p); L=z['L'].astype(np.float32)
        with torch.no_grad(): o=torch.sigmoid(n(torch.from_numpy(inputs(L).T[None])))[0].numpy()
        A.append((p.stem,full,q,o.astype(np.float32),z['b'],z['d'],z['v']))
    pickle.dump(A,open(out,'wb')); print(len(A))
def one(a):
    from decode import decode; from ev import f1
    s,full,q,o,b,d,v=a; r=decode(o[0],o[1])
    if r is None or len(b)<8: return None
    T=lambda x:(np.asarray(x)*256+512)/11025
    B,D=T(b),T(d); return s,full,q,np.median(np.diff(B)),r['bpm'],f1(B,r['beats']),f1(D,r['downs']),r['st']
if __name__=='__main__':
    if not os.path.exists(sys.argv[3]): acts(sys.argv[1],int(sys.argv[2]),sys.argv[3])
    A=pickle.load(open(sys.argv[3],'rb'))
    with Pool(4) as P: R=[r for r in P.map(one,A,chunksize=8) if r]
    x=np.array([r[4]*r[3]/60 for r in R]); full=np.array([r[1] for r in R]); f=np.array([[r[5],r[6]] for r in R]); bt=np.array([60/r[3] for r in R])
    for n,m in(('clips',~full),('songs',full)):
        print(n,m.sum(),'same',np.mean(abs(x[m]-1)<.04).round(3),'double',np.mean(abs(x[m]-2)<.08).round(3),'half',np.mean(abs(x[m]-.5)<.03).round(3),'beat>.9',np.mean(f[m,0]>.9).round(3),'bar>.9',np.mean((f[m]>.9).all(1)).round(3))
        for a,z in((50,75),(75,95),(95,125),(125,150),(150,220)):
            k=m&(bt>=a)&(bt<z); print('  teacher',a,z,k.sum(),'double',np.mean(abs(x[k]-2)<.08).round(2),'half',np.mean(abs(x[k]-.5)<.03).round(2)) if k.any() else 0
