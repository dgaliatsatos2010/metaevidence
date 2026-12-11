#!/usr/bin/env bash
set -euo pipefail
rm -rf reviewer3_comment3_outputs
mkdir -p reviewer3_comment3_outputs/data
python -m pip install --quiet pandas

python - <<'PY'
import json, urllib.request, pathlib, re, csv, math
from collections import defaultdict

out=pathlib.Path("reviewer3_comment3_outputs")
datadir=out/"data"
UA={"User-Agent":"MetaEvidence-Reviewer3-Audit/1.0"}

def get_json(url):
    req=urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.load(r)

def collect_pages(url):
    vals=[]
    while url:
        data=get_json(url)
        vals.extend(data.get("data",[]))
        url=data.get("links",{}).get("next")
    return vals

nodes=[]; seen=set()
def walk_nodes(node_id,depth=0):
    if node_id in seen: return
    seen.add(node_id)
    node=get_json(f"https://api.osf.io/v2/nodes/{node_id}/")
    title=node.get("data",{}).get("attributes",{}).get("title")
    nodes.append({"id":node_id,"title":title,"depth":depth})
    for ch in collect_pages(f"https://api.osf.io/v2/nodes/{node_id}/children/?page[size]=100"):
        walk_nodes(ch["id"],depth+1)
walk_nodes("c9evs")
(out/"osf_nodes.json").write_text(json.dumps(nodes,indent=2))

items=[]
def walk_files(url,node_id,node_title):
    for x in collect_pages(url):
        a=x.get("attributes",{}); rel=x.get("relationships",{}); links=x.get("links",{})
        kind=a.get("kind")
        item={
            "node_id":node_id,"node_title":node_title,"name":a.get("name"),"kind":kind,
            "path":a.get("path"),"materialized_path":a.get("materialized_path"),"size":a.get("size"),
            "download":links.get("download"),"self":links.get("self"),"id":x.get("id"),"provider":a.get("provider")
        }
        items.append(item)
        if kind=="folder":
            href=rel.get("files",{}).get("links",{}).get("related",{}).get("href")
            if href: walk_files(href,node_id,node_title)

for n in nodes:
    for p in collect_pages(f"https://api.osf.io/v2/nodes/{n['id']}/files/"):
        href=p.get("relationships",{}).get("files",{}).get("links",{}).get("related",{}).get("href")
        if href: walk_files(href,n["id"],n["title"])
(out/"osf_listing.json").write_text(json.dumps(items,indent=2))

targets={
 "Depression":"final_labelled_depression_duplicates_calc_performance.csv",
 "SRSR":"final_labelled_SRSR_duplicates_calc_performance.csv",
}
selected={}
for label,fn in targets.items():
    matches=[x for x in items if x.get("name")==fn]
    if len(matches)!=1:
        raise RuntimeError(f"Expected one OSF file for {label} {fn}; found {len(matches)}")
    selected[label]=matches[0]
    url=matches[0]["download"]
    if not url: raise RuntimeError(f"No download URL for {fn}")
    dest=datadir/f"{label.lower()}_final_labelled.csv"
    req=urllib.request.Request(url,headers=UA)
    with urllib.request.urlopen(req,timeout=600) as r, open(dest,"wb") as w:
        while True:
            b=r.read(1024*1024)
            if not b: break
            w.write(b)
    print(label, dest, dest.stat().st_size)

(out/"selected_files.json").write_text(json.dumps(selected,indent=2))

# Basic structure + simple deterministic baseline.
def norm(s):
    if s is None: return ""
    s=str(s).upper().strip()
    s=re.sub(r"https?://(dx\.)?doi\.org/","",s)
    s=re.sub(r"^DOI:?\s*","",s)
    s=re.sub(r"[^A-Z0-9]+"," ",s)
    return " ".join(s.split())

def first_author(s):
    s=norm(s)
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

simple_results={}
for label in targets:
    path=datadir/f"{label.lower()}_final_labelled.csv"
    import pandas as pd
    df=pd.read_csv(path,low_memory=False,encoding=("latin1" if label=="SRSR" else "utf-8-sig"),encoding_errors="replace")
    cols=list(df.columns)
    (out/f"{label.lower()}_columns.json").write_text(json.dumps(cols,indent=2))
    (out/f"{label.lower()}_head.json").write_text(df.head(5).to_json(orient="records",indent=2))
    # Rename likely case variants for lookup
    cmap={re.sub(r"[^a-z0-9]+","",c.lower()):c for c in cols}
    needed=["recordid","label"]
    for n in needed:
        if n not in cmap: raise RuntimeError(f"{label}: missing {n}; cols={cols}")
    rid=cmap["recordid"]; goldcol=cmap["label"]
    # Deterministic grouping: exact normalized DOI when present; otherwise exact normalized title+year+first-author.
    parent=list(range(len(df)))
    rank=[0]*len(df)
    def find(x):
        while parent[x]!=x:
            parent[x]=parent[parent[x]]; x=parent[x]
        return x
    def union(a,b):
        ra,rb=find(a),find(b)
        if ra==rb:return
        if rank[ra]<rank[rb]: ra,rb=rb,ra
        parent[rb]=ra
        if rank[ra]==rank[rb]: rank[ra]+=1
    key_first={}
    doi_col=cmap.get("doi"); title_col=cmap.get("title"); year_col=cmap.get("year"); author_col=cmap.get("author")
    for i,row in df.iterrows():
        keys=[]
        doi=norm(row.get(doi_col,"")) if doi_col else ""
        if doi and doi not in {"NA","NAN","NONE","UNKNOWN"}:
            keys.append(("doi",doi))
        title=norm(row.get(title_col,"")) if title_col else ""
        year=norm(row.get(year_col,"")) if year_col else ""
        auth=first_author(row.get(author_col,"")) if author_col else ""
        if title and year and auth:
            keys.append(("tya",title,year,auth))
        for k in keys:
            if k in key_first: union(i,key_first[k])
            else:key_first[k]=i
    groups=defaultdict(list)
    for i in range(len(df)): groups[find(i)].append(i)
    pred=["Unique"]*len(df)
    # Blind representative: first row index; all other records in a detected group are duplicates.
    for members in groups.values():
        if len(members)>1:
            keep=min(members)
            for i in members:
                if i!=keep: pred[i]="Duplicate"
    gold=[str(x) for x in df[goldcol]]
    simple_results[label]=metrics(gold,pred)
    simple_results[label]["N"]=len(df)
    simple_results[label]["groups_gt1"]=sum(len(v)>1 for v in groups.values())
    simple_results[label]["removed"]=sum(p=="Duplicate" for p in pred)
(out/"simple_baseline_results.json").write_text(json.dumps(simple_results,indent=2))
PY

# Install only dependencies required to source and run ASySD deduplication code.
Rscript - <<'RS'
options(repos=c(CRAN="https://cloud.r-project.org"))
pkgs <- c("dplyr","tidyr","RecordLinkage","utf8","igraph","progressr","shiny","rlang")
need <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly=TRUE)]
if(length(need)) install.packages(need, Ncpus=2)
RS

rm -rf /tmp/ASySD
git clone --depth 1 https://github.com/camaradesuk/ASySD.git /tmp/ASySD
cd /tmp/ASySD
git fetch --depth 1 origin 7b240f14284e74d4d726e3a9a7e3c4e2bfd8a7f3
git checkout 7b240f14284e74d4d726e3a9a7e3c4e2bfd8a7f3
cd "$GITHUB_WORKSPACE"

Rscript - <<'RS'
suppressPackageStartupMessages({
 library(dplyr); library(tidyr); library(RecordLinkage); library(utf8); library(igraph); library(progressr); library(shiny); library(rlang)
})
# Source package R code directly at a pinned source commit.
rfiles <- list.files("/tmp/ASySD/R", pattern="\\.R$", full.names=TRUE)
for(f in rfiles) source(f)

calc_metrics <- function(data, kept_ids){
  pred <- ifelse(as.character(data$record_id) %in% as.character(kept_ids), "Unique", "Duplicate")
  gold <- as.character(data$label)
  TP <- sum(gold=="Duplicate" & pred=="Duplicate", na.rm=TRUE)
  TN <- sum(gold=="Unique" & pred=="Unique", na.rm=TRUE)
  FP <- sum(gold=="Unique" & pred=="Duplicate", na.rm=TRUE)
  FN <- sum(gold=="Duplicate" & pred=="Unique", na.rm=TRUE)
  sens <- TP/(TP+FN); spec <- TN/(TN+FP); prec <- TP/(TP+FP)
  f1 <- 2*prec*sens/(prec+sens); acc <- (TP+TN)/(TP+TN+FP+FN)
  data.frame(TP,TN,FP,FN,sensitivity=sens,specificity=spec,precision=prec,F1=f1,accuracy=acc)
}

run_one <- function(label,path){
  d <- read.csv(path, stringsAsFactors=FALSE, check.names=FALSE, fileEncoding="latin1")
  nm <- names(d)
  key <- tolower(gsub("[^a-z0-9]","",nm))
  rename_map <- c(author="author",year="year",journal="journal",doi="doi",title="title",pages="pages",volume="volume",number="number",abstract="abstract",recordid="record_id",isbn="isbn",label="label",source="source",duplicateid="gold_duplicate_id")
  for(k in names(rename_map)){ if(k %in% key){ names(d)[match(k,key)] <- rename_map[[k]] } }
  if(!"source" %in% names(d)) d$source <- "ASySD benchmark"
  # Avoid ASySD's rerun path if benchmark carries a gold duplicate_id field.
  if("duplicate_id" %in% names(d)) names(d)[names(d)=="duplicate_id"] <- "gold_duplicate_id"
  if(!"record_id" %in% names(d)) stop("record_id missing")
  if(!"label" %in% names(d)) stop("label missing")
  d$record_id <- as.character(d$record_id)
  # Default/blind retention: keep_label=NULL and keep_source=NULL.
  t0 <- proc.time()
  res <- dedup_citations(d, manual_dedup=FALSE, merge_citations=FALSE,
                         keep_source=NULL, keep_label=NULL, user_input=1)
  elapsed <- as.numeric((proc.time()-t0)["elapsed"])
  kept <- as.character(res$unique$record_id)
  m <- calc_metrics(d,kept)
  m$dataset <- label
  m$N <- nrow(d)
  m$kept <- length(kept)
  m$removed <- nrow(d)-length(kept)
  m$elapsed_seconds <- elapsed
  write.csv(m, file.path("reviewer3_comment3_outputs",paste0("asysd_default_",tolower(label),"_metrics.csv")),row.names=FALSE)
  saveRDS(list(metrics=m,unique=res$unique), file.path("reviewer3_comment3_outputs",paste0("asysd_default_",tolower(label),".rds")))
  m
}

dep <- run_one("Depression","reviewer3_comment3_outputs/data/depression_final_labelled.csv")
srsr <- run_one("SRSR","reviewer3_comment3_outputs/data/srsr_final_labelled.csv")
all <- bind_rows(dep,srsr)
write.csv(all,"reviewer3_comment3_outputs/asysd_default_results.csv",row.names=FALSE)
print(all)
writeLines(capture.output(sessionInfo()),"reviewer3_comment3_outputs/R_sessionInfo.txt")
RS

python - <<'PY'
import json, pathlib, pandas as pd, hashlib
out=pathlib.Path("reviewer3_comment3_outputs")
asys=pd.read_csv(out/"asysd_default_results.csv")
simp=json.load(open(out/"simple_baseline_results.json"))
rows=[]
for _,r in asys.iterrows():
    rows.append({"dataset":r["dataset"],"method":"ASySD default rerun","status":"post hoc matched/default-retention",
                 **{k:float(r[k]) if k in ["sensitivity","specificity","precision","F1","accuracy"] else int(r[k]) for k in ["TP","TN","FP","FN","sensitivity","specificity","precision","F1","accuracy"]}})
for ds,m in simp.items():
    rows.append({"dataset":ds,"method":"Exact DOI / exact title-year-author baseline","status":"post hoc simple baseline",**m})
pd.DataFrame(rows).to_csv(out/"comparator_results_combined.csv",index=False)
hashes={}
for p in (out/"data").glob("*.csv"):
    hashes[p.name]=hashlib.sha256(p.read_bytes()).hexdigest()
(out/"benchmark_sha256.json").write_text(json.dumps(hashes,indent=2))
PY
