const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('electronAPI', {
  ...(process.platform === 'darwin' ? {
    computerFeedback: frame => ipcRenderer.send('computer-feedback', frame),
    voiceFeedback: frame => ipcRenderer.send('voice-feedback', frame),
    toggleVoice: (enabled, startup) => ipcRenderer.invoke('voice-toggle', enabled, startup),
    voiceModels: (action, key) => ipcRenderer.invoke('voice-models', action, key),
    voiceStartup: enabled => ipcRenderer.invoke('voice-startup', enabled),
    voiceOffline: () => ipcRenderer.send('voice-offline'),
    onVoiceState: (callback) => {
      const listener = (_event, data) => callback(data);
      ipcRenderer.on('voice-state', listener);
      return () => ipcRenderer.removeListener('voice-state', listener);
    },
    meetingStatus: () => ipcRenderer.invoke('meeting-status'),
    meetingStart: (opts) => ipcRenderer.invoke('meeting-start', opts),
    meetingControl: (payload) => ipcRenderer.invoke('meeting-control', payload),
    meetingStop: () => ipcRenderer.invoke('meeting-stop'),
    meetingOpenSettings: (kind) => ipcRenderer.invoke('meeting-open-settings', kind),
    onMeetingState: (callback) => {
      const listener = (_event, data) => callback(data);
      ipcRenderer.on('meeting-state', listener);
      return () => ipcRenderer.removeListener('meeting-state', listener);
    },
  } : {}),
  // Platform info
  platform: process.platform,
  arch: process.arch,
  electronVersion: process.versions.electron,
  nodeVersion: process.versions.node,

  // Window control
  minimize: () => ipcRenderer.send('window-minimize'),
  maximize: () => ipcRenderer.send('window-maximize'),
  close: () => ipcRenderer.send('window-close'),
  isMaximized: () => ipcRenderer.invoke('window-is-maximized'),
  onMaximizeChange: (callback) => {
    ipcRenderer.on('window-maximized-changed', (_event, maximized) => callback(maximized));
  },

  // Desktop pet controls are deliberately limited to window-level actions.
  getPetAuthToken: () => ipcRenderer.invoke('pet-auth-token'),
  petAction: (action, sessionId) => ipcRenderer.invoke('pet-action', action, sessionId),
  setPetQuietMode: (minutes) => ipcRenderer.invoke('pet-quiet-mode', minutes),
  getPetQuietStatus: () => ipcRenderer.invoke('pet-quiet-status'),
  resizePet: (height) => ipcRenderer.send('pet-resize', height),
  showPetMenu: () => ipcRenderer.send('pet-menu'),
  startPetDrag: (offsetX, offsetY) => ipcRenderer.send('pet-drag-start', { offsetX, offsetY }),
  movePetDrag: () => ipcRenderer.send('pet-drag-move'),
  endPetDrag: () => ipcRenderer.send('pet-drag-end'),
  collaborationBrowserLayout: (bounds, visible) => ipcRenderer.invoke('collaboration-browser-layout', bounds, visible),
  collaborationBrowserAuthorizeLocal: (url) => ipcRenderer.invoke('collaboration-browser-authorize-local', url),
  collaborationBrowserRevokeLocal: () => ipcRenderer.invoke('collaboration-browser-revoke-local'),
  collaborationBrowserNavigate: (url) => ipcRenderer.invoke('collaboration-browser-navigate', url),
  collaborationBrowserAction: (action) => ipcRenderer.invoke('collaboration-browser-action', action),
  onCollaborationBrowserState: (callback) => ipcRenderer.on('collaboration-browser-state', (_event, state) => callback(state)),
  macosComputerGetStatus: () => ipcRenderer.invoke('macos-computer-get-status'),
  macosComputerOpenSettings: (kind) => ipcRenderer.invoke('macos-computer-open-settings', kind),
  macosComputerSetConfig: (config) => ipcRenderer.invoke('macos-computer-set-config', config),
  macosCurtainStatus: () => ipcRenderer.invoke('macos-curtain-status'),
  macosCurtainEnter: (opts) => ipcRenderer.invoke('macos-curtain-enter', opts),
  macosCurtainExit: (opts) => ipcRenderer.invoke('macos-curtain-exit', opts),
  onMacosCurtainState: (callback) => {
    const listener = (_event, state) => callback(state);
    ipcRenderer.on('macos-curtain-state', listener);
    return () => ipcRenderer.removeListener('macos-curtain-state', listener);
  },
  onMacosScreenUnlocked: (callback) => {
    const listener = (_event, data) => callback(data);
    ipcRenderer.on('macos-screen-unlocked', listener);
    return () => ipcRenderer.removeListener('macos-screen-unlocked', listener);
  },
  onMacosUserTakeover: (callback) => {
    const listener = (_event, data) => callback(data);
    ipcRenderer.on('macos-user-takeover', listener);
    return () => ipcRenderer.removeListener('macos-user-takeover', listener);
  },
  onComputerControlState: (callback) => {
    const listener = (_event, state) => callback(state);
    ipcRenderer.on('computer-control-state', listener);
    return () => ipcRenderer.removeListener('computer-control-state', listener);
  },
  onOpenSession: (callback) => {
    const listener = (_event, sessionId) => callback(sessionId);
    ipcRenderer.on('open-session', listener);
    return () => ipcRenderer.removeListener('open-session', listener);
  },
  onPetDragDirection: (callback) => ipcRenderer.on('pet-drag-direction', (_event, data) => callback(data)),
});
