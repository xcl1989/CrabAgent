// Synthetic fixture, window-local points. No user pixels or desktop access.
let window = CGSize(width: 1920, height: 1170)
let region = CGRect(x: 1500.25, y: 1090.5, width: 405, height: 78)
func fixture(_ scale: Int) -> CGImage {
    let ctx = CGContext(
        data: nil, width: 1920 * scale, height: 1170 * scale,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(origin: .zero, size: window))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    func label(_ text: NSString, _ x: CGFloat, _ y: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black,
        ]
        let size = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: x - size.width / 2, y: window.height - y - size.height / 2), withAttributes: attrs)
    }
    label("共24条", 1540, 1144)
    label("20条/页", 1630, 1144)
    label("1", 1726, 1144)
    label("2", 1756, 1144)
    label("下一页", 1840, 1144)
    label("2025", 1630, 1105)
    label("2", 1756, 1105)
    return ctx.makeImage()!
}
func token(_ s: String, _ x: CGFloat, _ y: CGFloat = 1144, _ confidence: Float = 1) -> TargetToken {
    TargetToken(text: s, rect: CGRect(x: x - 5, y: y - 7, width: 10, height: 14), confidence: confidence)
}
let base = [token("20条/页", 1630), token("1", 1726), token("共24条", 1540), token("2025", 1600), token("2", 1756, 1105)]
let row = base + [token("2", 1756)]
precondition(pageCandidates(2, tokens: row).count == 1 && pageCandidates(1, tokens: row).count == 1)
precondition(pageCandidates(2, tokens: base + [token("1 2", 1756), token("2", 1756, 1144, 0.4)]).isEmpty)
precondition(pageCandidates(2, tokens: Array(row.suffix(1)) + [token("1", 1726)]).isEmpty)
precondition(pageCandidates(2, tokens: row + [token("1", 1520), token("2", 1550)]).count == 2)
let global = visionBoxToGlobal(
    CGRect(x: 0.9, y: 0, width: 0.1, height: 0.1),
    winFrame: CGRect(x: -1920, y: 30, width: 1920, height: 1170))
precondition(global.minX == -192 && global.maxY == 1200)
let runs = Int(CommandLine.arguments[1])!
precondition((1...100).contains(runs))
for scale in [1, 2] {
    let image = fixture(scale)
    for invalid in [region.offsetBy(dx: 20, dy: 0), CGRect(origin: .zero, size: window)] {
        do {
            _ = try recognizeRegion(image, window: window, region: invalid, zoom: 3)
            fatalError("invalid crop")
        } catch TargetCropError.invalidRegion {}
    }
    for zoom in [1, 3] {
        var times = [Double]()
        var hits = 0
        var strict = 0
        var wrong = 0
        var maxError = 0.0
        for _ in 0..<runs {
            let start = ProcessInfo.processInfo.systemUptime
            let tokens = try autoreleasepool { try recognizeRegion(image, window: window, region: region, zoom: zoom) }
            // Diagnostics only: measure raw recall separately from the conservative filter.
            let matches = pageCandidates(2, tokens: tokens, minimumConfidence: 0)
            let filtered = pageCandidates(2, tokens: tokens)
            if filtered.count == 1 {
                precondition(matches.count == 1)
                strict += 1
            }
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            guard matches.count == 1 else { continue }
            let rect = matches[0].rect
            let error = hypot(rect.midX - 1756, rect.midY - 1144)
            if error > 5 { wrong += 1 } else { hits += 1 }
            maxError = max(maxError, error)
        }
        func percentile(_ p: Double) -> Int { Int(times.sorted()[Int(ceil(Double(runs) * p)) - 1].rounded()) }
        print(
            "scale=\(scale) zoom=\(zoom) strict=\(strict) rawHit=\(hits)/\(runs) wrong=\(wrong) maxErrorPt=\(maxError) firstMs=\(Int(times[0])) p50Ms=\(percentile(0.5)) p95Ms=\(percentile(0.95))"
        )
        precondition(wrong == 0)
        if scale == 2 && zoom == 1 { precondition(hits > 0, "Retina fixture never localized") }
    }
}

// AX fixtures use global points, not screenshot coordinates.
func axFixture(_ title: String, _ x: Int, _ y: Int, press: Bool = true) -> [String: Any] {
    var node: [String: Any] = ["title": title, "frame": ["x": x - 1925, "y": y + 23, "width": 10, "height": 14]]
    if press { node["_pressSignature"] = ["title": title] }
    return node
}
func countAX(_ nodes: [[String: Any]], _ text: String = "2", kind: String = "page_number") -> Int {
    previewCandidateCount(nodes, text: text, kind: kind, region: "bottom_right", x: -1920, y: 30, w: 1920, h: 1170)
}
let bar = [axFixture("1", 1726, 1144), axFixture("20条/页", 1630, 1144, press: false)]
precondition(countAX(bar + [axFixture("2", 1756, 1144), axFixture("2", 1756, 900)]) == 1)
precondition(countAX(bar + [axFixture("2", 1756, 1144, press: false)]) == 0)
precondition(countAX(bar + [axFixture("12", 1756, 1144)]) == 0)
let reports = [axFixture("日报", 1450, 1040), axFixture("日报", 1450, 1080)]
precondition(countAX(reports, "日报", kind: "text") == 2)
precondition(countAX(reports, "报", kind: "text") == 0)

let q = NavQuery(["kind": "page_number", "text": "2", "region": "bottom_right"], size: window)!
let origin = CGPoint(x: -1920, y: 30)
let two = axFixture("2", 1756, 1144).merging(["_pressSignature": ["role": "AXButton", "title": "2", "label": ""]]) {
    _, r in r
}
let cell = axFixture("第1行", 1000, 600).merging(["role": "AXCell"]) { _, r in r }
let navNodes = [bar[0].merging(["navSelected": true]) { _, r in r }, bar[1], two, cell]
let index = NavIndex(nodes: navNodes, origin: origin)
precondition(index.selected(q) == "1" && index.ready && index.candidates(q).count == 1)
precondition(index.signature(q, index.candidates(q)[0].rect)?["title"] == "2")
precondition(!NavIndex(nodes: navNodes + [["navBusy": true]], origin: origin).ready)
precondition(!NavIndex(nodes: bar, origin: origin).ready)
let reportQuery = NavQuery(
    ["kind": "text", "text": "日报", "region": [0, 0, 1000, 1000], "context": "甲组"], size: window)!
let reportIndex = NavIndex(nodes: reports + [axFixture("甲组", 1100, 1080)], origin: origin)
precondition(reportIndex.candidates(reportQuery).count == 1)
let store = NavStore()
let frame = NavFrame(
    id: "abc", owner: "run", epoch: 5, pid: 42, wid: 7, frame: CGRect(origin: origin, size: window), image: fixture(2),
    nodes: navNodes, complete: true)
precondition(store.save(frame, version: 0))
let request: [String: Any] = ["navID": "abc", "navOwner": "run", "previewEpoch": 5, "windowId": 7, "pid": 42]
precondition(store.get(request) === frame)
for key in ["navID", "navOwner", "previewEpoch", "windowId", "pid"] {
    var wrong = request
    wrong[key] = "other"
    precondition(store.get(wrong) == nil)
}
precondition(store.active(frame, claim: true) && !store.active(frame, claim: true))
let group = DispatchGroup()
for _ in 0..<8 { NavFrame.vision.async(group: group) { precondition(frame.read(region, zoom: 1) != nil) } }
group.wait()
precondition(frame.reads == 1)
var warm = [Double]()
for _ in 0..<100 {
    let start = ProcessInfo.processInfo.systemUptime
    precondition(q.matches(frame.read(region, zoom: 1)!).count == 1)
    warm.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
}
precondition(frame.reads == 1)
for i in 1...3 { precondition(frame.read(region.offsetBy(dx: CGFloat(i), dy: 0), zoom: 1) != nil) }
precondition(frame.read(region.offsetBy(dx: 4, dy: 0), zoom: 1) == nil && frame.reads == 4)
store.invalidate("other")
precondition(store.active(frame))
store.invalidate("run")
precondition(!store.active(frame) && !store.save(frame, version: 0))
print("cache p95Ms=\(warm.sorted()[94]) concurrentRequests=8 visionRuns=1")
let q3 = NavQuery(["kind":"page_number","text":"3","region":"bottom_right"],size:window)!
let nextNode = axFixture("下一页",1800,1144).merging(["_pressSignature":["title":"下一页","label":"","role":"AXButton"]]) { _,r in r }
let selectedTwo=two.merging(["navSelected":true]) { _,r in r }
let nextIndex=NavIndex(nodes:bar+[selectedTwo,cell,nextNode],origin:origin)
precondition(nextIndex.next(q3)?.text == "下一页")
precondition(NavIndex(nodes:bar+[selectedTwo,cell],origin:origin).next(q3)==nil)
precondition(NavIndex(nodes:navNodes+[nextNode],origin:origin).next(q3)==nil)
precondition(frame.read(region,zoom:1)==nil)
let stopStore=NavStore()
let pending=NavFrame(id:"p",owner:"run",epoch:7,pid:42,wid:7,frame:CGRect(origin:origin,size:window),image:fixture(2),nodes:navNodes,complete:true)
precondition(stopStore.save(pending,version:0))
let started=DispatchSemaphore(value:0), finished=DispatchSemaphore(value:0)
NavFrame.vision.async {
    started.signal()
    _ = pending.read(region,zoom:3)
    finished.signal()
}
started.wait();Thread.sleep(forTimeInterval:0.005)
let cancelling=ProcessInfo.processInfo.systemUptime
stopStore.invalidate("run")
let cancelMs=(ProcessInfo.processInfo.systemUptime-cancelling)*1000
finished.wait();precondition(!stopStore.active(pending,claim:true))
print("invalidationMs=\(cancelMs) lateClaim=false")
// Chrome window furniture may jitter; page content must not.
// Window-local points with origin .zero, so nodes land inside the web area below.
func jitter(_ base: [String: Any], _ y: Int) -> [String: Any] {
    var n = base
    n["frame"] = ["x": 57, "y": y, "width": 16, "height": 16]
    return n
}
func local(_ role: String, _ title: String, _ x: Int, _ y: Int) -> [String: Any] {
    ["role": role, "title": title, "frame": ["x": x, "y": y, "width": 30, "height": 28]]
}
let webArea: [String: Any] = ["role": "AXWebArea", "frame": ["x": 0, "y": 120, "width": 1200, "height": 680]]
let pageContent = [local("AXButton", "1", 980, 740), local("AXButton", "2", 1010, 740), local("AXCell", "第1行", 20, 200)]
let chromeA = [webArea, jitter(["role": "AXButton"], 67)] + pageContent
let chromeB = [webArea, jitter(["role": "AXButton"], 69)] + pageContent
precondition(NavIndex(nodes: chromeA, origin: .zero).fingerprint == NavIndex(nodes: chromeB, origin: .zero).fingerprint)
precondition(NavIndex(nodes: chromeA, origin: .zero).fingerprint != NavIndex(nodes: chromeB + [local("AXCell", "第2行", 20, 240)], origin: .zero).fingerprint)
precondition(NavIndex(nodes: [jitter(["role": "AXButton"], 67)], origin: .zero).fingerprint
    != NavIndex(nodes: [jitter(["role": "AXButton"], 69)], origin: .zero).fingerprint)
print("fingerprint ignores window furniture, tracks page content")

// Policy: allow non-report benign targets, block destructive / financial / confirmation actions.
for safeText in ["业务部门考试分析", "日报表", "设置", "Settings", "Details", "上一页", "PayPal"] {
    let qSafe = NavQuery(["kind": "text", "text": safeText, "region": "bottom_right"], size: window)!
    precondition(isSafeNavQuery(qSafe), "should allow benign target: \(safeText)")
}
for unsafeText in ["删除", "立即支付", "确认", "提交订单", "发送", "取消订单", "Delete", "Submit", "Confirm", "Pay now"] {
    let qUnsafe = NavQuery(["kind": "text", "text": unsafeText, "region": "bottom_right"], size: window)!
    precondition(!isSafeNavQuery(qUnsafe), "should block high-risk target: \(unsafeText)")
}
precondition(isSafeNavQuery(q))

// Valid OCR box bounds checks.
precondition(isValidOcrBox(CGRect(x: 1750, y: 1137, width: 12, height: 14), in: window, isPage: true))
precondition(!isValidOcrBox(CGRect(x: 1750, y: 1137, width: 80, height: 14), in: window, isPage: true))
precondition(!isValidOcrBox(CGRect(x: -5, y: 1137, width: 12, height: 14), in: window, isPage: false))
precondition(isValidOcrBox(CGRect(x: 200, y: 300, width: 240, height: 24), in: window, isPage: false))

// Expanded interactive roles + targetSelected / notBusy.
let menuNode = axFixture("业务部门考试分析", 1450, 1040).merging([
    "role": "AXMenuItem",
    "_pressSignature": ["role": "AXMenuItem", "title": "业务部门考试分析", "label": ""],
    "navSelected": true,
]) { _, r in r }
let menuQuery = NavQuery(["kind": "text", "text": "业务部门考试分析", "region": "window"], size: window)!
let menuIndex = NavIndex(nodes: [menuNode], origin: origin)
precondition(menuIndex.signature(menuQuery, menuIndex.candidates(menuQuery)[0].rect)?["role"] == "AXMenuItem")
precondition(menuIndex.targetSelected(menuQuery) && menuIndex.notBusy && !menuIndex.ready)

// 1x OCR frame resolves page_number via 3x zoom automatically and caches the read.
let ocrFrame1x = NavFrame(
    id: "ocr1x", owner: "run", epoch: 9, pid: 42, wid: 7, frame: CGRect(origin: origin, size: window),
    image: fixture(1), nodes: [], complete: true)
let ocrHit = ocrFrame1x.resolveOcr(q)
precondition(ocrHit.count == 1 && isValidOcrBox(ocrHit[0].rect, in: window, isPage: true))
precondition(hypot(ocrHit[0].rect.midX - 1756, ocrHit[0].rect.midY - 1144) <= 5)
let readsAfterFirst = ocrFrame1x.reads
precondition(ocrFrame1x.resolveOcr(q).count == 1 && ocrFrame1x.reads == readsAfterFirst)

// Local patch match verifies target neighborhood stability & detects local changes.
let imgA = fixture(1)
let imgB = fixture(1)
let targetRect = ocrHit[0].rect
precondition(framesMatch(imgA, imgB) && patchMatches(imgA, imgB, window: window, around: targetRect))
func blankFixture() -> CGImage {
    let ctx = CGContext(
        data: nil, width: 1920, height: 1170, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
    ctx.fill(CGRect(origin: .zero, size: window))
    return ctx.makeImage()!
}
let imgDark = blankFixture()
precondition(!framesMatch(imgA, imgDark) && !patchMatches(imgA, imgDark, window: window, around: targetRect))
print("policy, OCR 1x->3x resolve, and patchMatch checks passed")
