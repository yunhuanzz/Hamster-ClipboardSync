#!/usr/bin/env python3
"""栖字 CandidateQuality: 数据集指标 + 垃圾嫌疑 + 对比报告。

用法:
  candidate_quality.py evaluate results.json [--dataset dataset.json]
    results.json: {caseId: [候选词...]} (真机/引擎导出)
    输出 Top1/Top5/Top10/Junk@10/MRR 与逐例名次。
  candidate_quality.py compare old.json new.json
    两份 results 对比, 指标差 + 退化用例。
  candidate_quality.py junk-suspects dict.yaml [more...]
    扫词典表: 集外字单字/含集外字多字/无注音长词,
    输出垃圾嫌疑清单 (准入分级 rare 候选)。
CoreML/Vime 重排是后期阶段; 异步重排结果必须走
同输入冻结合并, 不许候选跳动 (见审计文档)。
"""
import json, sys, unicodedata
from pathlib import Path

def load(p): return json.loads(Path(p).read_text())
def metrics(dataset, results):
    cases = dataset["cases"]; top = {1:0,5:0,10:0}; mrr = 0.0; junk = 0; slots = 0; rows = []
    for c in cases:
        cands = results.get(c["id"], [])
        rank = cands.index(c["target"]) + 1 if c["target"] in cands else None
        for k in top:
            if rank and rank <= k: top[k] += 1
        if rank: mrr += 1.0 / rank
        front = cands[:10]; slots += len(front)
        bad = [w for w in front if w in c.get("forbidden", [])]
        junk += len(bad)
        rows.append({"id":c["id"],"category":c["category"],"target":c["target"],
                     "rank":rank,"junkInTop10":bad,"top3":cands[:3]})
    n = len(cases) or 1
    return {"cases":len(cases),
            "top1":round(top[1]/n,4),"top5":round(top[5]/n,4),
            "top10":round(top[10]/n,4),
            "junkAt10":round(junk/slots,4) if slots else 0,
            "mrr":round(mrr/n,4),"rows":rows}

def is_han(ch): return '\u3400' <= ch <= '\u9fff' or ch >= '\U00020000'
def gb2312_level(ch):
    try: b = ch.encode('gb2312')
    except UnicodeEncodeError: return 0
    return 1 if len(b)==2 and b[0] <= 0xD7 else 2

def junk_suspects(paths):
    out = []
    for p in paths:
        for line in Path(p).read_text(errors='ignore').splitlines():
            if not line or line.startswith('#') or line in ('---','...'): continue
            parts = line.split('\t'); word = parts[0].strip()
            if not word or not all(is_han(c) for c in word): continue
            levels = [gb2312_level(c) for c in word]
            reason = None
            if len(word)==1 and levels[0]!=1: reason='rare-single'
            elif 0 in levels: reason='contains-out-of-gb2312'
            elif len(word)>=4 and len(parts)<3: reason='long-no-annotation'
            if reason: out.append({"word":word,"file":Path(p).name,"reason":reason})
    return out

if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv)>1 else 'evaluate'
    here = Path(__file__).parent
    if cmd=='evaluate':
        ds = load(sys.argv[3] if len(sys.argv)>3 else here/'dataset.json')
        print(json.dumps(metrics(ds, load(sys.argv[2])), ensure_ascii=False, indent=2))
    elif cmd=='compare':
        ds = load(here/'dataset.json')
        a,b = metrics(ds,load(sys.argv[2])), metrics(ds,load(sys.argv[3]))
        keys=['top1','top5','top10','junkAt10','mrr']
        print(json.dumps({k:{"old":a[k],"new":b[k],"delta":round(b[k]-a[k],4)} for k in keys},
                         ensure_ascii=False,indent=2))
        for ra,rb in zip(a['rows'],b['rows']):
            if (rb['rank'] or 99) > (ra['rank'] or 99) or rb['junkInTop10']:
                print('REGRESS',rb)
    elif cmd=='junk-suspects':
        sus = junk_suspects(sys.argv[2:])
        print(json.dumps({"count":len(sus),"sample":sus[:50]},ensure_ascii=False,indent=2))
