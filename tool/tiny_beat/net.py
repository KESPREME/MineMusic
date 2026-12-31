import torch,torch.nn as nn,torch.nn.functional as F
class Tiny(nn.Module):
    def __init__(s,nin=82,C=32,L=9,K=5,drop=.1):
        super().__init__(); s.K=K
        s.inp=nn.Conv1d(nin,C,3,padding=1)
        s.dw=nn.ModuleList([nn.Conv1d(C,C,K,padding=(K//2)*2**i,dilation=2**i,groups=C) for i in range(L)])
        s.pw=nn.ModuleList([nn.Conv1d(C,C,1) for i in range(L)])
        s.out=nn.Conv1d(C,3,1); s.dr=nn.Dropout1d(drop)
    def forward(s,x):
        h=F.relu(s.inp(x))
        for d,p in zip(s.dw,s.pw): h=h+s.dr(p(F.relu(d(h))))
        return s.out(F.relu(h))
