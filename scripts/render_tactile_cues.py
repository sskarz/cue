import math, random, wave, struct
from pathlib import Path
sr=24000; random.seed(10); vol=.72*.42; warmth=.65
# Each tuple directly describes one a10 noiseBurst or woodTone call.
cues={
'wake':[('n',0,.042,2600,1.4,.55),('w',.018,587.33,.14,.65,0),('w',.068,880,.16,.58,0)],
'listening':[('n',0,.028,1900,2.2,.45),('w',.01,440,.075,.52,523.25),('w',.052,659.25,.095,.55,0)],
'noted':[('n',0,.036,1350,1.2,.48),('w',.008,493.88,.095,.50,392)],
'action':[('n',0,.018,3400,2,.65),('w',0,280,.045,.62,165)],
'tick':[('n',0,.022,2200,1.8,.34),('w',.004,620,.032,.22,0)],
'confirm':[('n',0,.02,2800,2,.28),('w',0,523.25,.16,.65,0),('w',.085,783.99,.20,.68,0)],
'done':[('w',0,175,.055,.65,110),('n',0,.026,1500,1.3,.45),('w',.032,659.25,.15,.64,0),('w',.086,987.77,.19,.62,0)],
'error':[('w',0,235,.075,.68,180),('n',0,.022,950,1.6,.36),('w',.095,195,.095,.62,155),('n',.095,.024,820,1.6,.30)],
'abort':[('n',0,.11,1400,.9,.55),('w',.055,392,.12,.45,293.66)]}
def biquad(data,f,q,kind):
 w=2*math.pi*f/sr;c=math.cos(w);alpha=math.sin(w)/(2*q);a0=1+alpha
 if kind=='band': b0,b1,b2=alpha,0,-alpha
 else: b0,b1,b2=(1-c)/2,1-c,(1-c)/2
 b0/=a0;b1/=a0;b2/=a0;a1=-2*c/a0;a2=(1-alpha)/a0
 x1=x2=y1=y2=0;out=[]
 for x in data:
  y=b0*x+b1*x1+b2*x2-a1*y1-a2*y2;out.append(y);x2=x1;x1=x;y2=y1;y1=y
 return out
out=Path('Sources/Jarvis/Audio/SoundAssets');out.mkdir(parents=True,exist_ok=True)
for name,parts in cues.items():
 mix=[0.]*int(.5*sr)
 for p in parts:
  kind,start=p[:2]; offset=round(start*sr)
  if kind=='n':
   _,_,dur,f,q,g=p; n=int(sr*dur);data=[]
   for i in range(n):
    t=i/n;data.append((random.random()*2-1)*math.sin(min(1,t*7)*math.pi*.5)*math.exp(-4.8*t))
   data=biquad(data,f*(1.15-warmth*.35),q,'band');data=[x*vol*g for x in data]
  else:
   _,_,f,dur,g,slide=p;n=int((dur+.02)*sr);phase=phase2=0;data=[]
   for i in range(n):
    t=i/sr; progress=min(1,t/(dur*.65));freq=f*(slide/f)**progress if slide else f
    phase=(phase+freq/sr)%1;phase2=(phase2+f*2/sr)%1
    osc=(2/math.pi)*math.asin(math.sin(2*math.pi*phase));osc2=math.sin(2*math.pi*phase2)*(.18*(.001/.18)**min(1,t/(dur*.45)))
    data.append(osc+osc2)
   data=biquad(data,2400-warmth*1100,1,'low')
   data=[x*(.0001+(vol*g-.0001)*(i/sr)/.005 if i/sr<.005 else (vol*g)*(.0008/(vol*g))**min(1,(i/sr-.005)/(dur-.005))) for i,x in enumerate(data)]
  for i,x in enumerate(data): mix[offset+i]+=x
 end=max(i for i,x in enumerate(mix) if abs(x)>1e-8)+1
 with wave.open(str(out/(name+'.wav')),'wb') as w:
  w.setparams((1,2,sr,0,'NONE','not compressed'));w.writeframes(b''.join(struct.pack('<h',max(-32768,min(32767,round(x*32767)))) for x in mix[:end]))
