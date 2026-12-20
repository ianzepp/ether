"""Score paired results without a language model. No text is edited before archival."""
from pathlib import Path
import sys, re, json, statistics
def tokens(text):
    text=text.lower().replace("dewpoint","dew point").replace("windchill","wind chill")
    words=re.findall(r"[a-z0-9]+",text.replace("’","").replace("'",""))
    equivalents={"5":"five","20s":"twenties","50s":"fifties"}
    return [equivalents.get(w,w) for w in words]

def edits(a,b):
    prior=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        current=[i]
        for j,y in enumerate(b,1):
            current.append(min(prior[j]+1,current[-1]+1,prior[j-1]+(x!=y)))
        prior=current
    return prior[-1]

models=["filtered","plain","context"]
def score(rows):
    words=sum(len(tokens(r["reference"])) for r in rows)
    counts=[sum(r["dist"][i] for r in rows) for i in range(3)]
    flat=[f"{c}/{words} ({100*c/words:.1f}%)" for c in counts]
    return flat
if __name__=="__main__":
    folder=Path(sys.argv[1])
    rows=[json.loads(line) for line in (folder/"results.jsonl").read_text().splitlines()]
    inputs=json.loads((folder/"cases.json").read_text())
    if [r["file"] for r in rows]!=[r["file"] for r in inputs]:
        sys.exit("Incomplete evaluation")
    for r in rows:
        r["dist"]=[edits(tokens(r["reference"]),tokens(r.get(k,""))) for k in models]
    print("Word errors / reference words. Order:",*models)
    print("Engine errors counted as full deletions:",sum("error" in r or "filteredError" in r for r in rows))
    for field,keys in [("all",["all"]),("condition",["clean","radio"]),("kind",["forecast","places","control"]),("voice",["Samantha","Eddy"]),("first",["plain","context"])]:
        for key in keys:
            group=[r for r in rows if field=="all" or r[field]==key]
            print(field,key,len(group),*score(group))
    print("Control and hinted token sequences differ",sum(tokens(r["plain"])!=tokens(r["context"]) for r in rows))
    for i,k in enumerate(models[:2]):
        distance=[r["dist"][2]-r["dist"][i] for r in rows]
        print("Context vs",k,"better/tied/worse",sum(x<0 for x in distance),distance.count(0),sum(x>0 for x in distance))
    print("Median ms for the two extra passes",round(statistics.median(float(r["ms"]) for r in rows)))
    alt_path=folder/"alternatives.jsonl"
    if alt_path.exists():
        alt=[json.loads(line) for line in alt_path.read_text().splitlines()]
        assert [r["file"] for r in rows]==[r["file"] for r in alt]
        for row,trial in zip(rows,alt):
            row["dist"]=[row["dist"][0]]+[edits(tokens(row["reference"]),tokens(trial[k])) for k in ("top","ranked")]
        print("Speech comparison: filtered, first choice, context ranked")
        for field,keys in [("all",["all"]),("condition",["clean","radio"]),("kind",["forecast","places","control"]),("voice",["Samantha","Eddy"])]:
            for key in keys:
                group=[r for r in rows if field=="all" or r[field]==key]
                print(field,key,len(group),*score(group))
        print("Changed",sum(tokens(r["top"])!=tokens(r["ranked"]) for r in alt))
        for i,key in enumerate(["filtered","first choice"]):
            distance=[r["dist"][2]-r["dist"][i] for r in rows]
            print("Ranked vs",key,"better/tied/worse",sum(x<0 for x in distance),distance.count(0),sum(x>0 for x in distance))
        print("Errors",sum("error" in r for r in alt),"Median ms for alternative pass",round(statistics.median(float(r["ms"]) for r in alt)))
