"""Make synthetic local speech-test inputs. No recording device is used."""
import math
import pathlib
import random
import struct
import subprocess
import sys
import wave

folder=pathlib.Path(sys.argv[1])
folder.mkdir(parents=True, exist_ok=True)
ref=folder/"reference.aiff"
subprocess.run(["say","-o",str(ref),"This is a local radio test. The weather report is sunny, with light wind from the north."],check=True)
subprocess.run(["afconvert","-f","WAVE","-d","LEI16@16000","-c","1",str(ref),str(folder/"reference.wav")],check=True)
def write(name,values):
    with wave.open(str(folder/(name+".wav")),"wb") as f:
        f.setparams((1,2,16000,0,"NONE","NONE"))
        f.writeframes(b"".join(struct.pack("<h",max(-32768,min(32767,int(x*32767)))) for x in values))
rng=random.Random(4)
hiss=[rng.gauss(0,0.08) for _ in range(16000*6)]
write("hiss",hiss)
write("silent",(0 for _ in hiss))
write("tone",(0.075*math.sin(i*.18) for i in range(len(hiss))))
# Windowed sinc band pass for a narrowband noise sample.
def lp(hz,n):
    return math.sin(2*math.pi*hz/16000*n)/(math.pi*n) if n else (2*hz/16000)
taps=[(lp(3000,n)-lp(310,n))*(.5+.5*math.cos(math.pi*n/48)) for n in range(-48,49)]
write("radio_noise",(sum(x*y for x,y in zip(taps,hiss[i:i+len(taps)])) for i in range(len(hiss)-len(taps))))
