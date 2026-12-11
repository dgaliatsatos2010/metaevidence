import urllib.request, pathlib, pandas as pd, json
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
    df=pd.read_csv(p,low_memory=False,encoding="latin1")
    info={"file":fn,"shape":list(df.shape),"columns":list(df.columns),"head":df.head(5).to_dict(orient="records")}
    (out/(fn+".info.json")).write_text(json.dumps(info,indent=2,default=str))
    print(fn,df.shape,list(df.columns))
