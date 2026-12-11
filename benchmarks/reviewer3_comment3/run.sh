#!/usr/bin/env bash
set -euo pipefail
mkdir -p reviewer3_comment3_outputs

python - <<'PY'
import json, urllib.request, pathlib
out=pathlib.Path("reviewer3_comment3_outputs")

def get(url):
    req=urllib.request.Request(url, headers={"User-Agent":"MetaEvidence-Reviewer3-Audit/1.0"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)

root=get("https://api.osf.io/v2/nodes/c9evs/files/")
(out/"osf_root.json").write_text(json.dumps(root,indent=2))

items=[]
def walk(url, prefix=""):
    data=get(url)
    while True:
        for x in data.get("data",[]):
            a=x.get("attributes",{})
            rel=x.get("relationships",{})
            kind=a.get("kind")
            item={
                "name":a.get("name"),"kind":kind,"path":a.get("path"),
                "materialized_path":a.get("materialized_path"),
                "size":a.get("size"),
                "download":a.get("links",{}).get("download"),
                "self":x.get("links",{}).get("self"),
                "id":x.get("id"),
                "provider":a.get("provider"),
            }
            items.append(item)
            if kind=="folder":
                files=rel.get("files",{}).get("links",{}).get("related",{}).get("href")
                if files:
                    walk(files,prefix+a.get("name","")+"/")
        nxt=data.get("links",{}).get("next")
        if not nxt: break
        data=get(nxt)

for p in root.get("data",[]):
    href=p.get("relationships",{}).get("files",{}).get("links",{}).get("related",{}).get("href")
    if href: walk(href)
(out/"osf_listing.json").write_text(json.dumps(items,indent=2))
for x in items:
    print(x.get("kind"), x.get("materialized_path") or x.get("name"), x.get("download"))
PY
