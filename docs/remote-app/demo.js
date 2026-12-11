(() => {
  const $ = (s) => document.querySelector(s);
  const $$ = (s) => Array.from(document.querySelectorAll(s));
  const stage = $('#stage');
  const win = $('#win');
  const titlebar = $('#titlebar');
  const chromeLayer = $('#chromeLayer');
  const desktopLayer = $('#desktopLayer');
  const chromeBadge = $('#chromeBadge');
  const menuBadge = $('#menuBadge');
  const dockChrome = $('#dockChrome');
  const dockDot = dockChrome.querySelector('.dock-dot');
  const toast = $('#toast');
  const toastText = $('#toastText');
  const toastAction = $('#toastAction');
  const connecting = $('#connecting');
  const pickerOverlay = $('#pickerOverlay');
  const pickerSearch = $('#pickerSearch');
  const switcherOverlay = $('#switcherOverlay');
  const statusMenu = $('#statusMenu');
  const statusItem = $('#statusItem');
  const notifStack = $('#notifStack');
  const modePill = $('#modePill');
  const modeBtnLabel = $('#modeBtnLabel');
  const mbAppName = $('#mbAppName');
  const statusModeItem = $('#statusModeItem');
  const demoModeBtn = $('#demoModeBtn');
  const demoNotifBtn = $('#demoNotifBtn');
  const winTitle = $('#wintitle');
  const demoPanel = $('#demoPanel');

  const S = {
    mode: 'app',
    closed: false,
    minimized: false,
    fullscreen: false,
    notifications: 3,
    appRect: { x: 195, y: 92, w: 1040, h: 668 },
    deskRect: { x: 140, y: 64, w: 1160, h: 748 },
    drag: null,
    toastTimer: 0,
    connTimer: 0,
    animTimer: 0,
  };
  let stageScale = 1;

  function fit() {
    stageScale = Math.min(window.innerWidth / 1440, window.innerHeight / 900);
    stage.style.transform =
      `translate(${(window.innerWidth - 1440 * stageScale) / 2}px, ` +
      `${(window.innerHeight - 900 * stageScale) / 2}px) scale(${stageScale})`;
  }

  function currentRect() {
    return S.mode === 'app' ? S.appRect : S.deskRect;
  }

  function applyWindow(animate = true) {
    const r = S.fullscreen ? { x: 0, y: 0, w: 1440, h: 900 } : currentRect();
    if (animate) {
      win.classList.add('animating');
      clearTimeout(S.animTimer);
      S.animTimer = setTimeout(() => win.classList.remove('animating'), 470);
    } else {
      win.classList.remove('animating');
    }
    win.style.left = r.x + 'px';
    win.style.top = r.y + 'px';
    win.style.width = r.w + 'px';
    win.style.height = r.h + 'px';
    win.classList.toggle('gone', S.closed || S.minimized);
  }

  function syncChrome() {
    const isApp = S.mode === 'app';
    chromeLayer.setAttribute('aria-hidden', String(!isApp));
    desktopLayer.setAttribute('aria-hidden', String(isApp));
    winTitle.textContent = isApp
      ? 'Google Chrome — 远程应用模式'
      : '远程桌面 — DESKTOP-8F3K2';
    modePill.textContent = isApp ? '应用窗口' : '完整桌面';
    modeBtnLabel.textContent = isApp ? '整屏' : '应用';
    mbAppName.textContent = S.closed ? '访达' : (isApp ? 'Google Chrome' : '远程桌面');
    statusModeItem.textContent = isApp ? '切换到完整桌面' : '回到应用窗口';
    demoModeBtn.textContent = isApp ? '完整桌面' : '应用窗口';
    win.dataset.mode = S.mode;
  }

  function setMode(mode, animate = true) {
    if (S.closed) return;
    if (S.fullscreen) toggleFullscreen(false, false);
    S.mode = mode;
    S.minimized = false;
    applyWindow(animate);
    syncChrome();
    if (mode === 'desktop') hideNotifs();
  }

  function toggleMode() {
    if (S.closed) return reconnect();
    setMode(S.mode === 'app' ? 'desktop' : 'app');
  }

  function toggleFullscreen(force, showHint = true) {
    if (S.closed) return;
    const on = force === undefined ? !S.fullscreen : force;
    if (on === S.fullscreen) return;
    S.fullscreen = on;
    stage.classList.toggle('fullscreen', on);
    applyWindow(true);
    if (showHint) showToast(on ? '已进入本地全屏 · 按 Esc 退出' : '已退出全屏');
  }

  function setBadge(n) {
    S.notifications = n;
    chromeBadge.hidden = n <= 0 || S.closed;
    chromeBadge.textContent = n;
    menuBadge.textContent = n;
    menuBadge.style.display = n > 0 ? '' : 'none';
    demoNotifBtn.textContent = n > 0 ? `通知 ${n}` : '通知';
    if (n <= 0) notifStack.hidden = true;
  }

  function markDockOff(off) {
    dockChrome.style.opacity = off ? '.4' : '1';
    dockDot.style.display = off ? 'none' : 'block';
    chromeBadge.hidden = off || S.notifications <= 0;
  }

  function showToast(text, actionLabel, action, sticky = false) {
    clearTimeout(S.toastTimer);
    toastText.textContent = text;
    toast.hidden = false;
    if (actionLabel) {
      toastAction.hidden = false;
      toastAction.textContent = actionLabel;
      toastAction.onclick = () => { hideToast(); if (action) action(); };
    } else {
      toastAction.hidden = true;
      toastAction.onclick = null;
    }
    if (!sticky) S.toastTimer = setTimeout(hideToast, 3600);
  }
  function hideToast() { toast.hidden = true; clearTimeout(S.toastTimer); }

  function flyToDock(done) {
    if (S.closed || S.minimized || S.fullscreen) { done(); return; }
    const wr = win.getBoundingClientRect();
    const dr = dockChrome.getBoundingClientRect();
    const dx = (dr.left + dr.width / 2 - (wr.left + wr.width / 2)) / stageScale;
    const dy = (dr.top + dr.height / 2 - (wr.top + wr.height / 2)) / stageScale;
    const anim = win.animate([
      { transform: 'translate(0,0) scale(1)', opacity: 1 },
      { transform: `translate(${dx}px,${dy}px) scale(.05)`, opacity: 0 },
    ], { duration: 300, easing: 'cubic-bezier(.4,0,.7,1)', fill: 'forwards' });
    anim.onfinish = () => { anim.cancel(); done(); };
  }

  function minimize() {
    if (S.closed || S.minimized) return;
    if (S.fullscreen) toggleFullscreen(false, false);
    flyToDock(() => { S.minimized = true; applyWindow(false); });
  }

  function restore() {
    if (S.closed) return reconnect();
    if (S.mode === 'desktop') S.mode = 'app';
    S.minimized = false;
    applyWindow(true);
    syncChrome();
    win.animate([
      { opacity: 0, transform: 'scale(.94)' },
      { opacity: 1, transform: 'scale(1)' },
    ], { duration: 260, easing: 'cubic-bezier(.2,.8,.2,1)' });
  }

  function disconnect() {
    if (S.closed) return;
    if (S.fullscreen) toggleFullscreen(false, false);
    flyToDock(() => {
      S.closed = true;
      S.minimized = false;
      applyWindow(false);
      markDockOff(true);
      syncChrome();
      hideNotifs();
      showToast('已断开 · 远端 Chrome 仍在运行', '重新连接', reconnect, true);
    });
  }

  function reconnect() {
    hideToast();
    clearTimeout(S.connTimer);
    S.closed = false;
    S.minimized = false;
    S.fullscreen = false;
    stage.classList.remove('fullscreen');
    S.mode = 'app';
    applyWindow(false);
    markDockOff(false);
    syncChrome();
    connecting.hidden = false;
    win.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 200 });
    S.connTimer = setTimeout(() => {
      connecting.hidden = true;
      showToast('已重新连接 DESKTOP-8F3K2');
    }, 1100);
  }

  function focusChrome() {
    if (S.closed) return reconnect();
    if (S.minimized || S.mode === 'desktop') return restore();
    win.animate([
      { transform: 'scale(1)' },
      { transform: 'scale(1.012)' },
      { transform: 'scale(1)' },
    ], { duration: 240, easing: 'ease-out' });
  }

  function openPicker() {
    pickerOverlay.hidden = false;
    pickerSearch.value = '';
    filterPicker('');
    setTimeout(() => pickerSearch.focus(), 30);
    hideNotifs();
    statusMenu.hidden = true;
  }
  function closePicker() { pickerOverlay.hidden = true; }

  function filterPicker(q) {
    const needle = q.trim().toLowerCase();
    $$('#pickerList .pick-row').forEach((row) => {
      const text = (row.dataset.tags || '') + ' ' + row.textContent.toLowerCase();
      row.hidden = needle !== '' && !text.includes(needle);
    });
  }

  function selectRemoteWindow(row) {
    if (row.classList.contains('disabled')) return;
    closePicker();
    if (S.closed) return reconnect();
    if (S.minimized) return restore();
    if (S.mode === 'desktop') return setMode('app');
    focusChrome();
    if (row.dataset.window === 'chrome-2') {
      showToast('演示只串流了第一个 Chrome 窗口');
    }
  }

  function showNotifs() {
    if (S.notifications <= 0) {
      showToast('没有未读通知');
      return;
    }
    notifStack.hidden = !notifStack.hidden;
    statusMenu.hidden = true;
  }
  function hideNotifs() { notifStack.hidden = true; }

  function clearNotifs() {
    setBadge(0);
    hideNotifs();
    showToast('通知已清除');
  }

  function openSwitcher() {
    switcherOverlay.hidden = false;
    selectSwitcher(1);
    statusMenu.hidden = true;
  }
  function closeSwitcher() { switcherOverlay.hidden = true; }

  function selectSwitcher(i) {
    const items = $$('.sw-item');
    items.forEach((el) => el.classList.toggle('selected', Number(el.dataset.sw) === i));
    const captions = { 0: '访达 · 本地应用', 1: 'Google Chrome · 远程应用', 2: 'FlashDesk · 主应用' };
    $('#swCaption').textContent = captions[i] || '';
  }

  function activateSwitcher(i) {
    closeSwitcher();
    if (i === 1) focusChrome();
    if (i === 2) openPicker();
  }

  function toggleMenu() {
    statusMenu.hidden = !statusMenu.hidden;
    hideNotifs();
  }

  function tick() {
    const now = new Date();
    const days = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    const hh = String(now.getHours()).padStart(2, '0');
    const mm = String(now.getMinutes()).padStart(2, '0');
    $('#clock').textContent = `${days[now.getDay()]} ${hh}:${mm}`;
    const tb = document.querySelector('.tb-clock');
    if (tb) tb.innerHTML = `${hh}:${mm}<br><small>${now.getFullYear()}/${String(now.getMonth() + 1).padStart(2, '0')}/${String(now.getDate()).padStart(2, '0')}</small>`;
  }

  document.addEventListener('click', (e) => {
    const act = e.target.closest('[data-act]');
    if (act) {
      const a = act.dataset.act;
      if (a === 'picker') openPicker();
      if (a === 'fullscreen') toggleFullscreen();
      if (a === 'mode') toggleMode();
      if (a === 'disconnect') disconnect();
      return;
    }
    const demo = e.target.closest('[data-demo]');
    if (demo) {
      const a = demo.dataset.demo;
      if (a === 'picker') openPicker();
      if (a === 'mode') toggleMode();
      if (a === 'switcher') {
        if (switcherOverlay.hidden) openSwitcher(); else closeSwitcher();
      }
      if (a === 'notif') showNotifs();
      if (a === 'reset') location.reload();
      return;
    }
    const menu = e.target.closest('[data-menu]');
    if (menu) {
      statusMenu.hidden = true;
      const a = menu.dataset.menu;
      if (a === 'picker') openPicker();
      if (a === 'mode') toggleMode();
      if (a === 'notif') showNotifs();
      if (a === 'disconnect') disconnect();
      return;
    }
    const dock = e.target.closest('[data-dock]');
    if (dock) {
      const d = dock.dataset.dock;
      if (d === 'chrome') focusChrome();
      if (d === 'flashdesk') openPicker();
      if (d === 'finder') showToast('演示中省略访达窗口');
      if (d === 'trash') showToast('废纸篓是装饰');
      return;
    }
    const notif = e.target.closest('.notif-card');
    if (notif) {
      hideNotifs();
      focusChrome();
      return;
    }
  });

  $('#traffic').addEventListener('click', (e) => {
    const b = e.target.closest('[data-win]');
    if (!b) return;
    if (b.dataset.win === 'close') disconnect();
    if (b.dataset.win === 'min') minimize();
    if (b.dataset.win === 'max') toggleFullscreen();
  });

  statusItem.addEventListener('click', (e) => {
    e.stopPropagation();
    toggleMenu();
  });

  $('#toastClose').addEventListener('click', hideToast);
  $('#pickerClose').addEventListener('click', closePicker);
  $('#pickerDesktop').addEventListener('click', () => {
    closePicker();
    if (S.closed) { reconnect(); setTimeout(() => { if (!S.closed) setMode('desktop'); }, 1250); }
    else setMode('desktop');
  });
  $('#pickerOverlay').addEventListener('click', (e) => {
    if (e.target === pickerOverlay) closePicker();
  });
  pickerSearch.addEventListener('input', (e) => filterPicker(e.target.value));
  $('#pickerList').addEventListener('click', (e) => {
    const row = e.target.closest('.pick-row');
    if (row) selectRemoteWindow(row);
  });
  $('#demoNotify')?.addEventListener('click', showNotifs);

  switcherOverlay.addEventListener('click', (e) => {
    if (e.target === switcherOverlay) closeSwitcher();
  });
  $$('.sw-item').forEach((el) => {
    el.addEventListener('click', () => {
      const i = Number(el.dataset.sw);
      if (el.classList.contains('selected')) activateSwitcher(i);
      else selectSwitcher(i);
    });
  });

  notifStack.addEventListener('click', (e) => {
    if (e.target.closest('#notifClear')) clearNotifs();
  });

  $('#dpToggle').addEventListener('click', () => {
    demoPanel.classList.toggle('collapsed');
    $('#dpToggle').textContent = demoPanel.classList.contains('collapsed') ? '+' : '−';
  });
  $('#desktopBackBtn').addEventListener('click', () => setMode('app'));

  document.addEventListener('pointerdown', (e) => {
    if (!statusMenu.hidden && !statusMenu.contains(e.target) && !statusItem.contains(e.target)) {
      statusMenu.hidden = true;
    }
    if (!notifStack.hidden && !notifStack.contains(e.target) && !e.target.closest('#statusItem') && !e.target.closest('[data-demo="notif"]')) {
      notifStack.hidden = true;
    }
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      if (!pickerOverlay.hidden) return closePicker();
      if (!switcherOverlay.hidden) return closeSwitcher();
      if (!notifStack.hidden) return hideNotifs();
      if (!statusMenu.hidden) return (statusMenu.hidden = true);
      if (S.fullscreen) return toggleFullscreen(false);
    }
  });

  titlebar.addEventListener('pointerdown', (e) => {
    if (e.button !== 0 || e.target.closest('button') || S.fullscreen) return;
    const r = currentRect();
    S.drag = { id: e.pointerId, sx: e.clientX, sy: e.clientY, ox: r.x, oy: r.y };
    win.classList.remove('animating');
    titlebar.setPointerCapture(e.pointerId);
    titlebar.style.cursor = 'grabbing';
  });
  titlebar.addEventListener('pointermove', (e) => {
    if (!S.drag || e.pointerId !== S.drag.id) return;
    const r = currentRect();
    r.x = Math.round(Math.min(1440 - 140, Math.max(140 - r.w, S.drag.ox + (e.clientX - S.drag.sx) / stageScale)));
    r.y = Math.round(Math.min(900 - 100, Math.max(30, S.drag.oy + (e.clientY - S.drag.sy) / stageScale)));
    applyWindow(false);
  });
  const endDrag = (e) => {
    if (S.drag && e.pointerId === S.drag.id) {
      S.drag = null;
      titlebar.style.cursor = '';
    }
  };
  titlebar.addEventListener('pointerup', endDrag);
  titlebar.addEventListener('pointercancel', endDrag);

  window.addEventListener('resize', fit);

  fit();
  applyWindow(false);
  syncChrome();
  setBadge(3);
  tick();
  setInterval(tick, 30000);
  setTimeout(() => {
    showToast('交互演示：拖动标题栏、悬停右上角、点 Dock 或「完整桌面」试试', '知道了', null);
  }, 700);
})();
