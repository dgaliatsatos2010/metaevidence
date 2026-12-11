import urllib.request, pathlib, csv, json
out=pathlib.Path("reviewer3_endnote_outputs"); out.mkdir(exist_ok=True)
files={
"depression_asysd_pairs.csv":"https://osf.io/download/2tkc9/",
"srsr_asysd_pairs.csv":"https://osf.io/download/g5kzt/",
"depression_asysd.csv":"https://osf.io/download/n6dwy/",
"srsr_asysd.csv":"https://osf.io/download/3mx8z/",
}
for fn,url in files.items():
    req=urllib.request.Request(url,headers={"User-Agent":"MetaEvidence-Reviewer3-Audit/1.0"})
    with urllib.request.urlopen(req,timeout=600) as r:
        raw=r.read()
    p=out/fn; p.write_bytes(raw)
    with open(p,"r",encoding="latin1",errors="replace",newline="") as fh:
        reader=csv.DictReader(fh)
        head=[]
        n=0
        for row in reader:
            n+=1
            if len(head)<5: head.append(row)
        cols=reader.fieldnames or []
    info={"file":fn,"rows":n,"columns":cols,"head":head}
    (out/(fn+".info.json")).write_text(json.dumps(info,indent=2,default=str))
    print(fn,n,cols)
