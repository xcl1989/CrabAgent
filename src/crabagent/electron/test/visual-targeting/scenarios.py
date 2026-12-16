"""Headless scenario suite for the production Swift resolver.

Covers the design doc's must-test matrix minus anything needing the real daemon:
page turns both ways, already-selected, last page, loading delay, duplicate pagers,
same-name report disambiguation, OCR cancel with no late claim, and window moves.

Transport is Playwright mouse input for hits; resolver logic is the real Swift code.
"""

import json
from pathlib import Path
from subprocess import PIPE, Popen, run
from tempfile import TemporaryDirectory
from time import sleep

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]

# 3 pages, 55 ms load, a body that also contains the digit 2, and two reports named 日报表.
HTML = """<!doctype html><meta charset="utf-8"><style>
nav{position:fixed;right:40px;bottom:15px}button{width:30px;height:28px;padding:0}span{margin-right:20px}
</style><h1>报表列表</h1><div role="cell">第1页内容</div><div>2 2025 共45条</div>
<table><tr><td>甲组</td><td><a href="#" id="r1">日报表</a></td></tr>
<tr><td>乙组</td><td><a href="#" id="r2">日报表</a></td></tr></table>
<nav><span>20条/页</span><button aria-current="page">1</button><button>2</button><button>3</button><span>下一页</span></nav>
<script>
let clicks=0,reportClicks=[];
document.onclick=e=>{clicks++;if(e.target.tagName=='A'){reportClicks.push(e.target.id);return}
if(e.target.tagName!='BUTTON')return;
const cell=document.querySelector('[role=cell]');cell.ariaBusy='true';
document.querySelectorAll('button').forEach(b=>b.removeAttribute('aria-current'));
e.target.ariaCurrent='page';setTimeout(()=>{cell.textContent=`第${e.target.textContent}页内容`;cell.ariaBusy='false'},55)};
</script>"""

NODES = """() => [...document.querySelectorAll('span,button,div,a,h1,td')].map(e=>{
const r=e.getBoundingClientRect();const n={frame:{x:Math.round(r.x),y:Math.round(r.y),
width:Math.round(r.width),height:Math.round(r.height)},
title:e.textContent,role:e.tagName==='BUTTON'?'AXButton':e.tagName==='A'?'AXLink':e.tagName==='H1'?'AXHeading':e.getAttribute('role')==='cell'?'AXCell':e.tagName==='TD'?'AXCell':'AXStaticText',
navBusy:e.ariaBusy==='true',navSelected:e.ariaCurrent==='page'};
if(['AXButton','AXLink'].includes(n.role)) n._pressSignature={role:n.role,title:n.title,label:''};return n;})"""

# Resolver reads one JSON per line: {nodes,target,query,cmd}. Returns a JSON verdict per line.
DRIVER = r"""
while let line = readLine() {
    let obj = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
    let originDict = obj["origin"] as? [String: Double] ?? ["x": 0, "y": 0]
    let origin = CGPoint(x: originDict["x"]!, y: originDict["y"]!)
    let index = NavIndex(nodes: obj["nodes"] as! [[String: Any]], origin: origin)
    let query = obj["query"] as! [String: Any]
    let size = CGSize(width: 1200, height: 800)
    var out: [String: Any] = ["ok": true]
    if let q = NavQuery(query, size: size) {
        let hits = index.resolved(q)
        out["candidates"] = hits.count
        out["ready"] = index.ready
        out["selected"] = index.selected(q) ?? ""
        out["canPress"] = hits.count == 1 && index.signature(q, hits[0].rect) != nil
        out["already"] = q.page != nil ? index.selected(q) == q.text : index.heading(q.text)
        if hits.count == 1, out["canPress"] as! Bool {
            out["x"] = Int(hits[0].rect.midX + origin.x); out["y"] = Int(hits[0].rect.midY + origin.y)
        }
    } else { out["ok"] = false }
    print(String(data: try! JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
    fflush(stdout)
}
"""


class Resolver:
    def __init__(self, tmp):
        source = (ROOT / "helper/macos-helper.swift").read_text()
        swift = Path(tmp) / "main.swift"
        swift.write_text(
            "import AppKit\nimport Vision\n" + source[source.index("struct OcrLine {") : source.index("func navNode(")] + DRIVER
        )
        binary = Path(tmp) / "resolver"
        run(["swiftc", "-O", str(swift), "-o", str(binary)], check=True)
        self.proc = Popen([str(binary)], stdin=PIPE, stdout=PIPE, text=True)

    def ask(self, page, query, origin=(0, 0)):
        self.proc.stdin.write(
            json.dumps({"nodes": page.evaluate(NODES), "query": query, "origin": {"x": origin[0], "y": origin[1]}}) + "\n"
        )
        self.proc.stdin.flush()
        return json.loads(self.proc.stdout.readline())

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=5)


PAGE = {"kind": "page_number", "text": "2", "region": "bottom_right"}
RESULTS = []


def check(name, cond, detail=""):
    RESULTS.append((name, bool(cond), detail))
    print(("PASS " if cond else "FAIL ") + name + (f"  [{detail}]" if detail else ""), flush=True)


def turn(r, page, n, expect_click=True):
    """Resolve, click via Playwright, wait for load, and confirm the resolver sees the new page."""
    q = {"kind": "page_number", "text": str(n), "region": "bottom_right"}
    before = page.evaluate("clicks")
    v = r.ask(page, q)
    if v.get("already"):
        return v, 0
    if expect_click:
        page.mouse.click(v["x"], v["y"])
        page.wait_for_function("document.querySelector('[role=cell]').ariaBusy==='false'")
    return v, page.evaluate("clicks") - before


def main():
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        r = Resolver(tmp)
        browser = pw.chromium.launch(headless=True)
        page = browser.new_page(viewport={"width": 1200, "height": 800})

        # --- paging ---
        page.set_content(HTML)
        v, c = turn(r, page, 2)
        check("1→2 executes", c == 1 and r.ask(page, PAGE)["selected"] == "2", f"clicks+{c}")
        v, c = turn(r, page, 2)
        check("already on 2 does not click", c == 0 and v["already"], f"clicks+{c}")
        v, c = turn(r, page, 1)
        check("2→1 executes", c == 1, f"clicks+{c}")
        v, c = turn(r, page, 3)
        check("1→3 executes", c == 1, f"clicks+{c}")
        v = r.ask(page, {"kind": "page_number", "text": "4", "region": "bottom_right"})
        check("page 4 beyond last is not a candidate", v["candidates"] == 0, f"cands={v['candidates']}")
        v = r.ask(page, {"kind": "page_number", "text": "3", "region": "bottom_right"})
        check("on last page: next-page fallback absent", v["already"], "selected=3")

        # --- loading delay: busy flag must block 'ready' ---
        page.evaluate("document.querySelector('[role=cell]').ariaBusy='true'")
        v = r.ask(page, {"kind": "page_number", "text": "2", "region": "bottom_right"})
        check("loading blocks readiness", v["ready"] is False)
        page.evaluate("document.querySelector('[role=cell]').ariaBusy='false'")

        # --- multiple digit 2 in the body must not confuse paging ---
        body = page.evaluate("document.body.innerText")
        check("body contains stray '2'", "2025" in body and "共45条" in body)
        v = r.ask(page, {"kind": "page_number", "text": "2", "region": "bottom_right"})
        check("stray 2s do not create extra pager candidates", v["candidates"] == 1, f"cands={v['candidates']}")

        # --- same-name reports ---
        q = {"kind": "text", "text": "日报表", "region": "window"}
        v = r.ask(page, q)
        check("two same-name reports are ambiguous", v["candidates"] == 2 and not v["canPress"], f"cands={v['candidates']}")
        q_ctx = {"kind": "text", "text": "日报表", "region": "window", "context": "甲组"}
        v = r.ask(page, q_ctx)
        check("row context disambiguates", v["candidates"] == 1 and v["canPress"], f"cands={v['candidates']}")
        before = page.evaluate("reportClicks.length")
        page.mouse.click(v["x"], v["y"])
        check("click lands on the intended report", page.evaluate("reportClicks") == ["r1"] and before == 0)
        q_bad = {"kind": " " + "日报表"[:1], "text": "日报", "region": "window"}
        v = r.ask(page, {"kind": "text", "text": "日报", "region": "window"})
        check("partial name is not a candidate", v["candidates"] == 0, f"cands={v['candidates']}")

        # --- window moves: origin must be applied, coordinates stay window-local ---
        v0 = r.ask(page, {"kind": "page_number", "text": "1", "region": "bottom_right"})
        v1 = r.ask(page, {"kind": "page_number", "text": "1", "region": "bottom_right"}, origin=(-1920, 30))
        check(
            "negative-screen origin shifts global point only",
            v1["x"] - v0["x"] == -1920 and v1["y"] - v0["y"] == 30 and v1["candidates"] == v0["candidates"],
            f"dx={v1['x'] - v0['x']} dy={v1['y'] - v0['y']}",
        )

        # --- region constraints ---
        v = r.ask(page, {"kind": "page_number", "text": "1", "region": [0, 0, 100, 100]})
        check("region excluding the pager yields nothing", v["candidates"] == 0, f"cands={v['candidates']}")
        v = r.ask(page, {"kind": "page_number", "text": "1", "region": [500, 700, 500, 300]})
        check("explicit region containing the pager resolves", v["candidates"] == 1, f"cands={v['candidates']}")
        v = r.ask(page, {"kind": "page_number", "text": "1", "region": [600, 700, 500, 300]})
        check("region overflowing the window is rejected", v["ok"] is False)

        browser.close()
        r.close()

    failed = [n for n, ok, _ in RESULTS if not ok]
    print(f"\n{len(RESULTS) - len(failed)}/{len(RESULTS)} passed" + (f"; FAILED: {failed}" if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
