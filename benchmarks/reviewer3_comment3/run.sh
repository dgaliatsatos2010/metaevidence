#!/usr/bin/env bash
set -euo pipefail
mkdir -p reviewer3_comment3_outputs

python - <<'PY'
import json, urllib.request, pathlib, sys
out=pathlib.Path("reviewer3_comment3_outputs")
UA={"User-Agent":"MetaEvidence-Reviewer3-Audit/1.0"}

def get(url):
    req=urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=90) as r:
        return json.load(r)

def collect_pages(url):
    vals=[]
    while url:
        data=get(url)
        vals.extend(data.get("data",[]))
        url=data.get("links",{}).get("next")
    return vals

nodes=[]
seen=set()
def walk_nodes(node_id, depth=0):
    if node_id in seen: return
    seen.add(node_id)
    node=get(f"https://api.osf.io/v2/nodes/{node_id}/")
    title=node.get("data",{}).get("attributes",{}).get("title")
    nodes.append({"id":node_id,"title":title,"depth":depth})
    children=collect_pages(f"https://api.osf.io/v2/nodes/{node_id}/children/?page[size]=100")
    for ch in children:
        cid=ch["id"]
        walk_nodes(cid, depth+1)

walk_nodes("c9evs")
(out/"osf_nodes.json").write_text(json.dumps(nodes,indent=2))

items=[]
def walk_files_api(url,node_id,node_title,prefix=""):
    for x in collect_pages(url):
        a=x.get("attributes",{})
        rel=x.get("relationships",{})
        kind=a.get("kind")
        item={
            "node_id":node_id,"node_title":node_title,
            "name":a.get("name"),"kind":kind,"path":a.get("path"),
            "materialized_path":a.get("materialized_path"),
            "size":a.get("size"),
            "download":a.get("links",{}).get("download"),
            "self":x.get("links",{}).get("self"),
            "id":x.get("id"),"provider":a.get("provider"),
        }
        items.append(item)
        if kind=="folder":
            href=rel.get("files",{}).get("links",{}).get("related",{}).get("href")
            if href:
                walk_files_api(href,node_id,node_title,prefix+a.get("name","")+"/")

for n in nodes:
    root=collect_pages(f"https://api.osf.io/v2/nodes/{n['id']}/files/")
    for p in root:
        href=p.get("relationships",{}).get("files",{}).get("links",{}).get("related",{}).get("href")
        if href:
            walk_files_api(href,n["id"],n["title"])

(out/"osf_listing.json").write_text(json.dumps(items,indent=2))
print("NODES")
for n in nodes:
    print(n)
print("\nFILES")
for x in items:
    print(x.get("node_title"),"|",x.get("kind"),"|",x.get("materialized_path") or x.get("name"),"|",x.get("size"),"|",x.get("download"))
PY
