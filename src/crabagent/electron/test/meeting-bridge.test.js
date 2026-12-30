const { test } = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const { PassThrough } = require('node:stream');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { installMeetingBridge, isEchoDuplicate } = require('../meeting-bridge');

test('isEchoDuplicate suppresses loudspeaker echo within window and keeps distinct speech', () => {
  const recentOthers = [
    { offsetMs: 10000, text: '我们下周五之前要把双通道会议转写上线' },
  ];
  assert.equal(isEchoDuplicate('我们下周五之前要把双通道会议转写上线', 10900, recentOthers), true);
  assert.equal(isEchoDuplicate('下周五之前要把双通道会议转写上线', 11200, recentOthers), true);
  assert.equal(isEchoDuplicate('好的没问题，我来负责后端接口', 11200, recentOthers), false);
  // Outside window should not be suppressed
  assert.equal(isEchoDuplicate('我们下周五之前要把双通道会议转写上线', 20000, recentOthers), false);
});

test('installMeetingBridge routes dual-channel segments through FIFO queue, suppresses echo, and retains audio path', async () => {
  const handlers = {};
  const sent = [];
  const origin = 'http://127.0.0.1:5210';
  const wc = {
    isDestroyed: () => false,
    getURL: () => origin + '/',
    mainFrame: {},
    send: (_, msg) => sent.push(msg),
  };
  const frame = { sender: wc, senderFrame: wc.mainFrame };
  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'crab-meeting-test-'));

  let child;
  let onResultCb;
  const queued = [];
  let stdinLines = [];

  installMeetingBridge({
    ipcMain: { handle: (ch, fn) => { handlers[ch] = fn; } },
    getWindow: () => ({ webContents: wc }),
    origin,
    audioRoot: tmpRoot,
    getPermissions: async () => ({ helperAvailable: true, microphone: 'granted', screenRecording: true }),
    getAsrStatus: () => ({ mode: 'precise', ready: true }),
    createQueue: ({ onResult }) => {
      onResultCb = onResult;
      return {
        enqueue: (id, pcm, meta) => { queued.push({ id, pcm, meta }); },
        pendingCount: () => 0,
        close: () => {},
        engine: () => 'precise',
      };
    },
    launch: ({ audioOut }) => {
      const stdout = new PassThrough();
      const stdin = new PassThrough();
      stdin.on('data', chunk => {
        const text = chunk.toString('utf8');
        stdinLines.push(text.trim());
        if (text.includes('"stop"')) {
          stdout.write(JSON.stringify({ event: 'stopped', audioPath: audioOut, durationMs: 5500 }) + '\n');
        }
      });
      child = Object.assign(new EventEmitter(), { stdout, stdin, kill() { this.killed = true; } });
      return child;
    },
  });

  const status = await handlers['meeting-status'](frame);
  assert.equal(status.helperAvailable, true);
  assert.equal(status.asrMode, 'precise');

  const meetingId = 'a'.repeat(32);
  const startRes = await handlers['meeting-start'](frame, { meetingId, mic: true, sys: true, saveAudio: true });
  assert.equal(startRes.started, true);
  assert.ok(startRes.audioPath.endsWith(path.join(meetingId, 'recording.wav')));

  // Simulate system audio + duplicate mic echo + distinct mic utterance
  child.stdout.write(JSON.stringify({ event: 'segment', id: 's1', channel: 'other', offsetMs: 1000, durationMs: 2000, pcm: 'AAAA' }) + '\n');
  child.stdout.write(JSON.stringify({ event: 'segment', id: 's2', channel: 'me', offsetMs: 1400, durationMs: 1900, pcm: 'BBBB' }) + '\n');
  child.stdout.write(JSON.stringify({ event: 'segment', id: 's3', channel: 'me', offsetMs: 4000, durationMs: 1500, pcm: 'CCCC' }) + '\n');

  await new Promise(r => setTimeout(r, 40));
  assert.equal(queued.length, 3);

  // Simulate Qwen ASR returning transcripts
  onResultCb({ id: 's1', meta: queued[0].meta, text: '请问这周的发布计划是什么', engine: 'precise' });
  onResultCb({ id: 's2', meta: queued[1].meta, text: '请问这周的发布计划是什么', engine: 'precise' }); // echo -> suppressed!
  onResultCb({ id: 's3', meta: queued[2].meta, text: '我们定在周五晚上发布', engine: 'precise' });

  const transcripts = sent.filter(m => m.event === 'transcript');
  assert.equal(transcripts.length, 2);
  assert.equal(transcripts[0].channel, 'other');
  assert.equal(transcripts[1].channel, 'me');
  assert.equal(transcripts[1].text, '我们定在周五晚上发布');

  // Control mute + stop
  await handlers['meeting-control'](frame, { cmd: 'mute', channel: 'mic', muted: true });
  const stopRes = await handlers['meeting-stop'](frame);
  assert.equal(stopRes.stopped, true);
  assert.equal(stopRes.durationMs, 5500);
  assert.ok(stdinLines.some(l => l.includes('"mute"')));

  fs.rmSync(tmpRoot, { recursive: true, force: true });
});
