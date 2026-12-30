const { createInterface } = require('node:readline');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

function normalizeForEcho(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/[\s\p{P}\p{S}]+/gu, '');
}

function charBigrams(str) {
  const set = new Set();
  for (let i = 0; i < str.length - 1; i++) {
    set.add(str.slice(i, i + 2));
  }
  return set;
}

/**
 * Detect acoustic echo when speaking on loudspeaker:
 * if microphone ("me") text closely matches a recent system-audio ("other") utterance
 * within ±3 seconds, treat it as echo and suppress the duplicate mic transcript.
 */
function isEchoDuplicate(micText, micOffsetMs, recentOthers, windowMs = 3000) {
  const normMic = normalizeForEcho(micText);
  if (normMic.length < 3) return false;
  const micGrams = charBigrams(normMic);

  for (const item of recentOthers) {
    if (Math.abs((micOffsetMs || 0) - (item.offsetMs || 0)) > windowMs) continue;
    const normOther = normalizeForEcho(item.text);
    if (normOther.length < 3) continue;
    if (normOther.includes(normMic) || normMic.includes(normOther)) {
      const ratio = Math.min(normMic.length, normOther.length) / Math.max(normMic.length, normOther.length);
      if (ratio >= 0.55) return true;
    }
    const otherGrams = charBigrams(normOther);
    if (micGrams.size === 0 || otherGrams.size === 0) continue;
    let overlap = 0;
    for (const g of micGrams) {
      if (otherGrams.has(g)) overlap++;
    }
    const containment = overlap / Math.min(micGrams.size, otherGrams.size);
    if (containment >= 0.65) return true;
  }
  return false;
}

function meetingAudioFilePath(meetingId, rootDir = path.join(os.homedir(), '.crabagent', 'meetings')) {
  if (typeof meetingId !== 'string' || !/^[a-f0-9]{16,32}$/i.test(meetingId)) {
    throw Error('Invalid meeting ID');
  }
  const dir = path.join(rootDir, meetingId);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  return path.join(dir, 'recording.wav');
}

function installMeetingBridge({
  ipcMain,
  getWindow,
  origin,
  launch,
  getPermissions,
  openSettings,
  getAsrStatus,
  createQueue,
  beforeStart,
  powerMonitor,
  audioRoot,
  log,
}) {
  let current = null;

  const trusted = wc =>
    wc && !wc.isDestroyed() && wc === getWindow()?.webContents && wc.getURL().startsWith(origin + '/');

  function emitToRenderer(owner, payload) {
    if (!owner || owner !== current) return;
    if (trusted(owner.wc)) {
      try { owner.wc.send('meeting-state', payload); } catch {}
    }
  }

  async function stopSession(reason = '') {
    const old = current;
    if (!old) return { stopped: true, audioPath: '', durationMs: 0 };
    if (old.stoppingPromise) return old.stoppingPromise;

    old.stoppingPromise = (async () => {
      try {
        if (old.child && old.child.stdin && old.child.stdin.writable) {
          old.child.stdin.write(JSON.stringify({ cmd: 'stop' }) + '\n');
        }
        // Wait up to 3s for helper to flush final VAD segment & finalize WAV header
        await Promise.race([
          old.stoppedSignal,
          new Promise(r => setTimeout(r, 3000)),
        ]);
      } catch {}

      try { old.child?.kill(); } catch {}

      // Wait briefly (up to 4s) for remaining queued ASR segments to finish transcribing
      const drainStart = Date.now();
      while (old.queue && old.queue.pendingCount() > 0 && Date.now() - drainStart < 4000) {
        await new Promise(r => setTimeout(r, 120));
      }

      old.queue?.close();
      const result = {
        stopped: true,
        meetingId: old.meetingId,
        audioPath: old.finalAudioPath || old.audioPath || '',
        durationMs: old.finalDurationMs || Math.max(0, Date.now() - old.startedAt),
        reason,
      };
      if (current === old) {
        emitToRenderer(old, { event: 'stopped', ...result });
        current = null;
      }
      return result;
    })();

    return old.stoppingPromise;
  }

  if (powerMonitor) {
    for (const ev of ['suspend', 'shutdown']) {
      powerMonitor.on(ev, () => { void stopSession('system_' + ev); });
    }
  }

  ipcMain.handle('meeting-status', async (event) => {
    if (!trusted(event.sender) || event.senderFrame !== event.sender.mainFrame) {
      throw Error('Unauthorized meeting request');
    }
    const perms = (await getPermissions?.()) || {};
    const asr = getAsrStatus?.() || { mode: 'apple', ready: false };
    return {
      supported: process.platform === 'darwin',
      helperAvailable: Boolean(perms.helperAvailable),
      micPermission: perms.microphone || 'unknown',
      screenPermission: Boolean(perms.screenRecording),
      asrMode: asr.mode || 'apple',
      asrReady: Boolean(asr.ready),
      activeMeetingId: current?.meetingId || null,
    };
  });

  ipcMain.handle('meeting-open-settings', async (event, kind) => {
    if (!trusted(event.sender) || event.senderFrame !== event.sender.mainFrame) {
      throw Error('Unauthorized meeting request');
    }
    if (!['microphone', 'screenRecording'].includes(kind)) return false;
    return Boolean(await openSettings?.(kind));
  });

  ipcMain.handle('meeting-start', async (event, opts = {}) => {
    const wc = event.sender;
    if (!trusted(wc) || event.senderFrame !== wc.mainFrame) {
      throw Error('Unauthorized meeting request');
    }
    await stopSession('restart');

    const meetingId = String(opts.meetingId || '');
    const wantMic = opts.mic !== false;
    const wantSys = opts.sys !== false;
    const saveAudio = opts.saveAudio !== false;

    const audioPath = saveAudio ? meetingAudioFilePath(meetingId, audioRoot) : '';

    // Stop conflicting push-to-talk voice listener if running
    try { await beforeStart?.(); } catch {}

    let resolveStopped;
    const stoppedSignal = new Promise(r => { resolveStopped = r; });

    const recentOthers = [];
    const owner = current = {
      wc,
      meetingId,
      audioPath,
      finalAudioPath: '',
      finalDurationMs: 0,
      startedAt: Date.now(),
      stoppedSignal,
      resolveStopped,
      child: null,
      queue: null,
      stoppingPromise: null,
    };

    const queueFactory = createQueue || require('./voice-asr').createMeetingQueue;
    owner.queue = queueFactory({
      onResult: ({ id, meta, text, engine, reason }) => {
        if (current !== owner) return;
        const cleanText = String(text || '').trim();
        if (!cleanText) {
          if (reason === 'apple' && !owner.warnedNoQwen) {
            owner.warnedNoQwen = true;
            emitToRenderer(owner, {
              event: 'warning',
              code: 'qwen_unavailable',
              text: '当前未安装本地 Qwen 语音模型，请在「设置 → 语音识别」下载精准版或轻量版模型以启用实时会议转写。',
            });
          }
          return;
        }
        const channel = meta.channel === 'other' ? 'other' : 'me';
        if (channel === 'other') {
          recentOthers.push({ offsetMs: meta.offsetMs || 0, text: cleanText });
          if (recentOthers.length > 30) recentOthers.shift();
        } else if (isEchoDuplicate(cleanText, meta.offsetMs || 0, recentOthers)) {
          log?.(`[meeting-asr] suppressed echo duplicate: ${cleanText.slice(0, 40)}`);
          return;
        }
        emitToRenderer(owner, {
          event: 'transcript',
          meetingId,
          id,
          channel,
          offsetMs: meta.offsetMs || 0,
          durationMs: meta.durationMs || 0,
          text: cleanText,
          engine: engine || 'qwen',
        });
      },
    });

    try {
      const child = owner.child = launch({ mic: wantMic, sys: wantSys, audioOut: audioPath });
      const onExit = (err) => {
        resolveStopped?.();
        if (current === owner && !owner.stoppingPromise) {
          log?.(`[meeting] helper exited unexpectedly: ${err || 'closed'}`);
          void stopSession('helper_exit');
        }
      };
      child.once('error', onExit);
      child.once('close', () => onExit());
      child.stdin?.on('error', () => {});

      createInterface({ input: child.stdout }).on('line', line => {
        if (current !== owner) return;
        let msg;
        try { msg = JSON.parse(line); } catch { return; }
        if (msg?.event === 'segment') {
          // Keep PCM strictly inside main process -> offline ASR pipe
          owner.queue?.enqueue(msg.id, msg.pcm, {
            channel: msg.channel,
            offsetMs: msg.offsetMs,
            durationMs: msg.durationMs,
          });
          return;
        }
        if (msg?.event === 'stopped') {
          owner.finalAudioPath = msg.audioPath || owner.audioPath;
          owner.finalDurationMs = Number(msg.durationMs) || 0;
          resolveStopped?.();
          return;
        }
        if (['ready', 'level', 'draft', 'channel_error', 'error'].includes(msg?.event)) {
          emitToRenderer(owner, { ...msg, meetingId });
          if (msg.event === 'error') {
            resolveStopped?.();
            void stopSession(msg.text || 'error');
          }
        }
      });

      return {
        started: true,
        meetingId,
        audioPath,
        asrEngine: owner.queue?.engine?.() || 'apple',
      };
    } catch (e) {
      resolveStopped?.();
      await stopSession(e.message);
      throw e;
    }
  });

  ipcMain.handle('meeting-control', async (event, payload = {}) => {
    if (!trusted(event.sender) || event.senderFrame !== event.sender.mainFrame) {
      throw Error('Unauthorized meeting request');
    }
    if (!current || !current.child?.stdin?.writable) return { ok: false };
    const cmd = payload.cmd;
    if (cmd === 'mute' && ['mic', 'sys'].includes(payload.channel)) {
      current.child.stdin.write(JSON.stringify({ cmd: 'mute', channel: payload.channel, muted: Boolean(payload.muted) }) + '\n');
      return { ok: true };
    }
    if (cmd === 'pause') {
      current.child.stdin.write(JSON.stringify({ cmd: 'pause', paused: Boolean(payload.paused) }) + '\n');
      return { ok: true };
    }
    return { ok: false };
  });

  ipcMain.handle('meeting-stop', async (event) => {
    if (!trusted(event.sender) || event.senderFrame !== event.sender.mainFrame) {
      throw Error('Unauthorized meeting request');
    }
    return await stopSession('user_stop');
  });

  return () => stopSession('app_quit');
}

module.exports = { installMeetingBridge, isEchoDuplicate, meetingAudioFilePath };
