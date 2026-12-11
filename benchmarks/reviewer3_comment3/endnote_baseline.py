import urllib.request, pathlib, xml.etree.ElementTree as ET, re, json, csv
from collections import defaultdict

out=pathlib.Path("reviewer3_endnote_outputs"); out.mkdir(exist_ok=True)
base="https://raw.githubusercontent.com/IEBH/dedupe-sweep/66a7ed5f5ea95cafc5f76ba6ec60bb4eb3cd381a/test/data/"
files={"Blue-light":"blue-light.xml","Copper":"copper.xml","Diabetes":"diabetes.xml","Tafenoquine":"tafenoquine.xml","UTI":"uti.xml"}

def text_of(el,path):
    x=el.find(path)
    return "".join(x.itertext()).strip() if x is not None else ""

def norm(s):
    s=(s or "").upper().strip()
    s=re.sub(r"https?://(dx\.)?doi\.org/","",s)
    s=re.sub(r"^DOI:?\s*","",s)
    s=re.sub(r"[^A-Z0-9]+"," ",s)
    return " ".join(s.split())

def first_author(rec):
    a=rec.find("./contributors/authors/author")
    s=norm("".join(a.itertext()) if a is not None else "")
    return s.split()[0] if s else ""

def metrics(gold,pred):
    tp=sum(g=="Duplicate" and p=="Duplicate" for g,p in zip(gold,pred))
    tn=sum(g=="Unique" and p=="Unique" for g,p in zip(gold,pred))
    fp=sum(g=="Unique" and p=="Duplicate" for g,p in zip(gold,pred))
    fn=sum(g=="Duplicate" and p=="Unique" for g,p in zip(gold,pred))
    sens=tp/(tp+fn) if tp+fn else float("nan")
    spec=tn/(tn+fp) if tn+fp else float("nan")
    prec=tp/(tp+fp) if tp+fp else float("nan")
    f1=2*prec*sens/(prec+sens) if prec+sens else float("nan")
    acc=(tp+tn)/(tp+tn+fp+fn)
    return dict(TP=tp,TN=tn,FP=fp,FN=fn,sensitivity=sens,specificity=spec,precision=prec,F1=f1,accuracy=acc)

rows=[]
for ds,fn in files.items():
    req=urllib.request.Request(base+fn,headers={"User-Agent":"MetaEvidence-Reviewer3-Audit/1.0"})
    with urllib.request.urlopen(req,timeout=120) as r:
        raw=r.read()
    (out/fn).write_bytes(raw)
    root=ET.fromstring(raw)
    recs=root.findall(".//record")
    parsed=[]
    for rec in recs:
        parsed.append((
            text_of(rec,"./electronic-resource-num/style"),
            text_of(rec,"./titles/title/style"),
            text_of(rec,"./dates/year/style"),
            first_author(rec),
            "Duplicate" if text_of(rec,"./caption/style")=="Duplicate" else "Unique"
        ))
    parent=list(range(len(parsed))); rank=[0]*len(parsed)
    def find(x):
        while parent[x]!=x:
            parent[x]=parent[parent[x]]; x=parent[x]
        return x
    def union(a,b):
        ra,rb=find(a),find(b)
        if ra==rb:return
        if rank[ra]<rank[rb]:ra,rb=rb,ra
        parent[rb]=ra
        if rank[ra]==rank[rb]:rank[ra]+=1
    seen={}
    for i,(doi,title,year,auth,gold) in enumerate(parsed):
        keys=[]
        nd=norm(doi)
        if nd and nd not in {"NA","NAN","NONE","UNKNOWN"}: keys.append(("doi",nd))
        nt=norm(title); ny=norm(year)
        if nt and ny and auth: keys.append(("tya",nt,ny,auth))
        for k in keys:
            if k in seen: union(i,seen[k])
            else: seen[k]=i
    groups=defaultdict(list)
    for i in range(len(parsed)): groups[find(i)].append(i)
    pred=["Unique"]*len(parsed)
    for m in groups.values():
        if len(m)>1:
            keep=min(m)
            for i in m:
                if i!=keep: pred[i]="Duplicate"
    m=metrics([x[4] for x in parsed],pred); m.update(dataset=ds,N=len(parsed),removed=sum(x=="Duplicate" for x in pred))
    rows.append(m)

with open(out/"endnote_simple_baseline_results.csv","w",newline="") as f:
    w=csv.DictWriter(f,fieldnames=["dataset","N","TP","TN","FP","FN","sensitivity","specificity","precision","F1","accuracy","removed"])
    w.writeheader(); w.writerows(rows)
(out/"endnote_simple_baseline_results.json").write_text(json.dumps(rows,indent=2))
print(json.dumps(rows,indent=2))


# Inspect archived ASySD pair artefacts from the original validation project.
osf_pairs={
    "depression_asysd_pairs.csv":"https://osf.io/download/2tkc9/",
    "srsr_asysd_pairs.csv":"https://osf.io/download/g5kzt/",
}
for fn,url in osf_pairs.items():
    req=urllib.request.Request(url,headers={"User-Agent":"MetaEvidence-Reviewer3-Audit/1.0"})
    with urllib.request.urlopen(req,timeout=300) as r:
        raw=r.read()
    (out/fn).write_bytes(raw)
    txt=raw[:200000].decode("latin1",errors="replace")
    (out/(fn+".head.txt")).write_text("\n".join(txt.splitlines()[:8]))
