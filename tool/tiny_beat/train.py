# TinyBeat trainer, all augmentation on the device. args: datadirs(comma) out.pt C minutes [init] [L]

import sys,time,random,numpy as np,torch,torch.nn.functional as F; from pathlib import Path
from net import Tiny; from feat import NB
dirs=sys.argv[1].split(','); out=sys.argv[2]; C=int(sys.argv[3]); mins=float(sys.argv[4]); init=sys.argv[5] if len(sys.argv)>5 and sys.argv[5]!='-' else None
dev='cuda' if torch.cuda.is_available() else 'cpu'; torch.set_num_threads(3 if dev=='cuda' else 5)
random.seed(1); np.random.seed(1); torch.manual_seed(1); N=1290; T=1088; KB=130; KD=50
X=[]
for D in dirs:
    for p in sorted(Path(D).glob('*.npz')):
        z=np.load(p); L=z['L']; b,d=z['b'],z['d']; q=float(z['q']); v=z['v']
        if len(L)<N-12 or not (q>.7 or v[0]>=0): continue
        for st in range(0,max(1,len(L)-N+1),N):          # long songs: many windows
            l=L[st:st+N]; vv=v[st:st+N]
            if len(l)<N: l=np.pad(l,((0,N-len(l)),(0,0)),mode='edge'); vv=np.pad(vv,(0,N-len(vv)),mode='edge')
            X.append((p.stem,l,b[(b>=st)&(b<st+N)]-st,d[(d>=st)&(d<st+N)]-st,q if q>.7 else 0,vv))
stems=sorted({x[0] for x in X}); random.shuffle(stems); nv=set(stems[:max(60,len(stems)//20)])
def pack(S):
    pad=lambda a,k: np.pad(a[:k],(0,max(0,k-len(a))),constant_values=-1e4)
    return [torch.from_numpy(np.stack(a)).to(dev) for a in ([x[1].astype(np.float16) for x in S],[pad(x[2],KB).astype(np.float32) for x in S],[pad(x[3],KD).astype(np.float32) for x in S],[np.float32(x[4]) for x in S],[x[5].astype(np.float32) for x in S])]
VA=pack([x for x in X if x[0] in nv]); TR=pack([x for x in X if x[0] not in nv]); n=len(TR[0])
print(dev,n,len(VA[0]),'beat',int((TR[3]>0).sum()),'voice',int((TR[4][:,0]>=0).sum()),flush=True); del X
def batch(S,i,aug):
    L=S[0][i].float(); B=len(i); r=lambda a,b,*s: torch.rand(*s,device=dev)*(b-a)+a
    s=torch.exp(r(-.17,.17,B)) if aug else torch.ones(B,device=dev)
    span=T*s; s=torch.where(span>N-2,torch.full_like(s,(N-2)/T),s); st=(r(0,1,B)*(N-2-T*s)) if aug else torch.zeros(B,device=dev)
    k=torch.arange(T,device=dev).float(); pos=st[:,None]+k[None]*s[:,None]; a=pos.floor().long().clamp(0,N-2); f=(pos-a)[...,None]
    g=lambda j: torch.gather(L,1,j[...,None].expand(-1,-1,NB))
    M=g(a)*(1-f)+g(a+1)*f
    if aug:
        sh=torch.randint(-2,3,(B,),device=dev); bi=(torch.arange(NB,device=dev)[None]-sh[:,None]).clamp(0,NB-1); M=torch.gather(M,2,bi[:,None].expand(-1,T,-1))
        on=(M>.05).float(); M=(M*r(.8,1.2,B,1,1)+on*(r(-.6,.6,B,1,1)+torch.randn(B,1,NB,device=dev)*.2)).clamp(min=0)
        cut=torch.randint(0,NB,(B,1),device=dev); drop=(torch.rand(B,1,device=dev)<.15)&(torch.arange(NB,device=dev)[None]<cut//4); M=M*(~drop)[:,None].float()
    dl=torch.zeros_like(M); dl[:,1:]=(M[:,1:]-M[:,:-1]).clamp(min=0); x=torch.cat([(M-M.mean(1,keepdim=True))*.5,dl],2).transpose(1,2)
    tg=lambda e: (1-((e[i]-st[:,None])/s[:,None])[:,None].sub(k[None,:,None]).abs()/2).clamp(min=0).amax(2)
    v=torch.gather(S[4][i],1,pos.round().long().clamp(0,N-1))
    return x,tg(S[1]),tg(S[2]),S[3][i],v,(S[4][i][:,0]>=0).float()
def loss(o,b):
    _,yb,yd,q,v,hv=b; w=q[:,None]; bc=F.binary_cross_entropy_with_logits; z=lambda l,w: (l*w).sum()/(w.sum()*T+1e-6)
    return z(bc(o[:,0],yb,weight=1+4*yb,reduction='none'),w),z(bc(o[:,1],yd,weight=1+12*yd,reduction='none'),w),z(bc(o[:,2],v.clamp(0,1),reduction='none'),hv[:,None])
if __name__=='__main__':
    net=Tiny(2*NB,C,drop=.05).to(dev)
    if init: net.load_state_dict(torch.load(init,map_location=dev))
    print('params',sum(p.numel() for p in net.parameters())); BS=48
    opt=torch.optim.AdamW(net.parameters(),4e-3,weight_decay=1e-3); ema={k:v.clone() for k,v in net.state_dict().items()}; e=Tiny(2*NB,C).to(dev)
    t0=time.time(); step=0; last=0
    while True:
        pr=(time.time()-t0)/(mins*60)
        for g in opt.param_groups: g['lr']=4e-3*min(1,(step+1)/300)*(.5+.5*np.cos(np.pi*min(1,pr)))+1e-5
        net.train(); b=batch(TR,torch.randint(0,n,(BS,),device=dev),True); lb,ld,lv=loss(net(b[0]),b); l=lb+ld+.7*lv
        opt.zero_grad(); l.backward(); torch.nn.utils.clip_grad_norm_(net.parameters(),1.); opt.step(); step+=1
        with torch.no_grad(): 
            for k,v in net.state_dict().items(): ema[k].lerp_(v,.002 if step>1500 else .02)
        if time.time()-t0-last>30 or pr>=1:
            last=time.time()-t0; e.load_state_dict(ema); e.eval(); R=[]
            with torch.no_grad():
                for j in range(0,len(VA[0]),64): b=batch(VA,torch.arange(j,min(j+64,len(VA[0])),device=dev),False); R.append([float(a) for a in loss(e(b[0]),b)])
            print(step,round(last),[round(float(a),4) for a in np.mean(R,0)],flush=True); torch.save({k:v.cpu() for k,v in ema.items()},out)
        if pr>=1: break
