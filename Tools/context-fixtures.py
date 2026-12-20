"""Generate a local, fixed, paired weather benchmark. Requires macOS say, NumPy and SciPy."""
from pathlib import Path
import json
import subprocess
import sys
import tempfile
import numpy as np
from scipy.signal import butter, sosfilt
from scipy.io import wavfile

sentences = [
    ("forecast", "Today sunny with highs in the lower fifties."),
    ("forecast", "Tonight clear and cold with lows in the upper twenties."),
    ("forecast", "West winds around five miles per hour after midnight."),
    ("forecast", "The normal high temperature is well below the record high."),
    ("forecast", "The dew point held steady and the relative humidity fell."),
    ("forecast", "There were no cooling degree days yesterday."),
    ("forecast", "A chance of freezing rain before sunrise on Tuesday."),
    ("forecast", "The barometric pressure was rising slowly at the airport."),
    ("forecast", "Visibility may drop quickly as the fog moves into the valley."),
    ("forecast", "Expect patchy frost tonight with light winds and partly cloudy skies."),
    ("places", "Scattered showers will pass through Swannanoa and Black Mountain."),
    ("places", "In Asheville the wind was calm and the sky was clear."),
    ("places", "A flash flood warning remains in effect for Buncombe County."),
    ("places", "Dry weather is expected near Weaverville through the weekend."),
    ("places", "The French Broad River at Hendersonville was falling."),
    ("places", "A winter weather advisory covers the higher elevations of Haywood and Madison counties."),
    ("places", "Heavy rain is expected along the Blue Ridge near Mount Mitchell."),
    ("places", "Between Brevard and Waynesville look for sleet at higher elevations."),
    ("places", "The storm near Chimney Rock is moving east toward Lake Lure."),
    ("places", "This is the National Weather Service in Greenville Spartanburg."),
    ("control", "The driver turned left after crossing the bridge."),
    ("control", "Someone left a yellow bag on the wooden bench."),
    ("control", "Please repeat the last message when you are ready."),
    ("control", "A small boat was tied up near the old mill."),
]
dest=Path(sys.argv[1])
dest.mkdir(exist_ok=True,parents=True)
rows=[]
rng=np.random.default_rng(162400)
band=butter(4,[300,3400],btype="bandpass",fs=16000,output="sos")
def rms(a):
    return np.sqrt(np.mean(a**2))
with tempfile.TemporaryDirectory() as tmp:
    for voice in ["Samantha","Eddy"]:
        for i,(kind,text) in enumerate(sentences):
            stems=Path(tmp)/(voice+str(i))
            subprocess.run(["say","-v",voice+" (English (US))","-r","170","-o",str(stems)+".aiff",text],check=True)
            subprocess.run(["afconvert","-f","WAVE","-d","LEI16@16000","-c","1",str(stems)+".aiff",str(stems)+".wav"],check=True)
            _,signal=wavfile.read(str(stems)+".wav")
            y=signal.astype(float)/32768
            x=sosfilt(band,y)
            noise=sosfilt(band,rng.normal(size=len(x)))
            for condition,a in [("clean",y/rms(y)),("radio",x/rms(x)+noise/rms(noise)*10**(-8/20))]:
                # Both inputs are scaled to the approximate level observed on Hub.
                name=f"{voice}-{i:02d}-{condition}.wav"
                wavfile.write(dest/name,16000,np.round(a/rms(a)*230).clip(-32767,32767).astype('<i2'))
                rows.append(dict(file=name,kind=kind,voice=voice,condition=condition,reference=text))
(dest/"cases.json").write_text(json.dumps(rows,indent=2))
print("Generated",len(rows),"cases")
