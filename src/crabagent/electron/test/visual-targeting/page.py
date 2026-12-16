"""Exercise the production Swift resolver against a disposable offline Chromium page.

The transport here is Playwright mouse input, NOT native AXPress or a user profile.
"""

import json
from pathlib import Path
from statistics import median
from subprocess import PIPE, Popen, run
from tempfile import TemporaryDirectory
from time import perf_counter

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
HTML = """<!doctype html><meta charset="utf-8"><style>
nav{position:fixed;right:40px;bottom:15px}button{width:30px;height:28px;padding:0}span{margin-right:20px}
</style><div role="cell">第1页内容</div><div>2 2025 共24条</div>
<nav><span>20条/页</span><button aria-current="page">1</button><button>2</button><span>下一页</span></nav>
<script>let clicks=0;document.onclick=e=>{clicks++;if(e.target.tagName!='BUTTON')return;
const cell=document.querySelector('[role=cell]');cell.ariaBusy='true';
document.querySelectorAll('button').forEach(b=>b.removeAttribute('aria-current'));
e.target.ariaCurrent='page';setTimeout(()=>{cell.textContent=`第${e.target.textContent}页内容`;cell.ariaBusy='false'},55)};
</script>"""
NODES = """() => [...document.querySelectorAll('span,button,div')].map(e=>{
const r=e.getBoundingClientRect();const n={frame:{x:Math.round(r.x),y:Math.round(r.y),
width:Math.round(r.width),height:Math.round(r.height)},
title:e.textContent,role:e.getAttribute('role')==='cell'?'AXCell':e.tagName==='BUTTON'?'AXButton':'AXStaticText',
navBusy:e.ariaBusy==='true',navSelected:e.ariaCurrent==='page'};
if(n.role==='AXButton') n._pressSignature={role:n.role,title:n.title,label:''};return n;})"""
DRIVER = """
while let line=readLine() {
 let obj=try! JSONSerialization.jsonObject(with:Data(line.utf8)) as! [String:Any]
 let index=NavIndex(nodes:obj["nodes"] as! [[String:Any]],origin:.zero)
 let q=NavQuery(["kind":"page_number","text":obj["target"]!,"region":"bottom_right"],
 size:CGSize(width:1200,height:800))!
 let hits=index.candidates(q)
 if hits.count != 1 || !index.ready || index.selected(q)==nil {print("skip")}
 else if index.selected(q)==q.text {print("ready")}
 else if index.signature(q,hits[0].rect) != nil {print("\\(hits[0].rect.midX) \\(hits[0].rect.midY)")}
 else {print("skip")}
 fflush(stdout)
}
"""


def main():
    source = (ROOT / "helper/macos-helper.swift").read_text()
    with TemporaryDirectory() as tmp, sync_playwright() as pw:
        swift = Path(tmp) / "main.swift"
        swift.write_text(
            "import AppKit\nimport Vision\n"
            + source[source.index("struct OcrLine {") : source.index("func navNode(")]
            + DRIVER
        )
        binary = Path(tmp) / "resolver"
        run(["swiftc", "-O", str(swift), "-o", str(binary)], check=True)
        browser = pw.chromium.launch(headless=True)
        page = browser.new_page(viewport={"width": 1200, "height": 800})
        page.set_content(HTML)
        with Popen([str(binary)], stdin=PIPE, stdout=PIPE, text=True) as proc:

            def locate(n):
                proc.stdin.write(json.dumps({"nodes": page.evaluate(NODES), "target": str(n)}) + "\n")
                proc.stdin.flush()
                return proc.stdout.readline().strip()

            times = []
            for i in range(60):
                n = 2 - i % 2
                start = perf_counter()
                x, y = map(float, locate(n).split())
                page.mouse.click(x, y)
                page.wait_for_function("document.querySelector('[role=cell]').ariaBusy==='false'")
                assert locate(n) == "ready" and page.locator("[role=cell]").inner_text() == f"第{n}页内容"
                assert page.evaluate("clicks") == i + 1
                times.append((perf_counter() - start) * 1000)
            page.evaluate(
                "constNav=>{const c=constNav.cloneNode(true);c.style.bottom='65px';document.body.appendChild(c)}",
                page.locator("nav").element_handle(),
            )
            assert locate(2) == "skip" and page.evaluate("clicks") == 60
            print(f"60/60; duplicate pager skipped; p50={median(times):.1f} ms p95={sorted(times)[56]:.1f} ms")
            proc.stdin.close()
        browser.close()


if __name__ == "__main__":
    main()
