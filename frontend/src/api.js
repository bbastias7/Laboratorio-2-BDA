import Keycloak from "keycloak-js";

export const session = new Keycloak({
  url: import.meta.env.VITE_KEYCLOAK_URL || "http://localhost:8081",
  realm: "logistica-lab2",
  clientId: "logistica-web",
});

async function request(path, { method = "GET", body, signal } = {}) {
  try {
    await session.updateToken(30);
  } catch {
    session.clearToken();
    throw new Error("La sesión expiró. Vuelve a ingresar.");
  }
  const headers = { Authorization: "Bearer " + session.token };
  if (body) headers["Content-Type"] = "application/json";
  const response = await fetch(
    (import.meta.env.VITE_API_URL || "http://localhost:8080/api") + path,
    { method, signal, headers, body: body && JSON.stringify(body) },
  );
  if (response.status === 401) session.clearToken();
  if (!response.ok) {
    const problem = await response.json().catch(() => ({}));
    const fields = Object.values(problem.campos || {}).join(". ");
    throw new Error(
      [problem.detail, fields].filter(Boolean).join(": ") ||
        "Error al consultar la API (" + response.status + ").",
    );
  }
  return response.json();
}

export const get = (path, signal) => request(path, { signal });
export const post = (path, body) => request(path, { method: "POST", body });

export async function packages(signal) {
  const items = [];
  for (let page = 0; ; page++) {
    const batch = await get("/paquetes?tamano=100&pagina=" + page, signal);
    items.push(...batch);
    if (batch.length < 100) return items;
  }
}
