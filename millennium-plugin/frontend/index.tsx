// MacProt: desbloquea botones de instalación en Steam para macOS.
// Steam puede marcar como no disponibles juegos Windows; este parche sólo
// habilita botones de "Instalar/Install" con icono de descarga y llama al
// asistente de instalación de Steam con el appid detectado en React.

type AnyEl = HTMLElement & { [k: string]: any };

function textOf(el: Element | null): string {
  return (el?.textContent || '').replace(/\s+/g, ' ').trim();
}

function isInstallButton(el: Element): el is HTMLElement {
  if (!(el instanceof HTMLElement)) return false;
  const role = el.getAttribute('role');
  if (role !== 'button' && el.tagName !== 'BUTTON') return false;
  const label = textOf(el);
  if (!/(^|\b)(Instalar|Install)(\b|$)/i.test(label)) return false;
  if (el.querySelector('.SVGIcon_Play')) return false;
  // El patrón de Steam para descarga usa SVGIcon_Download; si no está,
  // aceptamos solo si el texto es exactamente Instalar/Install.
  const hasDownloadIcon = !!el.querySelector('.SVGIcon_Download, .SVGIcon_Button.SVGIcon_Download');
  const exact = /^(Instalar|Install)$/i.test(label);
  return hasDownloadIcon || exact;
}

function getAppId(el: Element): number | null {
  let cur: Element | null = el;
  for (let i = 0; i < 16 && cur; i++, cur = cur.parentElement) {
    for (const a of Array.from(cur.attributes || [])) {
      if (/^(data-appid|data-app_id)$/i.test(a.name)) {
        const n = Number(a.value);
        if (Number.isFinite(n) && n > 0) return n;
      }
    }
  }
  const fiberKey = Object.keys(el).find((k) => k.startsWith('__reactFiber$'));
  let fiber = fiberKey ? (el as AnyEl)[fiberKey] : null;
  for (let i = 0; i < 40 && fiber; i++, fiber = fiber.return) {
    const props = fiber.memoizedProps || {};
    for (const key of ['overview', 'app', 'appOverview', 'details']) {
      const v = props[key];
      if (v && typeof v === 'object') {
        const n = Number((v as any).appid ?? (v as any).appID ?? (v as any).nAppID);
        if (Number.isFinite(n) && n > 0) return n;
      }
    }
    for (const key of ['appid', 'appID', 'appId', 'nAppID']) {
      const n = Number(props[key]);
      if (Number.isFinite(n) && n > 0) return n;
    }
  }
  return null;
}

function getSteamClient(): any {
  return (window as any).SteamClient;
}

async function triggerInstall(appid: number): Promise<boolean> {
  const sc = getSteamClient();
  if (!sc || !appid) return false;
  try {
    if (sc.Installs?.OpenInstallWizard) {
      // Firma nativa variable según versión; probamos las formas conocidas.
      try { const r = sc.Installs.OpenInstallWizard([appid], 0, undefined, undefined); if (r?.then) await r; return true; } catch {}
      try { const r = sc.Installs.OpenInstallWizard([appid]); if (r?.then) await r; return true; } catch {}
      try { const r = sc.Installs.OpenInstallWizard(appid); if (r?.then) await r; return true; } catch {}
    }
    if (sc.Apps?.RunGame) return false;
  } catch {}
  return false;
}

function unlockButton(el: HTMLElement) {
  if ((el as AnyEl).__macprotInstallPatched) return;
  (el as AnyEl).__macprotInstallPatched = true;

  el.removeAttribute('aria-disabled');
  el.removeAttribute('disabled');
  el.style.pointerEvents = 'auto';
  el.style.opacity = '1';
  el.style.filter = 'none';
  el.tabIndex = 0;

  // Algunos contenedores de Steam bloquean clicks por pointer-events.
  let cur: HTMLElement | null = el;
  for (let i = 0; i < 3 && cur; i++, cur = cur.parentElement) {
    if (getComputedStyle(cur).pointerEvents === 'none') cur.style.pointerEvents = 'auto';
  }

  el.addEventListener('click', async (ev) => {
    const appid = getAppId(el);
    if (!appid) return; // dejar comportamiento original si no sabemos el appid
    ev.preventDefault();
    ev.stopPropagation();
    await triggerInstall(appid);
  }, true);

  el.addEventListener('keydown', async (ev) => {
    if (ev.key !== 'Enter' && ev.key !== ' ') return;
    const appid = getAppId(el);
    if (!appid) return;
    ev.preventDefault();
    ev.stopPropagation();
    await triggerInstall(appid);
  }, true);
}

function scan(root: ParentNode | null) {
  if (!root || !(root as any).querySelectorAll) return;
  const nodes = (root as Document | Element).querySelectorAll('[role="button"],button');
  for (const n of Array.from(nodes)) {
    if (isInstallButton(n)) unlockButton(n as HTMLElement);
  }
}

function start() {
  const run = () => scan(document);
  run();
  const obs = new MutationObserver((mutations) => {
    for (const m of mutations) {
      for (const node of Array.from(m.addedNodes)) {
        if (!(node instanceof Element)) continue;
        if (isInstallButton(node)) unlockButton(node);
        scan(node);
      }
    }
  });
  obs.observe(document.documentElement || document.body, { childList: true, subtree: true });
  // Steam re-renderiza mucho; un rescan suave evita perder botones virtualizados.
  window.setInterval(run, 1500);
}

export default function PluginMain() {
  try { start(); } catch (e) { console.error('[MacProt Compatibility] unlock install buttons failed', e); }
  return null;
}
