const test = require('node:test');
const assert = require('node:assert/strict');
const {EventEmitter} = require('node:events');
const {createHud} = require('../voice-hud');

test('HUD binds selected indexes to the displayed question and restores compact bounds', async () => {
  const ipcMain = new EventEmitter(), calls = [];
  let panel;
  class Panel extends EventEmitter {
    constructor(bounds) {
      super(); panel = this; this.bounds = bounds;
      this.webContents = Object.assign(new EventEmitter(), {mainFrame:{},setWindowOpenHandler(){},send(){}});
    }
    getBounds(){return this.bounds;}
    setBounds(b){this.bounds=b;}
    setAlwaysOnTop(){} setVisibleOnAllWorkspaces(){} setIgnoreMouseEvents(){}
    async loadFile(){} isVisible(){return true;} destroy(){}
  }
  const display = () => ({workArea:{x:0,y:0,width:1280,height:800}});
  const hud = createHud({BrowserWindow:Panel,ipcMain,control:(...args)=>calls.push(args),
    screen:{getDisplayMatching:display,getDisplayNearestPoint:display,getCursorScreenPoint:()=>({})}});
  const frame = {id:'clip',question:{key:'q',multiple:true,options:['A','B','C']}};
  hud.update(frame); await Promise.resolve();
  assert.equal(panel.bounds.height,420);
  const event={sender:panel.webContents,senderFrame:panel.webContents.mainFrame};
  for (const [key,ids] of [['old',[0]],['q',[4]],['q',[0,2]]]) ipcMain.emit('hud-action',event,'answer',key,ids);
  hud.update({...frame,busy:true}); ipcMain.emit('hud-action',event,'answer','q',[1]);
  assert.deepEqual(calls,[['answer','clip','q','A, C']]);
  hud.update({id:'clip'}); assert.equal(panel.bounds.height,216); hud.close();
});

test('HUD auto-expands on long completed replies and resets to compact on next clip', async () => {
  const ipcMain = new EventEmitter();
  let panel;
  class Panel extends EventEmitter {
    constructor(bounds) {
      super(); panel = this; this.bounds = bounds;
      this.webContents = Object.assign(new EventEmitter(), {mainFrame:{},setWindowOpenHandler(){},send(){}});
    }
    getBounds(){return this.bounds;}
    setBounds(b){this.bounds=b;}
    setAlwaysOnTop(){} setVisibleOnAllWorkspaces(){} setIgnoreMouseEvents(){}
    async loadFile(){} isVisible(){return true;} destroy(){}
  }
  const display = () => ({workArea:{x:0,y:0,width:1280,height:800}});
  const hud = createHud({BrowserWindow:Panel,ipcMain,control:()=>{},
    screen:{getDisplayMatching:display,getDisplayNearestPoint:display,getCursorScreenPoint:()=>({})}});
  hud.update({id:'c1',phase:'本轮结束',text:'已完成。',done:true});
  await Promise.resolve();
  assert.equal(panel.bounds.width,380);
  assert.equal(panel.bounds.height,216);

  const longTable = '本月汇总：\n\n| 部门 | 本月 | 同比 |\n| :--- | ---: | ---: |\n| FDE | 251万 | +13% |\n| 价值 | 382万 | -26% |';
  hud.update({id:'c2',phase:'本轮结束',text:longTable,done:true});
  assert.equal(panel.bounds.width,520);
  assert.equal(panel.bounds.height,420);

  hud.update({id:'c3',phase:'思考中',text:'下一个任务',done:false});
  assert.equal(panel.bounds.width,380);
  assert.equal(panel.bounds.height,216);
  hud.close();
});
