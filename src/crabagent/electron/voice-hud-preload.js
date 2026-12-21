const { ipcRenderer } = require('electron');

// Safe minimal Markdown-to-DOM renderer (no innerHTML): renders headings, bullets,
// **bold**, and `code` cleanly in the compact HUD without noisy raw syntax.
function appendInline(parent, text) {
  const re = /(\*\*[^*]+\*\*|`[^`]+`)/g;
  let last = 0, m;
  while ((m = re.exec(text)) !== null) {
    if (m.index > last) parent.appendChild(document.createTextNode(text.slice(last, m.index)));
    const tok = m[0];
    if (tok.startsWith('**')) {
      const el = document.createElement('strong');
      el.textContent = tok.slice(2, -2);
      parent.appendChild(el);
    } else {
      const el = document.createElement('code');
      el.textContent = tok.slice(1, -1);
      parent.appendChild(el);
    }
    last = m.index + tok.length;
  }
  if (last < text.length) parent.appendChild(document.createTextNode(text.slice(last)));
}

function splitTableRow(line) {
  let s = line.trim();
  if (s.startsWith('|')) s = s.slice(1);
  if (s.endsWith('|')) s = s.slice(0, -1);
  return s.split('|').map(cell => cell.trim());
}

function isTableSeparator(line) {
  if (!line.includes('|')) return false;
  const cells = splitTableRow(line);
  return cells.length >= 2 && cells.every(c => /^:?-{2,}:?$/.test(c));
}

function renderTable(headerLine, sepLine, bodyLines) {
  const wrap = document.createElement('div');
  wrap.className = 'tbl-wrap';
  const table = document.createElement('table');
  const aligns = splitTableRow(sepLine).map(c => (
    c.startsWith(':') && c.endsWith(':') ? 'center' : c.endsWith(':') ? 'right' : 'left'
  ));
  const thead = document.createElement('thead');
  const htr = document.createElement('tr');
  splitTableRow(headerLine).forEach((cell, idx) => {
    const th = document.createElement('th');
    if (aligns[idx]) th.style.textAlign = aligns[idx];
    appendInline(th, cell);
    htr.appendChild(th);
  });
  thead.appendChild(htr);
  table.appendChild(thead);
  if (bodyLines.length) {
    const tbody = document.createElement('tbody');
    for (const rowLine of bodyLines) {
      const tr = document.createElement('tr');
      splitTableRow(rowLine).forEach((cell, idx) => {
        const td = document.createElement('td');
        if (aligns[idx]) td.style.textAlign = aligns[idx];
        appendInline(td, cell);
        tr.appendChild(td);
      });
      tbody.appendChild(tr);
    }
    table.appendChild(tbody);
  }
  wrap.appendChild(table);
  return wrap;
}

function renderFormatted(container, raw) {
  const frag = document.createDocumentFragment();
  const lines = String(raw || '').replace(/\r\n?/g, '\n').split('\n');
  let list = null;
  let para = [];
  const flushPara = () => {
    if (!para.length) return;
    const p = document.createElement('p');
    para.forEach((line, idx) => {
      if (idx > 0) p.appendChild(document.createElement('br'));
      appendInline(p, line);
    });
    frag.appendChild(p);
    para = [];
  };
  const flushList = () => {
    if (list) { frag.appendChild(list); list = null; }
  };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim();
    if (!line) { flushPara(); flushList(); continue; }
    if (line.includes('|') && i + 1 < lines.length && isTableSeparator(lines[i + 1].trim())) {
      flushPara(); flushList();
      const sepLine = lines[i + 1].trim();
      const bodyLines = [];
      let j = i + 2;
      while (j < lines.length) {
        const nextLine = lines[j].trim();
        if (!nextLine || !nextLine.includes('|')) break;
        bodyLines.push(nextLine);
        j++;
      }
      frag.appendChild(renderTable(line, sepLine, bodyLines));
      i = j - 1;
      continue;
    }
    const heading = line.match(/^#{1,4}\s+(.+)$/);
    if (heading) {
      flushPara(); flushList();
      const h = document.createElement('h4');
      appendInline(h, heading[1]);
      frag.appendChild(h);
      continue;
    }
    const bullet = line.match(/^(?:[-*•]|\d+[.)])\s+(.+)$/);
    if (bullet) {
      flushPara();
      if (!list) list = document.createElement('ul');
      const li = document.createElement('li');
      appendInline(li, bullet[1]);
      list.appendChild(li);
      continue;
    }
    flushList();
    para.push(line);
  }
  flushPara();
  flushList();
  container.replaceChildren(frag);
}

window.addEventListener('DOMContentLoaded', () => {
  const $ = s => document.querySelector(s);
  const action = a => ipcRenderer.send('hud-action', a);
  for (const id of ['close', 'open', 'expand']) $('#'+id).onclick = () => action(id);
  document.onmouseenter = () => action('enter');
  document.onmouseleave = () => action('leave');
  const body = $('section');
  const wrap = $('.body-wrap');
  let id, start, timer, lastPhase, lastText = '', wasDone = false, stopTimer;

  function updateFades() {
    const overflow = body.scrollHeight > body.clientHeight + 2;
    wrap.classList.toggle('fade-top', overflow && body.scrollTop > 4);
    wrap.classList.toggle('fade-bottom', overflow && body.scrollHeight - body.clientHeight - body.scrollTop > 4);
  }
  body.addEventListener('scroll', updateFades, { passive: true });
  window.addEventListener('resize', updateFades);

  function stop() {
    if ($('#stop').disabled || $('#stop').hidden) return;
    $('#stop').disabled = true;
    $('strong').textContent = '正在停止';
    renderFormatted(body, '正在请求终止本次执行…');
    lastText = '正在请求终止本次执行…';
    updateFades();
    action('stop');
    clearTimeout(stopTimer);
    stopTimer = setTimeout(() => {
      $('#stop').disabled = false;
      $('strong').textContent = '等待停止确认';
      lastText = '尚未收到确认，请重试或打开主窗口检查。';
      renderFormatted(body, lastText);
      updateFades();
    }, 3500);
  }
  $('#stop').onpointerdown = e => { if (e.button === 0) stop(); };
  $('#stop').onclick = stop;
  function tick() { $('time').textContent = Math.floor((Date.now() - start) / 1000) + ' 秒'; }

  let questionKey;
  const selected = new Set();
  $('#mute').onclick = () => action('silence');
  function renderQuestion(q, busy) {
    const submit = indexes => ipcRenderer.send('hud-action', 'answer', q.key, indexes);
    const confirm = $('#confirm');
    confirm.hidden = !q.multiple || !q.options.length;
    confirm.onclick = () => submit([...selected].sort((a,b) => a-b));
    const refresh = () => {
      confirm.disabled = busy || !selected.size;
      confirm.textContent = `确认选择 (${selected.size})`;
    };
    refresh();
    q.options.forEach((option, index) => {
      const b = document.createElement('button');
      b.className = 'choice'; b.disabled = busy;
      function draw() {
        const checked = selected.has(index);
        b.setAttribute('aria-pressed', String(checked));
        b.textContent = (q.multiple ? checked ? '☑ ' : '☐ ' : '') + `${index+1}. ${option}` +
          (option === q.recommended ? '  ★ 推荐' : '');
      }
      b.onclick = () => {
        if (!q.multiple) return submit([index]);
        if (selected.has(index)) selected.delete(index); else selected.add(index);
        draw(); refresh();
      };
      draw(); body.appendChild(b);
    });
  }
  ipcRenderer.on('hud-frame', (_, f) => {
    if (id !== f.id || f.done || f.phase === '停止未确认') {
      clearTimeout(stopTimer); $('#stop').disabled = false;
    } else if ($('#stop').disabled && f.phase !== '终止请求已接收') return;
    if (id !== f.id) {
      id = f.id; start = Date.now(); lastPhase = null; lastText = ''; wasDone = false;
      clearInterval(timer); timer = setInterval(tick, 1000); tick();
    }
    $('#route').hidden = !f.routeLabel;
    $('#route').textContent = f.routeLabel || '';
    $('#route').title = '打开对应会话：' + (f.routeLabel || '');
    $('#route').onclick = () => action('open');
    $('#stop').hidden = f.chat || f.done;
    $('#toggle').hidden = f.chat || f.done || !!f.question;
    $('#mute').hidden = f.chat || (!f.question && !f.done);
    $('#confirm').hidden = true;
    $('#toggle').disabled = f.busy;
    $('#toggle').textContent = f.paused ? '继续' : '暂停';
    $('#toggle').onclick = () => action(f.paused ? 'resume' : 'pause');
    const expBtn = $('#expand');
    if (expBtn) {
      expBtn.textContent = f.expanded ? '⤡' : '⤢';
      expBtn.title = f.expanded ? '收起为紧凑悬浮窗' : '展开查看更多内容';
    }

    const follow = !lastPhase || body.scrollHeight - body.clientHeight - body.scrollTop < 16;
    $('main').className = [f.done ? 'done' : '', /^等待/.test(f.phase) ? 'wait' : '', /出错|未发送|中断/.test(f.phase) ? 'error' : ''].join(' ');
    $('strong').textContent = f.phase;
    const badge = $('#asr');
    badge.textContent = f.asrLabel || 'CrabClaw';
    badge.title = f.asrLabel ? '本次语音定稿：' + f.asrLabel : '';
    badge.style.color = f.asrLabel?.startsWith('Qwen') ? '#6ee7d2' :
      f.asrLabel?.startsWith('Apple') && !f.asrLabel.includes('极速模式') ? '#ffcd88' : '';
    const changed = questionKey !== f.question?.key;
    questionKey = f.question?.key;
    if (changed) selected.clear();
    const justFinished = Boolean(f.done) && !wasDone;
    wasDone = Boolean(f.done);
    if (f.question) {
      lastText = f.text;
      const scroll = body.scrollTop;
      renderFormatted(body, f.question.question);
      renderQuestion(f.question, f.busy);
      body.scrollTop = changed ? 0 : scroll;
    } else if (changed || lastText !== f.text) {
      lastText = f.text;
      renderFormatted(body, f.text);
      if (f.done && body.scrollHeight > body.clientHeight + 2) {
        body.scrollTop = 0;
      } else if (follow) {
        body.scrollTop = body.scrollHeight;
      }
    } else if (justFinished && body.scrollHeight > body.clientHeight + 2) {
      // agent_end often arrives with the exact same text as the preceding text_done;
      // still reset scroll to top so long replies read from the beginning instead of the bottom line.
      body.scrollTop = 0;
    }
    updateFades();
    const hasMore = body.scrollHeight > body.clientHeight + 2;
    $('span').textContent = f.tool || (f.done
      ? (hasMore ? (f.expanded ? '滚轮阅读 · 点 ↗ 打开全文' : '滚轮阅读 · 点 ⤢ 展开') : '本轮反馈 · 移入停留')
      : f.chat ? '对话指令 · 实时反馈' : '语音指令 · 实时反馈');
    lastPhase = f.phase;
    if (f.done) { clearInterval(timer); tick(); if (document.body.matches(':hover')) action('enter'); }
  });
});
