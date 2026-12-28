import Keycloak from "keycloak-js";

export const session = new Keycloak({
  url: import.meta.env.VITE_KEYCLOAK_URL || "http://localhost:8081",
  realm: "logistica-lab2",
  clientId: "logistica-web",
});

export async function get(path, signal) {
  try {
    await session.updateToken(30);
  } catch {
    session.clearToken();
    throw new Error("La sesión expiró. Vuelve a ingresar.");
  }
  const response = await fetch(
    (import.meta.env.VITE_API_URL || "http://localhost:8080/api") + path,
    {
      signal,
      headers: { Authorization: "Bearer " + session.token },
    },
  );
  if (response.status === 401) session.clearToken();
  if (!response.ok)
    throw new Error("Error al consultar la API (" + response.status + ").");
  return response.json();
}

export async function packages(signal) {
  const items = [];
  for (let page = 0; ; page++) {
    const batch = await get("/paquetes?tamano=100&pagina=" + page, signal);
    items.push(...batch);
    if (batch.length < 100) return items;
  }
}
