from __future__ import annotations

import json
import os
import traceback
from dataclasses import asdict, is_dataclass
from pathlib import Path

OUT = Path("reviewer3_probe_outputs")
OUT.mkdir(exist_ok=True)

def obj_summary(obj):
    out = {"type": type(obj).__name__}
    if is_dataclass(obj):
        try:
            out["asdict"] = asdict(obj)
            return out
        except Exception:
            pass
    d = getattr(obj, "__dict__", None)
    if isinstance(d, dict):
        clean = {}
        for k, v in d.items():
            try:
                json.dumps(v, default=str)
                clean[k] = v
            except Exception:
                clean[k] = repr(v)
        out["dict"] = clean
    out["attrs"] = [a for a in dir(obj) if not a.startswith("_")][:200]
    return out

def write(name, data):
    (OUT / name).write_text(json.dumps(data, indent=2, default=str), encoding="utf-8")

def main():
    from metaevidence import (
        EvidenceSearch, SearchQuery, ConfidenceDeduplicationEngine,
        StudyLinkageEngine, ScreeningDecision, ScreeningLedger,
        ScreeningStage, PrismaBuilder, PrismaSearchContext, write_prisma_bundle,
    )

    query = SearchQuery('("SPRINT trial" OR NCT01206062)')
    search = EvidenceSearch(
        cache_dir=str(OUT / "cache"),
        audit_dir=str(OUT / "http_audit"),
    )
    run = search.run(
        query,
        sources=("pubmed", "openalex", "crossref", "europe_pmc"),
        max_records_per_source=12,
    )
    run.manifest.write_json(OUT / "search_manifest.json")
    print("RUN", type(run), getattr(run, "__dict__", {}))
    records = getattr(run, "records", None)
    if records is None:
        for cand in ("items", "results", "evidence_records"):
            if hasattr(run, cand):
                records = getattr(run, cand)
                break
    if records is None:
        raise RuntimeError("Could not locate records on SearchRun")
    records = list(records)
    print("N_RECORDS", len(records))
    write("run_summary.json", obj_summary(run))
    write("record_0.json", obj_summary(records[0]) if records else {})

    dedup = ConfidenceDeduplicationEngine().deduplicate(records)
    print("DEDUP", type(dedup), getattr(dedup, "__dict__", {}))
    write("dedup_summary.json", obj_summary(dedup))
    dedup_records = list(getattr(dedup, "records", []))
    print("N_DEDUP_RECORDS", len(dedup_records))
    if getattr(dedup, "assessments", None):
        write("assessment_0.json", obj_summary(dedup.assessments[0]))

    linked = StudyLinkageEngine().link(dedup_records)
    print("LINKED", type(linked), getattr(linked, "__dict__", {}))
    write("linkage_summary.json", obj_summary(linked))
    if getattr(linked, "families", None):
        write("family_0.json", obj_summary(linked.families[0]))

    ledger = ScreeningLedger()
    for i, rec in enumerate(dedup_records[: min(20, len(dedup_records))]):
        title = (getattr(rec, "title", "") or "").lower()
        if "sprint" in title or "blood pressure" in title or "hypertension" in title:
            decision = ScreeningDecision.INCLUDE
        else:
            decision = ScreeningDecision.MAYBE
        ledger.add(rec, decision, reviewer="provenance-audit")
    print("LEDGER", type(ledger), getattr(ledger, "__dict__", {}))
    write("ledger_summary.json", obj_summary(ledger))

    flow = PrismaBuilder.build_flow(
        search=run,
        deduplication=dedup,
        ledger=ledger,
        records=dedup_records,
        linkage=linked,
    )
    print("FLOW", type(flow), getattr(flow, "__dict__", {}))
    write("flow_summary.json", obj_summary(flow))
    report = PrismaBuilder.build_search_report(
        run,
        deduplication=dedup,
        context=PrismaSearchContext(
            study_registries=["ClinicalTrials.gov"],
            peer_review="Not applicable: provenance-audit demonstration.",
        ),
    )
    write("search_report_summary.json", obj_summary(report))
    write_prisma_bundle(OUT / "prisma_bundle", flow=flow, search_report=report, search=run)

    print("PROBE_OK")

if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        raise
