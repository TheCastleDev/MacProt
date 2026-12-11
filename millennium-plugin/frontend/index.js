// MacProt Compatibility plugin (Millennium) - frontend stub.
// Objetivo: mostrar estado de MacProt y servir de base para UI de compatibilidad.
// Requiere Millennium portado a macOS.

const PLUGIN = "macprot_compat";

async function getStatus() {
  try {
    if (typeof Millennium !== "undefined" && Millennium.callServerMethod) {
      const raw = await Millennium.callServerMethod(PLUGIN, "GetStatus", {});
      return typeof raw === "string" ? JSON.parse(raw) : raw;
    }
  } catch (e) {
    console.error("[MacProtCompat] backend error", e);
  }
  return { ok: false, error: "Millennium backend no disponible" };
}

async function main() {
  const status = await getStatus();
  console.log("[MacProtCompat] status", status);
  window.MacProtCompat = {
    status,
    refresh: getStatus,
    // Futuro: UI en propiedades de juego (compat tool + launch options + env presets).
    // SteamClient.Apps.SetAppLaunchOptions(appId, options) existe en el SDK de Millennium.
  };
}

main();
export default {};
