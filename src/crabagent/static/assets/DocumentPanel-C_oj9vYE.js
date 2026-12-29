const __vite__mapDeps=(i,m=__vite__mapDeps,d=(m.f||(m.f=["assets/officecli-UxgxeWu9.js","assets/index-nc5_sDfm.js","assets/vendor-react-D_jXHvLo.js","assets/vendor-ui-DlPjNXVg.js","assets/index-BCRWQq9B.css"])))=>i.map(i=>d[i]);
import{t as g,_ as he}from"./index-nc5_sDfm.js";import{j as t,e as a}from"./vendor-react-D_jXHvLo.js";import{F as ge}from"./FileCollaboration-C2oKtuur.js";import{u as ee,a as u}from"./LoginPage-CZ6Brspp.js";import{ak as se,aR as ce,J as ve,M as be,bY as we,aO as ye,n as Ce,aE as je,b$ as ke,b_ as Se,b9 as de,bM as Ne,bN as Ee,bm as Te,bI as Re,b1 as _e,bp as xe,bw as ze,aB as Le,bG as Ae,a4 as Me,O as Ie,ca as me,a0 as Fe,bs as Pe,ar as De,b0 as qe,aW as Be,aj as We}from"./vendor-ui-DlPjNXVg.js";import{F as oe,G as $e,z as ue,B as pe,y as Oe,H as Ye,l as Xe}from"./DesktopApp-UgOknW4D.js";import"./BackgroundTasks-eOoeEcSG.js";import"./vendor-markdown-ycXhME88.js";import"./monitor-CWici9Iw.js";function He({events:e,className:o}){const{t:m}=ee();return e.length===0?t.jsxs("div",{className:u("flex flex-col items-center justify-center h-full text-[var(--text-tertiary)] text-xs gap-2",o),children:[t.jsx(se,{size:24,opacity:.3}),t.jsx("span",{children:m("document.noDocument")})]}):t.jsx("div",{className:u("space-y-1 p-3",o),children:e.map((f,j)=>t.jsxs("div",{className:u("flex items-start gap-2 px-2 py-1.5 rounded-md text-xs transition-colors",f.status==="running"&&"bg-[var(--accent-bg)]",f.status==="done"&&"text-[var(--text-secondary)]",f.status==="error"&&"bg-[var(--danger-bg)] text-[var(--danger)]"),children:[t.jsx("span",{className:"mt-0.5 shrink-0",children:f.status==="running"?t.jsx(ce,{size:12,className:"animate-spin text-[var(--accent)]"}):f.status==="done"?t.jsx(ve,{size:12,className:"text-[var(--success)]"}):t.jsx(be,{size:12,className:"text-[var(--danger)]"})}),t.jsx("span",{className:"leading-relaxed break-words min-w-0",children:f.message}),t.jsx("span",{className:"ml-auto shrink-0 text-[var(--text-tertiary)] tabular-nums",children:Ve(f.timestamp)})]},`${f.timestamp}-${j}`))})}function Ve(e){const o=new Date(e),m=String(o.getMinutes()).padStart(2,"0"),f=String(o.getSeconds()).padStart(2,"0");return`${m}:${f}`}const Ue=`
<script>
(function() {
  // Column resize state
  var dragCol = null, dragStartX = 0, dragStartPt = 0, dragTh = null;
  // Row resize state
  var dragRow = null, dragStartY = 0, dragStartH = 0, dragRowTh = null;

  function getTable() { return document.querySelector('table'); }

  // ---- Column helpers ----
  function findBorderCol(cx) {
    var hd = document.querySelectorAll('th.col-header');
    for (var i = 0; i < hd.length; i++) {
      var r = hd[i].getBoundingClientRect();
      if (Math.abs(cx - r.right) <= 6) return { th: hd[i], idx: i };
    }
    return null;
  }
  function getColEl(idx) {
    var t = getTable(); if (!t) return null;
    var cols = t.querySelectorAll('colgroup col');
    return cols[idx + 1] || null;
  }
  function parseW(el) {
    if (!el) return 80;
    var m = el.getAttribute('style') && el.getAttribute('style').match(/width:s*([d.]+)s*pt/i);
    return m ? parseFloat(m[1]) : 80;
  }

  // ---- Row helpers ----
  function findBorderRow(cy) {
    var hd = document.querySelectorAll('th.row-header');
    for (var i = 0; i < hd.length; i++) {
      var r = hd[i].getBoundingClientRect();
      if (Math.abs(cy - r.bottom) <= 6) return { th: hd[i], idx: i };
    }
    return null;
  }
  function getRowTr(th) { return th ? th.closest('tr') : null; }
  function parseH(el) {
    if (!el) return 20;
    var m = el.getAttribute('style') && el.getAttribute('style').match(/height:s*([d.]+)s*pt/i);
    if (m) return parseFloat(m[1]);
    var r = el.getBoundingClientRect();
    return Math.round((r.height * 0.75) * 100) / 100;
  }

  // ---- Finish column resize ----
  function finishCol() {
    if (!dragCol || !dragTh) return;
    var p = parseW(dragCol);
    var w = Math.max(1, Math.round((p / 5.251) * 100) / 100);
    var path = dragTh.getAttribute('data-path');
    dragCol = null; dragTh = null;
    document.body.style.cursor = ''; document.body.style.userSelect = '';
    window.parent.postMessage({ type: 'col-resize-active', active: false }, '*');
    if (path && w > 0) window.parent.postMessage({ type: 'col-resize', element: path, props: { width: w } }, '*');
  }

  // ---- Finish row resize ----
  function finishRow() {
    if (!dragRow || !dragRowTh) return;
    var tr = getRowTr(dragRowTh);
    var p = tr ? parseH(tr) : dragStartH;
    var h = Math.max(5, Math.round(p * 100) / 100);
    var path = dragRowTh.getAttribute('data-path');
    dragRow = null; dragRowTh = null;
    document.body.style.cursor = ''; document.body.style.userSelect = '';
    window.parent.postMessage({ type: 'row-resize-active', active: false }, '*');
    if (path && h > 0) window.parent.postMessage({ type: 'row-resize', element: path, props: { height: h } }, '*');
  }

  // ---- Hover cursors ----
  document.addEventListener('mousemove', function(e) {
    if (dragCol || dragRow) return;
    var t = e.target;
    if (t && t.closest('thead')) {
      var bc = findBorderCol(e.clientX);
      document.body.style.cursor = bc ? 'col-resize' : '';
    } else if (t && t.closest('tbody')) {
      var br = findBorderRow(e.clientY);
      document.body.style.cursor = br ? 'row-resize' : '';
    } else {
      document.body.style.cursor = '';
    }
  });

  // ---- Start drag ----
  document.addEventListener('mousedown', function(e) {
    if (e.button !== 0) return;
    var t = e.target;
    if (t && t.closest('thead')) {
      var bc = findBorderCol(e.clientX);
      if (!bc) return;
      e.preventDefault();
      var el = getColEl(bc.idx); if (!el) return;
      dragTh = bc.th; dragCol = el;
      dragStartX = e.clientX; dragStartPt = parseW(el);
      document.body.style.cursor = 'col-resize'; document.body.style.userSelect = 'none';
      window.parent.postMessage({ type: 'col-resize-active', active: true }, '*');
    } else if (t && t.closest('tbody')) {
      var br = findBorderRow(e.clientY);
      if (!br) return;
      e.preventDefault();
      var tr = getRowTr(br.th); if (!tr) return;
      dragRowTh = br.th; dragRow = tr;
      dragStartY = e.clientY; dragStartH = parseH(tr);
      document.body.style.cursor = 'row-resize'; document.body.style.userSelect = 'none';
      window.parent.postMessage({ type: 'row-resize-active', active: true }, '*');
    }
  });

  // ---- Drag update ----
  document.addEventListener('mousemove', function(e) {
    if (dragCol) {
      var newColPt = Math.max(10, dragStartPt + (e.clientX - dragStartX) * 0.75);
      dragCol.style.width = newColPt + 'pt';
      var tbl = getTable();
      if (tbl) {
        var total = 0;
        var cs = tbl.querySelectorAll('colgroup col');
        for (var ci = 0; ci < cs.length; ci++) {
          var sw = cs[ci].getAttribute('style') && cs[ci].getAttribute('style').match(/width:s*([d.]+)s*pt/i);
          total += sw ? parseFloat(sw[1]) : 0;
        }
        tbl.style.width = Math.max(total, 50) + 'pt';
      }
    } else if (dragRow) {
      dragRow.style.height = Math.max(5, dragStartH + (e.clientY - dragStartY) * 0.75) + 'pt';
    }
  });

  // ---- Mouseup inside iframe ----
  document.addEventListener('mouseup', function(e) {
    if (dragCol) finishCol(); else if (dragRow) finishRow();
  });

  // ---- Mouseup outside iframe ----
  window.addEventListener('message', function(e) {
    if (e.data && e.data.type === 'col-resize-finish' && dragCol) finishCol();
    if (e.data && e.data.type === 'row-resize-finish' && dragRow) finishRow();
  });
})();
<\/script>
`,Je=`
<script>
(function() {
  var el = null, oldText = '';
  var el_isCell = false, el_path = '';
  var selectedEl = null;

  // ── Excel 单元格选择 ──
  var selStart = null, selEnd = null;
  var cellMouseDown = false;

  // ★ 覆盖层：保证选区始终显示为完整矩形（挂载到 .table-wrapper 内）
  var overlay = document.createElement('div');
  overlay.id = 'excel-selection-overlay';
  overlay.style.cssText = 'position:absolute;pointer-events:none;z-index:100;border:2px solid #217346;background:rgba(33,115,70,0.08);display:none;';

  // 辅助函数：获取单元格实际占用的行列数
  function getCellSpan(td) {
    var cs = td.getAttribute('colspan');
    var rs = td.getAttribute('rowspan');
    return {
      colspan: cs ? parseInt(cs, 10) : 1,
      rowspan: rs ? parseInt(rs, 10) : 1
    };
  }

  function parseCellPath(path) {
    // path = "/采购计划样表/C6" → split("/") → ["", "采购计划样表", "C6"]
    var parts = path.split('/');
    var cellRef = parts[parts.length - 1];  // "C6"
    if (!cellRef) return null;
    var colMatch = cellRef.match(/^([A-Z]+)([0-9]+)$/);
    if (!colMatch) return null;
    var colLetters = colMatch[1], colIdx = 0;
    for (var i = 0; i < colLetters.length; i++) colIdx = colIdx * 26 + (colLetters.charCodeAt(i) - 64);
    return { col: colLetters, colIdx: colIdx - 1, row: parseInt(colMatch[2], 10) - 1 };
  }
  function colIdxToLetter(idx) {
    var s = '', i = idx + 1;
    while (i > 0) { var r = (i - 1) % 26; s = String.fromCharCode(65 + r) + s; i = Math.floor((i - 1) / 26); }
    return s;
  }
  function formatCellStr(info) { return colIdxToLetter(info.colIdx) + (info.row + 1); }
  function formatRangeStr(a, b) { var s = formatCellStr(a), e = formatCellStr(b); return s === e ? s : s + ':' + e; }
  function clearCellSelection() {
    var cells = document.querySelectorAll('td[data-path]');
    for (var i = 0; i < cells.length; i++) { cells[i].style.backgroundColor = ''; cells[i].style.outline = ''; cells[i].style.outlineOffset = ''; }
    // 清除行背景
    var rows = document.querySelectorAll('tr[data-row]');
    for (var i = 0; i < rows.length; i++) { rows[i].style.backgroundColor = ''; rows[i].style.outline = ''; }
    // 隐藏覆盖层
    var ov = document.getElementById('excel-selection-overlay');
    if (ov) ov.style.display = 'none';
  }
  // ★ 定位覆盖层：计算选区完整矩形的物理位置
  function positionOverlay(minR, maxR, minC, maxC) {
    var ov = document.getElementById('excel-selection-overlay');
    if (!ov) return;
    // 找到选区左上角和右下角的 td 元素
    var topLeft = null, bottomRight = null;
    var all = document.querySelectorAll('td[data-path]');
    for (var i = 0; i < all.length; i++) {
      var info = parseCellPath(all[i].getAttribute('data-path') || '');
      if (!info) continue;
      if (info.row === minR && info.colIdx === minC) topLeft = all[i];
      if (info.row === maxR && info.colIdx === maxC) bottomRight = all[i];
      if (topLeft && bottomRight) break;
    }
    // fallback：如果找不到精确匹配，取范围内任意单元格
    if (!topLeft) {
      for (var i = 0; i < all.length; i++) {
        var info = parseCellPath(all[i].getAttribute('data-path') || '');
        if (info && info.row === minR) { topLeft = all[i]; break; }
      }
    }
    if (!bottomRight) {
      for (var i = 0; i < all.length; i++) {
        var info = parseCellPath(all[i].getAttribute('data-path') || '');
        if (info && info.row === maxR) { bottomRight = all[i]; break; }
      }
    }
    if (!topLeft || !bottomRight) { ov.style.display = 'none'; return; }
    // 把覆盖层挂在 .table-wrapper 内部，position:absolute 自然相对于 wrapper 定位
    var wrapper = document.querySelector('.table-wrapper') || document.body;
    if (ov.parentNode !== wrapper) wrapper.appendChild(ov);
    var wr = wrapper.getBoundingClientRect();
    var r1 = topLeft.getBoundingClientRect();
    var r2 = bottomRight.getBoundingClientRect();
    ov.style.display = 'block';
    ov.style.left = (r1.left - wr.left) + 'px';
    ov.style.top = (r1.top - wr.top) + 'px';
    ov.style.width = (r2.right - r1.left) + 'px';
    ov.style.height = (r2.bottom - r1.top) + 'px';
  }

  function highlightRange(a, b) {
    clearCellSelection();
    // ★ 使用物理范围（考虑 colspan/rowspan）计算矩形
    var minR = Math.min(a.row, b.row);
    var maxR = Math.max(a.bottomRow !== undefined ? a.bottomRow : a.row, b.bottomRow !== undefined ? b.bottomRow : b.row);
    var minC = Math.min(a.colIdx, b.colIdx);
    var maxC = Math.max(a.rightCol !== undefined ? a.rightCol : a.colIdx, b.rightCol !== undefined ? b.rightCol : b.colIdx);

    // ★ 关键修复：扩展范围以覆盖选区内所有合并单元格的完整行列
    // 例如 A6(rowspan=2) 在选区内时，选区要自动扩展到第7行
    var changed = true;
    while (changed) {
      changed = false;
      var all = document.querySelectorAll('td[data-path]');
      for (var i = 0; i < all.length; i++) {
        var info = parseCellPath(all[i].getAttribute('data-path') || '');
        if (!info) continue;
        if (info.row >= minR && info.row <= maxR && info.colIdx >= minC && info.colIdx <= maxC) {
          var span = getCellSpan(all[i]);
          var cellBottom = info.row + span.rowspan - 1;
          var cellRight = info.colIdx + span.colspan - 1;
          if (cellBottom > maxR) { maxR = cellBottom; changed = true; }
          if (cellRight > maxC) { maxC = cellRight; changed = true; }
        }
      }
    }

    // 整行高亮：覆盖选中行整个宽度（即使某些列没有 td）
    var rows = document.querySelectorAll('tr[data-row]');
    for (var i = 0; i < rows.length; i++) {
      var rowAttr = rows[i].getAttribute('data-row') || '';
      var parts = rowAttr.split('-');
      var dataRow = parseInt(parts[parts.length - 1], 10) - 1;
      if (!isNaN(dataRow) && dataRow >= minR && dataRow <= maxR) {
        rows[i].style.backgroundColor = 'rgba(33,115,70,0.06)';
      }
    }
    // 单元格高亮：给选中的具体单元格加边框（使用扩展后的范围）
    var all = document.querySelectorAll('td[data-path]');
    for (var i = 0; i < all.length; i++) {
      var info = parseCellPath(all[i].getAttribute('data-path') || '');
      if (!info) continue;
      if (info.row >= minR && info.row <= maxR && info.colIdx >= minC && info.colIdx <= maxC) {
        all[i].style.backgroundColor = 'rgba(33,115,70,0.12)';
        all[i].style.outline = '2px solid #217346';
        all[i].style.outlineOffset = '-1px';
      }
    }
    // ★ 覆盖层：保证选区始终显示为完整矩形
    positionOverlay(minR, maxR, minC, maxC);
    return formatRangeStr({ colIdx: minC, row: minR }, { colIdx: maxC, row: maxR });
  }

  // Walk up to a meaningful block-level container
  function findBlock(target) {
    var blockTags = ['DIV','P','LI','H1','H2','H3','H4','H5','H6','TD','TH','BLOCKQUOTE','PRE','SPAN'];
    var t = target;
    while (t && t.parentNode && t.parentNode !== document.body) {
      if (blockTags.indexOf(t.tagName) >= 0 && t.textContent.trim()) break;
      t = t.parentNode;
    }
    if (t === document.body || !t.textContent.trim()) {
      t = target;
      while (t && t.parentNode && !t.textContent.trim() && blockTags.indexOf(t.tagName) < 0) {
        t = t.parentNode;
      }
    }
    return (t && t !== document.body) ? t : null;
  }

  // Send element info to parent (activates the formatting toolbar)
  function notifySelected(t) {
    if (!t) return;
    selectedEl = t;
    var cs = window.getComputedStyle(t);
    var dataPath = t.getAttribute('data-path') || '';
    var text = (t.innerText || t.textContent || '').trim().substring(0, 2000);
    window.parent.postMessage({
      type: 'edit-element-selected',
      tagName: t.tagName,
      path: dataPath,
      text: text,
      style: {
        fontWeight: cs.fontWeight,
        fontStyle: cs.fontStyle,
        textDecoration: cs.textDecoration,
        fontSize: cs.fontSize,
        color: cs.color,
      }
    }, '*');
  }

  // mouseup → check if user selected text
  document.addEventListener('mouseup', function(e) {
    if (el) return;
    var wasCellDrag = cellMouseDown;
    cellMouseDown = false;
    setTimeout(function() {
      var sel = window.getSelection();
      var selText = sel ? sel.toString().trim() : '';
      if (wasCellDrag) return;
      if (selText && selectedEl && selText !== (selectedEl.innerText || '').trim()) {
        notifySelectedFromText(selText);
      } else if (selText) {
        var t = sel.anchorNode ? (sel.anchorNode.parentElement || sel.anchorNode.parentNode) : null;
        var block = t ? findBlock(t) : null;
        if (block) notifySelected(block);
        else notifySelectedFromText(selText);
      } else {
        if (selectedEl && !selStart) {
          selectedEl = null;
          window.parent.postMessage({ type: 'edit-element-deselected' }, '*');
        }
      }
    }, 10);
  });

  // selectionchange
  document.addEventListener('selectionchange', function() {
    if (el) return;
    if (selStart) return; // 单元格选择模式不反选
    var sel = window.getSelection();
    var selText = sel ? sel.toString().trim() : '';
    if (!selText && selectedEl) {
      selectedEl = null;
      window.parent.postMessage({ type: 'edit-element-deselected' }, '*');
    }
  });

  function notifySelectedFromText(text) {
    selectedEl = null;
    window.parent.postMessage({
      type: 'edit-element-selected',
      tagName: 'TEXT', path: '',
      text: text.substring(0, 2000),
      style: { fontWeight: '400', fontStyle: 'normal', textDecoration: 'none', fontSize: '14px', color: '#000000' }
    }, '*');
  }

  // ── 单元格选择（支持合并单元格） ──
  // 辅助函数：从 td 构建包含物理范围的位置对象
  function makeCellPos(td) {
    var info = parseCellPath(td.getAttribute('data-path') || '');
    if (!info) return null;
    var span = getCellSpan(td);
    return {
      colIdx: info.colIdx,
      row: info.row,
      rightCol: info.colIdx + span.colspan - 1,
      bottomRow: info.row + span.rowspan - 1
    };
  }

  document.addEventListener('mousedown', function(e) {
    if (el) return;
    var td = e.target.closest ? e.target.closest('td[data-path]') : null;
    if (!td) return;
    notifySelected(td);
    cellMouseDown = true;
    var pos = makeCellPos(td);
    if (!pos) return;
    selStart = pos; selEnd = JSON.parse(JSON.stringify(pos));
    var range = highlightRange(selStart, selEnd);
    var sheetName = (td.getAttribute('data-path') || '').split('/')[1] || '';
    window.parent.postMessage({ type: 'cell-range-select', range: range, sheet: sheetName }, '*');
  });

  document.addEventListener('mousemove', function(e) {
    if (!cellMouseDown || !selStart || el) return;
    var td = e.target.closest ? e.target.closest('td[data-path]') : null;
    if (!td) return;
    var pos = makeCellPos(td);
    if (!pos) return;
    selEnd = pos;
    var range = highlightRange(selStart, selEnd);
    var sheetName = (td.getAttribute('data-path') || '').split('/')[1] || '';
    window.parent.postMessage({ type: 'cell-range-select', range: range, sheet: sheetName }, '*');
  });

  document.addEventListener('selectstart', function(e) {
    if (cellMouseDown) e.preventDefault();
  });

  // 点击非 td 区域清除选区
  document.addEventListener('mousedown', function(e) {
    if (el) return;
    var td = e.target.closest ? e.target.closest('td[data-path]') : null;
    if (!td && selStart) {
      selStart = null; selEnd = null;
      clearCellSelection();
      window.parent.postMessage({ type: 'cell-range-select', range: null }, '*');
    }
  });

  // ── 双击编辑（支持 Excel 单元格） ──
  document.addEventListener('dblclick', function(e) {
    var t = e.target;
    if (!t || t.tagName === 'BODY' || t.tagName === 'HTML' || t.tagName === 'SCRIPT' || t.tagName === 'STYLE') return;

    // Excel 单元格直接编辑（通过 data-path 精确定位）
    var td = t.closest ? t.closest('td[data-path]') : null;
    if (td) {
      var cellPath = td.getAttribute('data-path') || '';
      var cellText = (td.innerText || td.textContent || '').trim();
      td.contentEditable = 'true'; td.focus();
      try { var r = document.createRange(); r.selectNodeContents(td); var s = window.getSelection(); s.removeAllRanges(); s.addRange(r); } catch(_) {}
      el = td; el_isCell = true; el_path = cellPath; oldText = cellText;
      notifySelected(td);
      window.parent.postMessage({ type: 'quick-edit-active', active: true }, '*');
      e.preventDefault();
      return;
    }

    // 普通元素编辑
    var block = findBlock(t);
    if (!block) return;
    var txt = (block.innerText || block.textContent).trim();
    if (!txt) return;
    block.contentEditable = 'true'; block.focus();
    try { var r = document.createRange(); r.selectNodeContents(block); var s = window.getSelection(); s.removeAllRanges(); s.addRange(r); } catch(_) {}
    el = block; el_isCell = false; el_path = ''; oldText = txt;
    notifySelected(block);
    window.parent.postMessage({ type: 'quick-edit-active', active: true }, '*');
  });

  // Escape to cancel
  document.addEventListener('keydown', function(e) {
    if (e.key === 'Escape' && el) { e.preventDefault(); cancel(); }
  });

  // Click inside iframe but outside editing element → save
  document.addEventListener('mousedown', function(e) {
    if (!el) return;
    if (el === e.target || el.contains(e.target)) return;
    finish();
  }, true);

  // Listen for parent messages
  window.addEventListener('message', function(e) {
    if (e.data?.type === 'quick-edit-finish' && el) finish();
    if (e.data?.type === 'apply-style' && selectedEl) {
      var props = e.data.props;
      for (var k in props) {
        if (k === 'bold') selectedEl.style.fontWeight = props[k] ? 'bold' : 'normal';
        else if (k === 'italic') selectedEl.style.fontStyle = props[k] ? 'italic' : 'normal';
        else if (k === 'underline') selectedEl.style.textDecoration = props[k] ? 'underline' : 'none';
        else if (k === 'size') selectedEl.style.fontSize = props[k] + 'pt';
        else if (k === 'color') selectedEl.style.color = props[k];
      }
      notifySelected(selectedEl);
    }
  });

  function finish() {
    if (!el) return;
    var n = (el.innerText || el.textContent).trim();
    el.contentEditable = 'false';
    if (el_isCell && el_path) {
      // Excel 单元格：用 data-path 精确定位
      if (n !== oldText) window.parent.postMessage({ type: 'cell-edit', path: el_path, new_text: n }, '*');
    } else {
      if (n && n !== oldText) window.parent.postMessage({ type: 'quick-edit', old_text: oldText, new_text: n }, '*');
    }
    el = null; oldText = ''; el_isCell = false; el_path = '';
    window.parent.postMessage({ type: 'quick-edit-active', active: false }, '*');
  }

  function cancel() {
    if (!el) return;
    el.innerText = oldText;
    el.contentEditable = 'false';
    el = null; oldText = ''; el_isCell = false; el_path = '';
    window.parent.postMessage({ type: 'quick-edit-active', active: false }, '*');
  }
})();
<\/script>
`;function Ke({html:e,loading:o,error:m,className:f,onQuickEdit:j,onStyleEdit:b,onOutlineChange:d,onOutlineActive:O,onEditElement:k,onCellEdit:N,onCellRangeSelect:A}){const{t:M}=ee(),E=a.useRef(null),w=a.useRef(j),C=a.useRef(b),q=a.useRef(d),B=a.useRef(O),R=a.useRef(k),W=a.useRef(N),v=a.useRef(A),[Y,X]=a.useState(!1),[te,I]=a.useState(!1),U=a.useRef(!1),F=a.useRef(0),J=a.useRef(null);a.useRef(null),w.current=j,C.current=b,q.current=d,B.current=O,R.current=k,W.current=N,v.current=A,a.useEffect(()=>{const x=p=>{var y,_,z,T,Q,re,ae,Z,n;const i=p.data;i&&(i.type==="quick-edit"&&i.old_text&&i.new_text?(y=w.current)==null||y.call(w,i.old_text,i.new_text):i.type==="quick-edit-active"?X(!!i.active):i.type==="col-resize"&&i.element&&i.props?(I(!0),(_=C.current)==null||_.call(C,i.element,i.props),setTimeout(()=>I(!1),800)):i.type==="row-resize"&&i.element&&i.props?(I(!0),(z=C.current)==null||z.call(C,i.element,i.props),setTimeout(()=>I(!1),800)):i.type==="col-resize-active"||i.type==="row-resize-active"?(U.current=!!i.active,i.active?(document.body.style.cursor=i.type==="row-resize-active"?"row-resize":"col-resize",document.body.style.userSelect="none"):(document.body.style.cursor="",document.body.style.userSelect="")):i.type==="doc-outline"&&i.items?(T=q.current)==null||T.call(q,i.items):i.type==="doc-outline-active"?(Q=B.current)==null||Q.call(B,i.index):i.type==="edit-element-selected"?(re=R.current)==null||re.call(R,{tagName:i.tagName,path:i.path,text:i.text||"",style:i.style}):i.type==="edit-element-deselected"?(ae=R.current)==null||ae.call(R,null):i.type==="cell-edit"&&i.path&&i.new_text!==void 0?(Z=W.current)==null||Z.call(W,i.path,i.new_text):i.type==="cell-range-select"?(n=v.current)==null||n.call(v,i.range||null,i.sheet):i.type==="doc-scroll-position"&&(F.current=i.scrollTop))};return window.addEventListener("message",x),()=>window.removeEventListener("message",x)},[]),a.useEffect(()=>{const x=p=>{var _,z;if(!U.current)return;const i=E.current;if(!i)return;const y=i.getBoundingClientRect();(p.clientX<y.left||p.clientX>y.right||p.clientY<y.top||p.clientY>y.bottom)&&((_=i.contentWindow)==null||_.postMessage({type:"col-resize-finish"},"*"),(z=i.contentWindow)==null||z.postMessage({type:"row-resize-finish"},"*"))};return window.addEventListener("mouseup",x),()=>window.removeEventListener("mouseup",x)},[]),a.useEffect(()=>{if(!Y)return;const x=p=>{var T;const i=E.current;if(!i)return;const y=i.getBoundingClientRect(),_=p.clientX,z=p.clientY;(_<y.left||_>y.right||z<y.top||z>y.bottom)&&((T=i.contentWindow)==null||T.postMessage({type:"quick-edit-finish"},"*"))};return window.addEventListener("mousedown",x,!0),()=>window.removeEventListener("mousedown",x,!0)},[Y]),a.useEffect(()=>{if(J.current!==null&&J.current!==e){const x=E.current;try{const p=x==null?void 0:x.contentWindow;p&&(F.current=p.scrollY||0)}catch{}}J.current=e},[e]);const K=a.useCallback(()=>{const x=E.current;try{const p=x==null?void 0:x.contentWindow;p&&F.current>0&&p.scrollTo(0,F.current)}catch{}},[]);if(o&&!m)return t.jsxs("div",{className:u("flex flex-col items-center justify-center h-full gap-3",f),children:[t.jsx(ce,{size:24,className:"animate-spin text-[var(--text-tertiary)]"}),t.jsx("span",{className:"text-xs text-[var(--text-tertiary)]",children:M("document.loadingPreview")})]});if(o&&m)return t.jsxs("div",{className:u("flex flex-col items-center justify-center h-full gap-3 p-6",f),children:[t.jsx(ce,{size:24,className:"animate-spin text-[var(--accent)]"}),t.jsx("span",{className:"text-xs text-[var(--accent)] text-center whitespace-pre-line",children:m})]});if(m)return t.jsxs("div",{className:u("flex flex-col items-center justify-center h-full gap-3 p-6",f),children:[t.jsx(we,{size:24,className:"text-[var(--danger)]"}),t.jsx("span",{className:"text-xs text-[var(--danger)] text-center",children:m})]});if(!e)return t.jsxs("div",{className:u("flex flex-col items-center justify-center h-full gap-3",f),children:[t.jsx(se,{size:28,className:"text-[var(--text-tertiary)]",opacity:.4}),t.jsx("span",{className:"text-xs text-[var(--text-tertiary)]",children:M("document.previewFailed")})]});const H=`${Ue}
${Je}

<script>
(function() {
  function extractOutline() {
    var headings = document.querySelectorAll('h1, h2, h3, h4, h5, h6');
    var items = [];
    headings.forEach(function(h, i) {
      h.setAttribute('data-outline-idx', i);
      items.push({
        level: parseInt(h.tagName[1]),
        text: h.textContent.trim().substring(0, 80),
        index: i
      });
    });
    window.parent.postMessage({ type: 'doc-outline', items: items }, '*');
  }

  setTimeout(extractOutline, 200);

  var outlineTimer = null;
  var observer = new MutationObserver(function() {
    if (outlineTimer) clearTimeout(outlineTimer);
    outlineTimer = setTimeout(extractOutline, 300);
  });
  observer.observe(document.body, { childList: true, subtree: true });

  // Scroll tracking — update active heading + report scroll position to parent
  var scrollTimer = null;
  window.addEventListener('scroll', function() {
    // Report scroll position immediately (low cost)
    window.parent.postMessage({ type: 'doc-scroll-position', scrollTop: window.scrollY }, '*');
    if (scrollTimer) return;
    scrollTimer = setTimeout(function() {
      scrollTimer = null;
      var headings = document.querySelectorAll('[data-outline-idx]');
      var activeIdx = 0;
      headings.forEach(function(h) {
        var rect = h.getBoundingClientRect();
        if (rect.top < 80) {
          activeIdx = parseInt(h.getAttribute('data-outline-idx'));
        }
      });
      window.parent.postMessage({ type: 'doc-outline-active', index: activeIdx }, '*');
    }, 100);
  });

  // Listen for scroll requests from parent
  window.addEventListener('message', function(e) {
    if (e.data && e.data.type === 'doc-outline-scroll') {
      var el = document.querySelector('[data-outline-idx="' + e.data.index + '"]');
      if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
  });

  // Listen for highlight requests from parent
  window.addEventListener('message', function(e) {
    if (e.data && e.data.type === 'highlight-element') {
      var target = null;
      // Try data-path first
      if (e.data.path) {
        target = document.querySelector('[data-path="' + e.data.path + '"]');
      }
      // Fallback: try text matching
      if (!target && e.data.text) {
        var candidates = document.querySelectorAll('p, td, h1, h2, h3, h4, span, div');
        for (var i = 0; i < candidates.length; i++) {
          if (candidates[i].textContent.includes(e.data.text)) {
            target = candidates[i];
            break;
          }
        }
      }
      if (!target) return;
      target.scrollIntoView({ behavior: 'smooth', block: 'center' });
      var orig = target.style.backgroundColor;
      var origTransition = target.style.transition;
      target.style.transition = 'background-color 0.3s';
      target.style.backgroundColor = 'rgba(255, 230, 0, 0.35)';
      setTimeout(function() {
        target.style.backgroundColor = orig;
        setTimeout(function() { target.style.transition = origTransition; }, 500);
      }, 2500);
    }
  });
})();
<\/script>
`,$=e.includes("</body>")?e.replace("</body>",`${H}
</body>`):e+H;return t.jsxs("div",{className:u("relative h-full",f),children:[Y&&t.jsx("div",{className:"absolute top-2 right-2 z-40 px-2 py-1 rounded-lg text-[10px] bg-blue-500 text-white shadow-md",children:"Editing... (click outside to save)"}),te&&t.jsx("div",{className:"absolute top-2 left-2 z-40 px-2 py-1 rounded-lg text-[10px] bg-green-600 text-white shadow-md",children:"Resizing..."}),t.jsx("iframe",{ref:E,srcDoc:$,title:"Document Preview",className:"w-full h-full border-0",sandbox:"allow-scripts allow-same-origin",style:{background:"#fff"},onLoad:K})]})}function Qe({items:e,activeIndex:o,onSelect:m,className:f}){const{t:j}=ee();return e.length===0?null:t.jsxs("div",{className:u("w-[200px] shrink-0 border-r border-[var(--border)] flex flex-col bg-[var(--bg-secondary)] overflow-hidden",f),children:[t.jsxs("div",{className:"px-3 py-2 text-xs font-semibold text-[var(--text-tertiary)] flex items-center gap-1.5 border-b border-[var(--border)] shrink-0",children:[t.jsx(ye,{size:12}),j("document.outline")]}),t.jsx("div",{className:"flex-1 overflow-y-auto py-1",children:e.map(b=>t.jsx("button",{onClick:()=>m(b.index),className:u("w-full text-left px-3 py-1 text-[11px] leading-relaxed transition-colors truncate","hover:bg-[var(--bg-tertiary)]",o===b.index?"text-[var(--brand)] bg-[var(--brand-bg)] border-l-2 border-[var(--brand)]":"text-[var(--text-secondary)]"),style:{paddingLeft:`${12+(b.level-1)*12}px`},title:b.text,children:b.text},b.index))})]})}const Ze=[10,12,14,16,18,20,24,28,32,40,48];function Ge({active:e,style:o,onStyleChange:m,onAIEdit:f,className:j,fileType:b,onTableOp:d,onThemeEdit:O,onStructureOp:k}){const{t:N}=ee(),[A,M]=a.useState(!1),[E,w]=a.useState(!1),C=a.useRef(null),q=a.useRef(null),B=a.useRef(null),R=a.useRef(null);a.useEffect(()=>{if(!A&&!E)return;const n=P=>{const ne=P.target,V=ie=>{var l;return(l=ie.current)==null?void 0:l.contains(ne)};!V(C)&&!V(B)&&!V(q)&&!V(R)&&(M(!1),w(!1))};return document.addEventListener("pointerdown",n,!0),()=>document.removeEventListener("pointerdown",n,!0)},[A,E]);const[W,v]=a.useState(!1),[Y,X]=a.useState(""),[te,I]=a.useState(!1),[U,F]=a.useState(""),J=()=>{const n=Y.trim();n&&(f(n),X(""),v(!1))},K=()=>{const n=U.trim();if(!n)return;const P=n.startsWith("=")?n.slice(1):n;d==null||d({operation:"set_formula",params:{cell:"A1",formula:P}}),F(""),I(!1)},c=u("w-7 h-7 flex items-center justify-center rounded transition-colors",e?"text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)]":"text-[var(--text-tertiary)] opacity-40 cursor-not-allowed"),H=b==="xlsx",$=b==="pptx",[x,p]=a.useState(!1),i=a.useRef(null),y=a.useRef(null),[_,z]=a.useState({accent1:"4472C4",accent2:"ED7D31",accent3:"A5A5A5",accent4:"FFC000",accent5:"5B9BD5",accent6:"70AD47",dk1:"000000",lt1:"FFFFFF",dk2:"44546A",lt2:"E7E6E6",hyperlink:"0563C1",followedhyperlink:"954F72"}),[T,Q]=a.useState({headingFont:"Calibri Light",bodyFont:"Calibri"}),[re,ae]=a.useState(!1),Z=["Calibri","Calibri Light","Arial","Times New Roman","Segoe UI","微软雅黑","宋体","Noto Sans CJK","Montserrat","Open Sans"];return t.jsxs("div",{className:u("flex items-center gap-0.5 px-2 py-1 border-b border-[var(--border)] bg-[var(--bg-secondary)]",j),children:[t.jsx("button",{disabled:!e,onClick:()=>e&&m({bold:!(o!=null&&o.bold)}),className:u(c,(o==null?void 0:o.bold)&&e&&"bg-[var(--brand-bg)] text-[var(--brand)]"),title:N("document.bold"),children:t.jsx(Ce,{size:14})}),t.jsx("button",{disabled:!e,onClick:()=>e&&m({italic:!(o!=null&&o.italic)}),className:u(c,(o==null?void 0:o.italic)&&e&&"bg-[var(--brand-bg)] text-[var(--brand)]"),title:N("document.italic"),children:t.jsx(je,{size:14})}),t.jsx("button",{disabled:!e,onClick:()=>e&&m({underline:!(o!=null&&o.underline)}),className:u(c,(o==null?void 0:o.underline)&&e&&"bg-[var(--brand-bg)] text-[var(--brand)]"),title:N("document.underline"),children:t.jsx(ke,{size:14})}),t.jsx("div",{className:"w-px h-5 bg-[var(--border)] mx-1"}),t.jsxs("div",{className:"relative",ref:C,children:[t.jsxs("button",{disabled:!e,onClick:()=>e&&M(n=>!n),className:u(c,"gap-1 w-auto px-1.5"),title:N("document.fontSize"),children:[t.jsx(Se,{size:13}),t.jsx("span",{className:"text-[10px]",children:o!=null&&o.fontSize?Math.round(parseFloat(o.fontSize)):"—"})]}),A&&e&&t.jsx(oe,{open:A&&e,anchorRef:C,menuRef:B,placement:"bottom-start",gap:4,className:"bg-[var(--bg-elevated)] border border-[var(--border)] rounded-lg shadow-[var(--shadow-lg)] py-1 max-h-48 overflow-y-auto",children:Ze.map(n=>t.jsxs("button",{onClick:()=>{m({size:n}),M(!1)},className:"w-full text-left px-3 py-1 text-[11px] text-[var(--text-secondary)] hover:bg-[var(--bg-tertiary)] hover:text-[var(--text-primary)]",children:[n,"pt"]},n))})]}),t.jsxs("div",{className:"relative",ref:q,children:[t.jsx("button",{disabled:!e,onClick:()=>e&&w(n=>!n),className:u(c),title:N("document.color"),children:t.jsx(de,{size:14})}),E&&e&&t.jsx(oe,{open:E&&e,anchorRef:q,menuRef:R,placement:"bottom-start",gap:4,className:"bg-[var(--bg-elevated)] border border-[var(--border)] rounded-lg shadow-[var(--shadow-lg)] p-2",children:t.jsx("div",{className:"grid grid-cols-6 gap-1",children:["#000000","#e03131","#2f9e44","#1971c2","#f08c00","#9c36b5","#495057","#fa5252","#40c057","#228be6","#fab005","#ae3ec9"].map(n=>t.jsx("button",{onClick:()=>{m({color:n}),w(!1)},className:"w-5 h-5 rounded border border-[var(--border-strong)] hover:scale-110 transition-transform",style:{backgroundColor:n}},n))})})]}),H&&d&&t.jsxs(t.Fragment,{children:[t.jsx("div",{className:"w-px h-5 bg-[var(--border)] mx-1"}),t.jsx("button",{onClick:()=>d({operation:"merge_cells",params:{range:"A1:B1"}}),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"合并单元格",children:t.jsx(Ne,{size:14})}),t.jsx("button",{onClick:()=>d({operation:"unmerge_cells",params:{range:"A1:B1"}}),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"取消合并",children:t.jsx(Ee,{size:14})}),t.jsx("button",{onClick:()=>d({operation:"insert_row",params:{after_row:1}}),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"插入行",children:t.jsx(Te,{size:14})}),t.jsxs("div",{className:"relative flex items-center",children:[te&&t.jsx("input",{type:"text",value:U,onChange:n=>F(n.target.value),onKeyDown:n=>{n.key==="Enter"&&K(),n.key==="Escape"&&(I(!1),F(""))},placeholder:"如 SUM(A1:A10)",autoFocus:!0,className:"w-32 h-7 px-2 text-[11px] rounded bg-[var(--bg-tertiary)] border border-[var(--brand)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none mr-1"}),t.jsx("button",{onClick:()=>I(n=>!n),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"设置公式",children:t.jsx(Re,{size:14})})]}),t.jsx("button",{onClick:()=>d({operation:"delete_row",params:{row:1}}),className:u(c,"hover:bg-red-500/10 hover:text-red-500"),title:"删除行",children:t.jsx(_e,{size:13})})]}),$&&O&&t.jsxs(t.Fragment,{children:[t.jsx("div",{className:"w-px h-5 bg-[var(--border)] mx-1"}),t.jsx("button",{onClick:()=>k==null?void 0:k({label:"新增标题页",operations:[{command:"add",parent:"/",type:"slide",props:{layout:"Title Slide",title:"New Slide",text:"Subtitle"}}]}),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"新增标题页",children:t.jsx(xe,{size:14})}),t.jsx("button",{onClick:()=>k==null?void 0:k({label:"新增内容占位符",operations:[{command:"add",parent:"/slide[1]",type:"placeholder",props:{phType:"body",text:"Content"}}]}),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"新增内容占位符",children:t.jsx(ze,{size:14})}),t.jsx("button",{onClick:()=>k==null?void 0:k({label:"新增图片占位框",operations:[{command:"add",parent:"/slide[1]",type:"image",props:{x:80,y:120,width:320,height:180}}]}),className:u(c,"hover:bg-[var(--bg-tertiary)]"),title:"新增图片占位框",children:t.jsx(Le,{size:14})}),t.jsxs("div",{className:"relative",ref:i,children:[t.jsxs("button",{onClick:()=>p(n=>!n),className:u(c,"gap-1 w-auto px-1.5 hover:bg-[var(--bg-tertiary)]"),title:"主题配色",children:[t.jsx(de,{size:13}),t.jsx("span",{className:"text-[10px]",children:"主题"})]}),x&&t.jsx(oe,{open:x,anchorRef:i,menuRef:y,placement:"bottom-start",gap:4,className:"bg-[var(--bg-elevated)] border border-[var(--border)] rounded-lg shadow-[var(--shadow-lg)] w-72",children:t.jsxs("div",{className:"p-3",onClick:n=>n.stopPropagation(),children:[t.jsx("div",{className:"text-xs font-semibold text-[var(--text-primary)] mb-2",children:"主题配色"}),t.jsx("div",{className:"grid grid-cols-6 gap-1.5 mb-3",children:Object.entries(_).map(([n,P])=>t.jsxs("div",{className:"flex flex-col items-center gap-0.5",children:[t.jsx("input",{type:"color",value:"#"+P,onChange:ne=>{const V=ne.target.value.replace("#","");z(le=>({...le,[n]:V}))},className:"w-7 h-7 p-0 border border-[var(--border)] rounded cursor-pointer",title:n}),t.jsx("span",{className:"text-[8px] text-[var(--text-tertiary)] truncate max-w-full",children:n})]},n))}),t.jsx("div",{className:"text-xs font-semibold text-[var(--text-primary)] mb-1",children:"字体"}),t.jsxs("div",{className:"flex flex-col gap-1.5 mb-3",children:[t.jsx("select",{value:T.headingFont,onChange:n=>Q(P=>({...P,headingFont:n.target.value})),className:"text-[11px] px-2 py-1 rounded bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)]",children:t.jsx("optgroup",{label:"标题字体",children:Z.map(n=>t.jsx("option",{value:n,children:n},n))})}),t.jsx("select",{value:T.bodyFont,onChange:n=>Q(P=>({...P,bodyFont:n.target.value})),className:"text-[11px] px-2 py-1 rounded bg-[var(--bg-tertiary)] border border-[var(--border)] text-[var(--text-primary)]",children:t.jsx("optgroup",{label:"正文字体",children:Z.map(n=>t.jsx("option",{value:n,children:n},n))})})]}),t.jsxs("div",{className:"flex gap-2 justify-end",children:[t.jsx("button",{onClick:()=>p(!1),className:"px-2 py-1 text-[10px] rounded text-[var(--text-tertiary)] hover:bg-[var(--bg-tertiary)]",children:"取消"}),t.jsx("button",{onClick:()=>{O({..._,...T}),p(!1)},className:"px-3 py-1 text-[10px] rounded bg-[var(--accent)] text-white hover:opacity-90",children:"应用主题"})]})]})})]})]}),t.jsx("div",{className:"flex-1"}),t.jsxs("div",{className:"relative flex items-center",children:[W&&t.jsx("input",{type:"text",value:Y,onChange:n=>X(n.target.value),onKeyDown:n=>{n.key==="Enter"&&J(),n.key==="Escape"&&(v(!1),X(""))},placeholder:N("document.aiEditPlaceholder"),autoFocus:!0,className:"w-40 h-7 px-2 text-[11px] rounded bg-[var(--bg-tertiary)] border border-[var(--brand)] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] focus:outline-none mr-1"}),t.jsxs("button",{onClick:()=>e&&v(n=>!n),disabled:!e,className:u("flex items-center gap-1 h-7 px-2 rounded text-[11px] transition-colors",e?"text-[var(--brand)] hover:bg-[var(--brand-bg)]":"text-[var(--text-tertiary)] opacity-40 cursor-not-allowed"),title:N("document.aiEditThis"),children:[t.jsx(Ae,{size:12}),N("document.aiEditThis")]})]})]})}function dt({doc:e,sessionId:o,collaborationEnabled:m,collaborationBranch:f,onClose:j,onDownload:b,onRefreshPreview:d,maximized:O,onToggleMaximize:k,className:N,workMode:A,pendingHighlight:M,onAIEdit:E}){var ie;const{t:w}=ee(),[C,q]=a.useState("preview"),[B,R]=a.useState(!1),[W,v]=a.useState(null),[Y,X]=a.useState([]),[te,I]=a.useState(0),[U,F]=a.useState(!1),[J,K]=a.useState(),c=a.useRef(e==null?void 0:e.version);a.useEffect(()=>{c.current=e==null?void 0:e.version},[e==null?void 0:e.filePath,e==null?void 0:e.version]);const H=a.useRef(!!(e!=null&&e.busy));H.current=!!(e!=null&&e.busy),a.useEffect(()=>{if(!(e!=null&&e.filePath))return;let l=!0,r="";const s=async()=>{if(!c.current||H.current||document.visibilityState==="hidden")return;const D=c.current;try{const h=await Xe(e.filePath,e.workspace||"");l&&!H.current&&D===c.current&&h!==D&&r!==h&&(r=h,g.warning("文档已被其他程序修改",{description:"请刷新预览后再编辑；此提醒不能阻止外部写入。"}))}catch{}},S=window.setInterval(s,5e3);return window.addEventListener("focus",s),()=>{l=!1,window.clearInterval(S),window.removeEventListener("focus",s)}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace]);const $=a.useRef(null),x=a.useRef(null),[p,i]=a.useState(null),[y,_]=a.useState("Sheet1"),[z,T]=a.useState(""),Q=a.useCallback(async(l,r)=>{if(e!=null&&e.filePath){if(!c.current){g.error("请先刷新文档预览，再进行文字编辑");return}R(!0);try{const s=await $e({path:e.filePath,old_text:l,new_text:r,expected_version:c.current,workspace:e.workspace||"",session_id:o});c.current=s.version,s.preview_html?v(s.preview_html):d==null||d(),s.status==="no_match"&&console.warn("Quick edit: text not found:",l)}catch(s){console.error("Quick edit failed:",s),g.error("文档编辑未完成",{description:(s==null?void 0:s.message)||"请刷新文档后重试"}),d==null||d()}finally{R(!1)}}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace,d,o]),re=a.useCallback(async(l,r)=>{if(e!=null&&e.filePath){if(!c.current){g.error("请先刷新文档预览");return}try{const s=await ue({path:e.filePath,workspace:e.workspace||"",session_id:o,expected_version:c.current,changes:[{element:l,props:r}]});s.status!=="ok"&&g.error("部分样式修改未完成",{description:s.results.filter(S=>!S.success).map(S=>S.error).join("; ")}),s.version&&(c.current=s.version),s.preview_html&&v(s.preview_html)}catch(s){console.error("Style edit failed:",s),g.error("文档编辑未完成",{description:(s==null?void 0:s.message)||"请刷新文档后重试"})}}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace,o]),ae=a.useCallback(async l=>{if(e!=null&&e.filePath){if(!c.current){g.error("请先刷新文档预览");return}try{const r={...l.params};(l.operation==="merge_cells"||l.operation==="unmerge_cells")&&p&&(r.range=p),l.operation==="set_formula"&&p&&!p.includes(":")&&(r.cell=p);const s=await pe({path:e.filePath,workspace:e.workspace||"",session_id:o,expected_version:c.current,operation:l.operation,sheet:y,params:r});s.status!=="ok"&&g.error("表格编辑未完成",{description:s.error||s.message}),s.version&&(c.current=s.version),s.preview_html?v(s.preview_html):d==null||d()}catch(r){console.error("Table op failed:",r),g.error("文档编辑未完成",{description:(r==null?void 0:r.message)||"请刷新文档后重试"})}}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace,p,d,y,o]),Z=a.useCallback(async(l,r)=>{if(e!=null&&e.filePath){if(!c.current){g.error("请先刷新文档预览");return}try{const s=l.match(/\/([^/]+)\/([A-Z]+\d+)$/);if(!s)return;const S=s[1],D=s[2],h=await pe({path:e.filePath,workspace:e.workspace||"",session_id:o,expected_version:c.current,operation:"set_cell_style",sheet:S,params:{cell:D,props:{value:r}}});h.status!=="ok"&&g.error("单元格编辑未完成",{description:h.error||h.message}),h.version&&(c.current=h.version),h.preview_html?v(h.preview_html):d==null||d()}catch(s){console.error("Cell edit failed:",s),g.error("文档编辑未完成",{description:(s==null?void 0:s.message)||"请刷新文档后重试"})}}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace,d,o]),n=a.useCallback(async l=>{if(e!=null&&e.filePath){if(!c.current){g.error("请先刷新文档预览");return}try{const r=await Oe({path:e.filePath,workspace:e.workspace||"",session_id:o,expected_version:c.current,operations:l.operations});r.status!=="ok"&&g.error("部分结构编辑未完成",{description:r.results.filter(s=>!s.success).map(s=>s.error).join("; ")}),r.version&&(c.current=r.version),r.preview_html?v(r.preview_html):d==null||d()}catch(r){console.error("Structure edit failed:",r),g.error("文档编辑未完成",{description:(r==null?void 0:r.message)||"请刷新文档后重试"})}}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace,d,o]);a.useEffect(()=>{v(null),X([]),I(0)},[e==null?void 0:e.previewHtml]),a.useEffect(()=>{if(!M||!$.current)return;const l=$.current.querySelector("iframe");if(!l||!l.contentWindow)return;const r=setTimeout(()=>{var s;(s=l.contentWindow)==null||s.postMessage({type:"highlight-element",path:M.path,text:M.text},"*")},500);return()=>clearTimeout(r)},[M,W,e==null?void 0:e.previewHtml]);const P=a.useCallback(l=>{var s,S;const r=(s=$.current)==null?void 0:s.querySelector("iframe");(S=r==null?void 0:r.contentWindow)==null||S.postMessage({type:"doc-outline-scroll",index:l},"*")},[]),ne=a.useCallback(async l=>{var S,D,h;if(!(e!=null&&e.filePath))return;if(!c.current){g.error("请先刷新文档预览");return}const r=((S=x.current)==null?void 0:S.path)||"",s=(D=$.current)==null?void 0:D.querySelector("iframe");if((h=s==null?void 0:s.contentWindow)==null||h.postMessage({type:"apply-style",props:l},"*"),K(L=>{if(!L)return L;const G={...L};return"bold"in l&&(G.bold=!!l.bold),"italic"in l&&(G.italic=!!l.italic),"underline"in l&&(G.underline=!!l.underline),"size"in l&&(G.fontSize=l.size+"pt"),"color"in l&&(G.color=String(l.color)),G}),!!r)try{const L=await ue({path:e.filePath,workspace:e.workspace||"",session_id:o,expected_version:c.current,changes:[{element:r,props:l}]});L.version&&(c.current=L.version),L.preview_html&&v(L.preview_html)}catch(L){console.error("Style edit failed:",L),g.error("文档编辑未完成",{description:(L==null?void 0:L.message)||"请刷新文档后重试"})}},[e==null?void 0:e.filePath,e==null?void 0:e.workspace,o]),V=a.useCallback(()=>{b==null||b()},[b]),le=a.useCallback(async()=>{try{const{getOfficeCliPerf:l}=await he(async()=>{const{getOfficeCliPerf:D}=await import("./officecli-UxgxeWu9.js");return{getOfficeCliPerf:D}},__vite__mapDeps([0,1,2,3,4])),r=await l(),s=Object.entries(r.stats||{});if(s.length===0){T("暂无 OfficeCLI 性能数据");return}const S=s.map(([D,h])=>`${D}: avg ${h.avg_ms}ms / min ${h.min_ms}ms / max ${h.max_ms}ms (${h.count})`).join(" | ");T(S)}catch(l){console.error("Load perf failed:",l),T("读取 OfficeCLI 性能数据失败")}},[]);return e?t.jsxs("div",{className:u("flex flex-col h-full",N),children:[!A&&t.jsx(fe,{fileName:e.fileName,onClose:j,maximized:O,onToggleMaximize:k}),t.jsx(ge,{sessionId:o,path:e.filePath,enabled:m,branch:f}),e.busy&&t.jsxs("div",{className:"px-3 py-1.5 text-xs text-[var(--accent)] bg-[var(--accent-bg)] flex items-center gap-1.5 border-b border-[var(--border)]",children:[t.jsx("span",{className:"w-1.5 h-1.5 rounded-full bg-[var(--accent)] animate-pulse"}),"AI is editing..."]}),t.jsx("div",{className:"flex gap-1 px-2 pt-2 border-b border-[var(--border)]",children:["preview","timeline"].map(l=>t.jsxs("button",{onClick:()=>q(l),className:u("flex items-center gap-1 px-2.5 py-1.5 rounded-t-md text-xs font-medium transition-all",C===l?"bg-[var(--bg-secondary)] text-[var(--text-primary)] border border-[var(--border)] border-b-transparent -mb-px":"text-[var(--text-tertiary)] hover:text-[var(--text-secondary)]"),children:[l==="preview"?t.jsx(Me,{size:12}):t.jsx(Ie,{size:12}),w(l==="preview"?"document.tabPreview":"document.tabTimeline"),l==="timeline"&&e.events.length>0&&t.jsx("span",{className:"ml-1 w-4 h-4 flex items-center justify-center rounded-full bg-[var(--accent-bg)] text-[10px] text-[var(--accent)]",children:e.events.length})]},l))}),B&&t.jsxs("div",{className:"px-3 py-1 text-xs text-[var(--success)] bg-[var(--success-bg)] flex items-center gap-1.5 border-b border-[var(--border)]",children:[t.jsx("span",{className:"w-1.5 h-1.5 rounded-full bg-[var(--success)] animate-pulse"}),"Applying edit..."]}),t.jsxs("div",{className:"flex-1 overflow-hidden flex",children:[A&&C==="preview"&&!e.fileName.toLowerCase().endsWith(".xlsx")&&!e.fileName.toLowerCase().endsWith(".pptx")&&t.jsx(Qe,{items:Y,activeIndex:te,onSelect:P}),t.jsxs("div",{className:"flex-1 flex flex-col overflow-hidden",ref:$,children:[A&&C==="preview"&&t.jsx(Ge,{active:U,style:J,onStyleChange:ne,onAIEdit:l=>{var s;const r=((s=x.current)==null?void 0:s.text)||"";E==null||E(l,r)},fileType:(ie=e.fileName.split(".").pop())==null?void 0:ie.toLowerCase(),onTableOp:ae,onThemeEdit:async l=>{if(e!=null&&e.filePath){if(!c.current){g.error("请先刷新文档预览");return}try{const r=await Ye(e.filePath,l,e.workspace||"",c.current,o);r.version&&(c.current=r.version),r.preview_html?v(r.preview_html):d==null||d()}catch(r){console.error("Theme edit failed:",r),g.error("文档编辑未完成",{description:(r==null?void 0:r.message)||"请刷新文档后重试"})}}},onStructureOp:n}),C==="preview"?t.jsx(Ke,{html:W??e.previewHtml,loading:e.previewLoading,error:e.previewError||void 0,className:"h-full",onQuickEdit:Q,onStyleEdit:re,onOutlineChange:X,onOutlineActive:I,onCellEdit:Z,onCellRangeSelect:(l,r)=>{i(l),r&&_(r)},onEditElement:l=>{if(!l){F(!1),K(void 0),x.current=null;return}F(!0);const r=l.style;K({bold:r!=null&&r.fontWeight?Number(r.fontWeight)>=600:!1,italic:(r==null?void 0:r.fontStyle)==="italic",underline:typeof(r==null?void 0:r.textDecoration)=="string"&&r.textDecoration.includes("underline")||!1,fontSize:(r==null?void 0:r.fontSize)||"14px",color:(r==null?void 0:r.color)||"#000000"}),x.current={path:l.path,text:l.text}}}):t.jsx(He,{events:e.events,className:"h-full overflow-y-auto"})]})]}),z&&t.jsxs("div",{className:"flex items-start justify-between gap-2 px-3 py-1.5 text-[11px] text-[var(--text-secondary)] border-t border-[var(--border)] bg-[var(--bg-secondary)] whitespace-pre-wrap",children:[t.jsx("span",{className:"flex-1 min-w-0",children:z}),t.jsx("button",{type:"button",onClick:()=>T(""),"aria-label":w("common.close","Close"),className:"p-0.5 rounded text-[var(--text-tertiary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-tertiary)] shrink-0",children:t.jsx(me,{size:12})})]}),t.jsxs("div",{className:"flex items-center gap-1 px-2 py-1.5 border-t border-[var(--border)] bg-[var(--bg-tertiary)]",children:[t.jsxs("button",{onClick:V,className:"flex items-center gap-1 px-2 py-1 rounded text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] transition-colors",title:w("document.download"),children:[t.jsx(Fe,{size:12}),w("document.download")]}),t.jsxs("button",{onClick:()=>{v(null),d==null||d()},className:"flex items-center gap-1 px-2 py-1 rounded text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] transition-colors",title:w("document.refresh"),children:[t.jsx(Pe,{size:12}),w("document.refresh")]}),t.jsxs("button",{onClick:le,className:"flex items-center gap-1 px-2 py-1 rounded text-xs text-[var(--text-secondary)] hover:bg-[var(--bg-secondary)] transition-colors",title:"OfficeCLI 性能",children:[t.jsx(De,{size:12}),"性能"]})]})]}):t.jsxs("div",{className:u("flex flex-col h-full",N),children:[t.jsx(fe,{fileName:"",onClose:j,maximized:O,onToggleMaximize:k}),t.jsxs("div",{className:"flex-1 flex items-center justify-center text-[var(--text-tertiary)] text-xs gap-2",children:[t.jsx(se,{size:24,opacity:.3}),t.jsx("span",{children:w("document.noDocument")})]})]})}function fe({fileName:e,onClose:o,maximized:m,onToggleMaximize:f}){const{t:j}=ee();return t.jsxs("div",{className:"flex items-center justify-between px-3 py-2 border-b border-[var(--border)]",children:[t.jsxs("div",{className:"flex items-center gap-2 min-w-0",children:[t.jsx(et,{fileName:e}),t.jsx("span",{className:"text-sm font-medium truncate",children:e||j("document.title")})]}),t.jsxs("div",{className:"flex items-center gap-0.5 shrink-0",children:[f&&t.jsx("button",{onClick:f,className:"p-1 rounded hover:bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] transition-colors",title:j(m?"document.restore":"document.maximize"),children:m?t.jsx(qe,{size:14}):t.jsx(Be,{size:14})}),t.jsx("button",{onClick:o,className:"p-1 rounded hover:bg-[var(--bg-tertiary)] text-[var(--text-tertiary)] hover:text-[var(--text-primary)] transition-colors",children:t.jsx(me,{size:14})})]})]})}function et({fileName:e}){const o=(e==null?void 0:e.toLowerCase().split(".").pop())||"";return o==="xlsx"?t.jsx(We,{size:16,style:{color:"#217346"}}):o==="pptx"?t.jsx(xe,{size:16,style:{color:"#d04525"}}):o==="docx"?t.jsx(se,{size:16,style:{color:"#2b579a"}}):t.jsx(se,{size:16,style:{color:"var(--text-tertiary)"}})}export{dt as DocumentPanel};
